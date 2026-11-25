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
 */
final class SilenceSkipping {
    static final String CHANNEL = "com.blackholecast.just_audio.silence";

    private static long minimumSilenceDurationUs =
            SilenceSkippingAudioProcessor.DEFAULT_MINIMUM_SILENCE_DURATION_US;
    private static float silenceRetentionRatio =
            SilenceSkippingAudioProcessor.DEFAULT_SILENCE_RETENTION_RATIO;
    private static long maxSilenceToKeepDurationUs =
            SilenceSkippingAudioProcessor.DEFAULT_MAX_SILENCE_TO_KEEP_DURATION_US;
    private static Chain current;

    private SilenceSkipping() {}

    static synchronized SilenceSkippingAudioProcessor newProcessor() {
        return new SilenceSkippingAudioProcessor(
                minimumSilenceDurationUs,
                silenceRetentionRatio,
                maxSilenceToKeepDurationUs,
                SilenceSkippingAudioProcessor.DEFAULT_MIN_VOLUME_TO_KEEP_PERCENTAGE,
                SilenceSkippingAudioProcessor.DEFAULT_SILENCE_THRESHOLD_LEVEL);
    }

    static synchronized void setParameters(long minimumUs, float ratio, long maxKeepUs) {
        // The processor rejects values outside these ranges.
        if (minimumUs < 0 || maxKeepUs < 0 || ratio < 0f || ratio > 1f) {
            throw new IllegalArgumentException("Invalid skip silence parameters");
        }
        minimumSilenceDurationUs = minimumUs;
        silenceRetentionRatio = ratio;
        maxSilenceToKeepDurationUs = maxKeepUs;
        if (current != null) {
            current.silence.parametersChanged();
        }
    }

    static synchronized void register(Chain chain) {
        current = chain;
    }

    static synchronized void unregister(Chain chain) {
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
            synchronized (SilenceSkipping.class) {
                result.success(current == null ? 0L : current.silence.skippedUs());
            }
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
            return silence.skippedFrames();
        }
    }

    /**
     * Delegates to a [SilenceSkippingAudioProcessor] (whose parameters are
     * final) and builds a new one with the current parameters whenever the
     * pipeline is flushed after they changed. Counts the frames removed over
     * its whole life: the inner processor forgets them at every flush.
     */
    static final class SwappableSilenceProcessor implements AudioProcessor {
        private SilenceSkippingAudioProcessor inner = newProcessor();
        private boolean stale;
        private boolean enabled;
        private AudioFormat format = AudioFormat.NOT_SET;
        private long retiredFrames;

        synchronized void parametersChanged() {
            stale = true;
        }

        synchronized void setEnabled(boolean enabled) {
            this.enabled = enabled;
            inner.setEnabled(enabled);
        }

        synchronized long skippedFrames() {
            return retiredFrames + inner.getSkippedFrames();
        }

        synchronized long skippedUs() {
            int rate = format.sampleRate;
            return rate > 0 ? skippedFrames() * 1000000L / rate : 0L;
        }

        @Override
        public synchronized AudioFormat configure(AudioFormat inputAudioFormat)
                throws UnhandledAudioFormatException {
            AudioFormat out = inner.configure(inputAudioFormat);
            format = inputAudioFormat;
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
            retiredFrames += inner.getSkippedFrames();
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
        }

        @Override
        public synchronized void reset() {
            retiredFrames += inner.getSkippedFrames();
            inner.reset();
            format = AudioFormat.NOT_SET;
        }
    }
}
