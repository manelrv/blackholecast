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
     * in microseconds, converted at retirement with the format then in force.
     * The counters are readable without the monitor (statistics channel).
     */
    static final class SwappableSilenceProcessor implements AudioProcessor {
        private volatile SilenceSkippingAudioProcessor inner = newProcessor();
        private volatile boolean stale;
        private volatile int sampleRate;
        private volatile long retiredUs;
        private boolean enabled;
        private AudioFormat format = AudioFormat.NOT_SET;

        void parametersChanged() {
            stale = true;
        }

        synchronized void setEnabled(boolean enabled) {
            this.enabled = enabled;
            inner.setEnabled(enabled);
        }

        /** Frames removed since the last flush (the media3 chain contract). */
        long skippedSinceFlush() {
            return inner.getSkippedFrames();
        }

        long skippedUs() {
            return retiredUs + toUs(inner.getSkippedFrames());
        }

        private long toUs(long frames) {
            int rate = sampleRate;
            return rate > 0 ? frames * 1000000L / rate : 0L;
        }

        @Override
        public synchronized AudioFormat configure(AudioFormat inputAudioFormat)
                throws UnhandledAudioFormatException {
            AudioFormat out = inner.configure(inputAudioFormat);
            format = inputAudioFormat;
            sampleRate = inputAudioFormat.sampleRate;
            return out;
        }

        @Override
        public synchronized boolean isActive() {
            return inner.isActive();
        }

        @Override
        public synchronized void queueInput(ByteBuffer inputBuffer) {
            inner.queueInput(inputBuffer);
        }

        @Override
        public synchronized void queueEndOfStream() {
            inner.queueEndOfStream();
        }

        @Override
        public synchronized ByteBuffer getOutput() {
            return inner.getOutput();
        }

        @Override
        public synchronized boolean isEnded() {
            return inner.isEnded();
        }

        @Override
        public synchronized void flush() {
            long retiring = toUs(inner.getSkippedFrames());
            if (stale) {
                stale = false;
                inner.reset();
                inner = newProcessor();
                inner.setEnabled(enabled);
                if (!AudioFormat.NOT_SET.equals(format)) {
                    try {
                        inner.configure(format);
                    } catch (UnhandledAudioFormatException e) {
                        // Same format the previous processor accepted.
                    }
                }
            }
            inner.flush();
            retiredUs += retiring;
        }

        @Override
        public synchronized void reset() {
            long retiring = toUs(inner.getSkippedFrames());
            inner.reset();
            retiredUs += retiring;
            format = AudioFormat.NOT_SET;
            sampleRate = 0;
        }
    }
}
