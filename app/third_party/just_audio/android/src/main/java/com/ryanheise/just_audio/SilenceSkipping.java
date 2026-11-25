package com.ryanheise.just_audio;

import android.content.Context;
import androidx.media3.common.PlaybackParameters;
import androidx.media3.common.audio.AudioProcessor;
import androidx.media3.common.audio.AudioProcessorChain;
import androidx.media3.common.audio.SonicAudioProcessor;
import androidx.media3.exoplayer.DefaultRenderersFactory;
import androidx.media3.exoplayer.audio.AudioSink;
import androidx.media3.exoplayer.audio.DefaultAudioSink;
import androidx.media3.exoplayer.audio.SilenceSkippingAudioProcessor;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.nio.ByteBuffer;
import java.util.concurrent.atomic.AtomicReference;

/**
 * BlackholeCast patch: silence skipping with adjustable strength.
 *
 * just_audio only exposes ExoPlayer's skip silence switch, which uses fixed
 * parameters. This builds the audio sink with our own processor chain whose
 * silence processor can be re-parameterised, and exposes the parameters and
 * the amount of silence removed on a method channel.
 *
 * Parameters apply to the player at the next flush of its audio pipeline (a
 * seek, or a new source); they are shared by every player (the app has one).
 *
 * Locking: no code holds one monitor while taking another. Parameters are an
 * immutable snapshot in an AtomicReference and the registered chain is
 * volatile, so the method channel (platform thread) never waits for the audio
 * thread, which holds the processor monitor.
 */
final class SilenceSkipping {
    static final String CHANNEL = "com.blackholecast.just_audio.silence";

    private static final class Params {
        final long minimumUs;
        final float ratio;
        final long maxKeepUs;

        Params(long minimumUs, float ratio, long maxKeepUs) {
            this.minimumUs = minimumUs;
            this.ratio = ratio;
            this.maxKeepUs = maxKeepUs;
        }
    }

    private static final AtomicReference<Params> params =
            new AtomicReference<>(
                    new Params(
                            SilenceSkippingAudioProcessor.DEFAULT_MINIMUM_SILENCE_DURATION_US,
                            SilenceSkippingAudioProcessor.DEFAULT_SILENCE_RETENTION_RATIO,
                            SilenceSkippingAudioProcessor.DEFAULT_MAX_SILENCE_TO_KEEP_DURATION_US));
    private static volatile Chain current;

    private SilenceSkipping() {}

    static SilenceSkippingAudioProcessor newProcessor() {
        Params p = params.get();
        return new SilenceSkippingAudioProcessor(
                p.minimumUs,
                p.ratio,
                p.maxKeepUs,
                SilenceSkippingAudioProcessor.DEFAULT_MIN_VOLUME_TO_KEEP_PERCENTAGE,
                SilenceSkippingAudioProcessor.DEFAULT_SILENCE_THRESHOLD_LEVEL);
    }

    static void setParameters(long minimumUs, float ratio, long maxKeepUs) {
        // The processor rejects values outside these ranges.
        if (minimumUs < 0 || maxKeepUs < 0 || ratio < 0f || ratio > 1f) {
            throw new IllegalArgumentException("Invalid skip silence parameters");
        }
        params.set(new Params(minimumUs, ratio, maxKeepUs));
        Chain chain = current;
        if (chain != null) {
            chain.silence.parametersChanged();
        }
    }

    static void register(Chain chain) {
        current = chain;
    }

    static void unregister(Chain chain) {
        if (current == chain) {
            current = null;
        }
    }

    /** The renderers factory whose audio sink uses [chain]. */
    static DefaultRenderersFactory renderersFactory(Context context, Chain chain) {
        return new DefaultRenderersFactory(context) {
            @Override
            protected AudioSink buildAudioSink(
                    Context context, boolean enableFloatOutput, boolean enableAudioTrackPlaybackParams) {
                return new DefaultAudioSink.Builder(context)
                        .setEnableFloatOutput(enableFloatOutput)
                        .setEnableAudioTrackPlaybackParams(enableAudioTrackPlaybackParams)
                        .setAudioProcessorChain(chain)
                        .build();
            }
        };
    }

    /** Handles the plugin-level channel. */
    static void onMethodCall(MethodCall call, MethodChannel.Result result) {
        switch (call.method) {
        case "setSkipSilenceParameters":
            try {
                Number min = call.argument("minimumSilenceDurationUs");
                Number ratio = call.argument("silenceRetentionRatio");
                Number max = call.argument("maxSilenceToKeepDurationUs");
                setParameters(min.longValue(), ratio.floatValue(), max.longValue());
                result.success(null);
            } catch (RuntimeException e) {
                result.error("invalid", e.getMessage(), null);
            }
            break;
        case "getSkippedSilenceUs":
            Chain chain = current;
            result.success(chain == null ? 0L : chain.silence.skippedUs());
            break;
        default:
            result.notImplemented();
        }
    }

    /**
     * ExoPlayer's default chain (silence skipping, then Sonic for speed) with
     * a silence processor we can swap.
     */
    static final class Chain implements AudioProcessorChain {
        final SwappableSilenceProcessor silence = new SwappableSilenceProcessor();
        private final SonicAudioProcessor sonic = new SonicAudioProcessor();

        @Override
        public AudioProcessor[] getAudioProcessors() {
            return new AudioProcessor[] {silence, sonic};
        }

