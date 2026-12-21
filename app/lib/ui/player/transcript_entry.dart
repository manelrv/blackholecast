import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/download.dart';
import '../../domain/local_files.dart' show isLocalFeedUrl;
import '../../domain/transcription_jobs.dart';
import '../../state/providers.dart';
import 'transcript_sheet.dart' show hasReadableTranscript;

/// What the player offers for the transcript of the episode that is playing
/// (D34, S7): the transcript itself, or a way to make one on this device.
enum TranscriptEntryKind {
  /// No episode.
  none,

  /// A transcript is there to read: from the feed, or generated here.
  transcript,

  /// Downloaded, no transcript: "Transcribe this episode".
  generate,

  /// Not downloaded, no transcript: a muted card, nothing to press.
  needsDownload,

  /// A job is working on this episode.
  running,

  /// A job is paused because the phone is hot.
  pausedHot,

  /// A job is paused because the app is in the background (S3).
  pausedBackground,
}

/// The entry of the playing episode, with the progress of its job.
class TranscriptEntry {
  const TranscriptEntry(this.kind, {this.progress = 0, this.remaining});

  final TranscriptEntryKind kind;

  /// 0 to 1, while [kind] is running or paused.
  final double progress;

  /// Estimated time left, when there is one.
  final Duration? remaining;

  bool get isJob =>
      kind == TranscriptEntryKind.running ||
      kind == TranscriptEntryKind.pausedHot ||
      kind == TranscriptEntryKind.pausedBackground;

  @override
  bool operator ==(Object other) =>
      other is TranscriptEntry &&
      other.kind == kind &&
      other.progress == progress &&
      other.remaining == remaining;

  @override
  int get hashCode => Object.hash(kind, progress, remaining);
}

/// A whole percent for a 0-1 [progress]; rounds down so it reads 100 only
/// when done.
int transcriptPercent(double progress) =>
    ((progress.clamp(0.0, 1.0)) * 100 + 1e-9).floor();

/// Whole minutes left (at least 1) for the estimate.
int transcriptMinutesLeft(Duration remaining) {
  final minutes = (remaining.inSeconds / 60).ceil();
  return minutes < 1 ? 1 : minutes;
}

/// Whether a transcript generated on this device is saved for the playing
/// episode. Read again when its job finishes. Loading counts as none, so the
/// card never flashes the wrong state.
final playingGeneratedTranscriptProvider = FutureProvider.autoDispose<bool>((
  ref,
) async {
  final key = ref.watch(
    playbackStateProvider.select((v) {
      final state = v.value;
      final podcast = state?.podcast;
      final episode = state?.episode;
      return podcast == null || episode == null || (state?.live ?? false)
          ? null
          : (feedUrl: podcast.feedUrl, guid: episode.guid);
    }),
  );
  if (key == null) return false;
  ref.watch(
    transcriptionJobStateProvider(key)
        .select((v) => v.value?.phase == TranscriptionJobPhase.done),
  );
  final episode = ref.read(playbackStateProvider).value?.episode;
  if (episode == null) return false;
  final transcript = await ref
      .read(episodeTranscriptsProvider)
      .generatedTranscript(key.feedUrl, episode);
  return transcript != null;
});

/// The entry for the episode that is playing.
final transcriptEntryProvider = Provider.autoDispose<TranscriptEntry>((ref) {
  final key = ref.watch(
    playbackStateProvider.select((v) {
      final state = v.value;
      final podcast = state?.podcast;
      final episode = state?.episode;
      return podcast == null || episode == null || (state?.live ?? false)
          ? null
          : (
              feedUrl: podcast.feedUrl,
              guid: episode.guid,
              feed: hasReadableTranscript(episode),
            );
    }),
  );
  if (key == null) return const TranscriptEntry(TranscriptEntryKind.none);
  if (key.feed) return const TranscriptEntry(TranscriptEntryKind.transcript);
  // Without on-device transcription only a transcript generated earlier is
  // offered; no job, generate or download card.
  final onDevice = ref.watch(
    platformServicesProvider.select((s) => s.onDeviceTranscription),
  );
  final id = (feedUrl: key.feedUrl, guid: key.guid);
  final job = onDevice
      ? ref.watch(transcriptionJobStateProvider(id)).value ??
            ref.read(transcriptionJobsProvider).stateOf(key.feedUrl, key.guid)
      : const TranscriptionJobState.idle();
  if (job.isActive) {
    return TranscriptEntry(
      switch (job.phase) {
        TranscriptionJobPhase.pausedHot => TranscriptEntryKind.pausedHot,
        TranscriptionJobPhase.pausedBackground =>
          TranscriptEntryKind.pausedBackground,
        _ => TranscriptEntryKind.running,
      },
      progress: job.progress,
      remaining: job.remaining,
    );
  }
  if (job.phase == TranscriptionJobPhase.done) {
    return const TranscriptEntry(TranscriptEntryKind.transcript);
  }
  final generated = ref.watch(playingGeneratedTranscriptProvider);
  if (generated.isLoading && !generated.hasValue) {
    return const TranscriptEntry(TranscriptEntryKind.none);
  }
  if (generated.value == true) {
    return const TranscriptEntry(TranscriptEntryKind.transcript);
  }
  if (!onDevice) return const TranscriptEntry(TranscriptEntryKind.none);
  // A file of My files is already on the device: nothing to download first.
  final isDownloaded =
      isLocalFeedUrl(key.feedUrl) ||
      ref.watch(
        podcastDownloadsProvider(key.feedUrl).select(
          (v) => v.value?[key.guid]?.status == DownloadStatus.downloaded,
        ),
      );
  return TranscriptEntry(
    isDownloaded
        ? TranscriptEntryKind.generate
        : TranscriptEntryKind.needsDownload,
  );
});