        @Override
        public PlaybackParameters applyPlaybackParameters(PlaybackParameters parameters) {
            sonic.setSpeed(parameters.speed);
            sonic.setPitch(parameters.pitch);
            return parameters;
        }

        @Override
        public boolean applySkipSilenceEnabled(boolean skipSilenceEnabled) {
            silence.setEnabled(skipSilenceEnabled);
            return skipSilenceEnabled;
        }

        @Override
        public long getMediaDuration(long playoutDuration) {
            return sonic.isActive() ? sonic.getMediaDuration(playoutDuration) : playoutDuration;
        }

        @Override
        public long getSkippedOutputFrameCount() {
            return silence.skippedSinceFlush();
        }
    }

    /**
     * Delegates to a [SilenceSkippingAudioProcessor] (whose parameters are
     * final) and builds a new one with the latest parameters whenever the
     * pipeline is flushed after they changed. The inner processor forgets its
     * count at every flush, so the time removed over the whole life is kept
     * in microseconds, each part converted at the sample rate it was produced
     * at: the count is retired before the rate changes (configure), before
     * the inner count is cleared (flush, reset).
     *
     * All writes happen on the audio thread under the monitor. Readers take
     * no lock: everything they need is in one immutable [State], and they
     * re-read it after the inner count to be sure no retirement happened in
     * between (a retirement publishes the new State before it clears the
     * count).
     */
    static final class SwappableSilenceProcessor implements AudioProcessor {
        private static final class State {
            final SilenceSkippingAudioProcessor inner;
            final int sampleRate;
            /** Time removed by earlier processors / formats, in microseconds. */
            final long retiredUs;
            /** Frames of [inner] already counted in [retiredUs]. */
            final long countedFrames;

            State(SilenceSkippingAudioProcessor inner, int sampleRate, long retiredUs, long countedFrames) {
                this.inner = inner;
                this.sampleRate = sampleRate;
                this.retiredUs = retiredUs;
                this.countedFrames = countedFrames;
            }

            long pendingFrames() {
                return inner.getSkippedFrames() - countedFrames;
            }

            long pendingUs() {
                return sampleRate > 0 ? pendingFrames() * 1000000L / sampleRate : 0L;
            }

            /** This state with the pending frames moved to retired time. */
            State retired(SilenceSkippingAudioProcessor next, int rate, boolean carryCount) {
                long frames = inner.getSkippedFrames();
                return new State(next, rate, retiredUs + pendingUs(), carryCount ? frames : 0L);
            }
        }

        private volatile State state = new State(newProcessor(), 0, 0L, 0L);
        private volatile boolean stale;
        private boolean enabled;
        private AudioFormat format = AudioFormat.NOT_SET;

        void parametersChanged() {
            stale = true;
        }

        synchronized void setEnabled(boolean enabled) {
            this.enabled = enabled;
            state.inner.setEnabled(enabled);
        }

        /** Frames removed since the last flush (the media3 chain contract). */
        long skippedSinceFlush() {
            while (true) {
                State s = state;
                long frames = s.pendingFrames();
                if (s == state) {
                    return frames;
                }
            }
        }

        /** Time removed over the whole life, one coherent snapshot. */
        long skippedUs() {
            while (true) {
                State s = state;
                long us = s.retiredUs + s.pendingUs();
                if (s == state) {
                    return us;
                }
            }
        }

        @Override
        public synchronized AudioFormat configure(AudioFormat inputAudioFormat)
                throws UnhandledAudioFormatException {
            State s = state;
            // What was removed so far counts at the rate it was produced at.
            // The inner count stays until the next flush: mark it as counted.
            state = s.retired(s.inner, inputAudioFormat.sampleRate, true);
            AudioFormat out = s.inner.configure(inputAudioFormat);
            format = inputAudioFormat;
            return out;
        }

        @Override
        public synchronized boolean isActive() {
            return state.inner.isActive();
        }

        @Override
        public synchronized void queueInput(ByteBuffer inputBuffer) {
            state.inner.queueInput(inputBuffer);
        }

        @Override
        public synchronized void queueEndOfStream() {
            state.inner.queueEndOfStream();
        }

        @Override
        public synchronized ByteBuffer getOutput() {
            return state.inner.getOutput();
        }

        @Override
        public synchronized boolean isEnded() {
            return state.inner.isEnded();
        }

        /**
         * A flush always continues with a fresh inner processor (built with
         * the latest parameters) instead of clearing the old one: the new
         * State, with the old count retired, is published while the old
         * count is still intact, and a reader never sees a count and a
         * retired total that disagree.
         */
        @Override
        public synchronized void flush() {
            stale = false;
            State s = state;
            SilenceSkippingAudioProcessor next = newProcessor();
            next.setEnabled(enabled);
            if (!AudioFormat.NOT_SET.equals(format)) {
                try {
                    next.configure(format);
                } catch (UnhandledAudioFormatException e) {
                    // Same format the previous processor accepted.
                }
            }
            next.flush();
            state = s.retired(next, s.sampleRate, false);
            s.inner.reset();
        }

        @Override
        public synchronized void reset() {
            State s = state;
            SilenceSkippingAudioProcessor next = newProcessor();
            next.setEnabled(enabled);
            format = AudioFormat.NOT_SET;
            state = s.retired(next, 0, false);
            s.inner.reset();
        }
    }
}
