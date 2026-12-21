import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/download.dart';
import '../../domain/local_files.dart' show isLocalFeedUrl;
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/transcription_jobs.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../../state/transcribe_requests.dart';
import '../player/transcript_sheet.dart'
    show hasReadableTranscript, showTranscriptSheet;
import '../widgets/download_request.dart';
import '../widgets/format_bytes.dart';
import 'transcribe_advice.dart';

/// Whether a transcript made on this device is saved for the episode. Read
/// again when its job finishes. Loading counts as none.
final episodeHasGeneratedTranscriptProvider = FutureProvider.autoDispose
    .family<bool, ({Uri feedUrl, Episode episode})>((ref, key) async {
      ref.watch(
        transcriptionJobStateProvider((
          feedUrl: key.feedUrl,
          guid: key.episode.guid,
        )).select((v) => v.value?.phase == TranscriptionJobPhase.done),
      );
      try {
        final transcript = await ref
            .read(episodeTranscriptsProvider)
            .generatedTranscript(key.feedUrl, key.episode);
        return transcript != null;
      } catch (_) {
        return false;
      }
    });

enum TranscribeActionKind {
  /// No action: no on-device transcription here, or a transcript exists.
  hidden,

  /// "Transcribe".
  available,

  /// Waiting for the download that was asked for.
  pending,

  /// A job works on the episode (running or paused).
  running,
}

class TranscribeActionState {
  const TranscribeActionState(this.kind, [this.progress = 0]);

  final TranscribeActionKind kind;

  /// 0 to 1: the download while [TranscribeActionKind.pending], the job while
  /// [TranscribeActionKind.running].
  final double progress;

  @override
  bool operator ==(Object other) =>
      other is TranscribeActionState &&
      other.kind == kind &&
      other.progress == progress;

  @override
  int get hashCode => Object.hash(kind, progress);
}

/// What the episode detail offers for [key]'s episode (transcripts more S3).
final transcribeActionProvider = Provider.autoDispose
    .family<TranscribeActionState, ({Podcast podcast, Episode episode})>((
      ref,
      key,
    ) {
      const hidden = TranscribeActionState(TranscribeActionKind.hidden);
      if (!ref.watch(
        platformServicesProvider.select((s) => s.onDeviceTranscription),
      )) {
        return hidden;
      }
      final episode = key.episode;
      if (hasReadableTranscript(episode)) return hidden;
      final feedUrl = key.podcast.feedUrl;
      final job =
          ref
              .watch(
                transcriptionJobStateProvider((
                  feedUrl: feedUrl,
                  guid: episode.guid,
                )),
              )
              .value ??
          ref.read(transcriptionJobsProvider).stateOf(feedUrl, episode.guid);
      if (job.isActive) {
        return TranscribeActionState(
          TranscribeActionKind.running,
          job.progress,
        );
      }
      if (job.phase == TranscriptionJobPhase.done) return hidden;
      final generated = ref.watch(
        episodeHasGeneratedTranscriptProvider((
          feedUrl: feedUrl,
          episode: episode,
        )),
      );
      if (generated.value != false) return hidden;
      final pending = ref.watch(
        pendingTranscriptionsProvider.select(
          (m) => m.containsKey(episodeKeyOf(feedUrl, episode.guid)),
        ),
      );
      if (!pending) {
        return const TranscribeActionState(TranscribeActionKind.available);
      }
      final download = ref.watch(
        podcastDownloadsProvider(feedUrl).select((v) => v.value?[episode.guid]),
      );
      final total = download?.totalBytes;
      return TranscribeActionState(
        TranscribeActionKind.pending,
        download == null || total == null || total <= 0
            ? 0
            : (download.bytes / total).clamp(0.0, 1.0),
      );
    });

/// Whether the episode menus offer "Transcribe": on-device transcription
/// exists here and the episode has no transcript (feed or generated).
Future<bool> canTranscribeEpisode(
  WidgetRef ref,
  Podcast podcast,
  Episode episode,
) async {
  if (!ref.read(platformServicesProvider).onDeviceTranscription) return false;
  if (hasReadableTranscript(episode)) return false;
  final job = ref
      .read(transcriptionJobsProvider)
      .stateOf(podcast.feedUrl, episode.guid);
  if (job.isActive) return true;
  if (job.phase == TranscriptionJobPhase.done) return false;
  return !await ref.read(
    episodeHasGeneratedTranscriptProvider((
      feedUrl: podcast.feedUrl,
      episode: episode,
    )).future,
  );
}

/// "Transcribe" of the detail and the menus (transcripts more S3).
///
/// Downloaded, already waiting for its download, or while another episode is
/// being transcribed: opens the transcript sheet for this episode (model
/// choice, progress, or the "one at a time" explanation). Otherwise asks to
/// download first (with the size when the feed gives it) and, on
/// confirmation, enqueues the download and remembers to transcribe it when it
/// completes (see [PendingTranscriptions]).
Future<void> transcribeEpisode(
  BuildContext context,
  WidgetRef ref,
  Podcast podcast,
  Episode episode,
) async {
  // A file of My files is already on the device: straight to the sheet.
  if (isLocalFeedUrl(podcast.feedUrl)) {
    await showTranscriptSheet(context, podcast: podcast, episode: episode);
    return;
  }
  final manager = ref.read(downloadManagerProvider);
  final pending = ref.read(pendingTranscriptionsProvider.notifier);
  final active = ref.read(transcriptionJobsProvider).active;
  final busy =
      active != null &&
      !(normalizeFeedUrl(active.feedUrl) == normalizeFeedUrl(podcast.feedUrl) &&
          active.guid == episode.guid);
  final download = await manager.get(podcast.feedUrl, episode.guid);
  if (!context.mounted) return;
  if (busy ||
      download?.status == DownloadStatus.downloaded ||
      pending.has(podcast.feedUrl, episode.guid)) {
    await showTranscriptSheet(context, podcast: podcast, episode: episode);
    return;
  }
  if (!await confirmTranscriptionSpeed(context, ref, podcast, episode)) return;
  if (!context.mounted) return;
  final l10n = AppLocalizations.of(context);
  final locale = Localizations.localeOf(context).toString();
  final bytes = episode.enclosure.lengthBytes;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l10n.transcribeEpisodeAction),
      content: Text(
        bytes == null || bytes <= 0
            ? l10n.transcribeDownloadFirst
            : l10n.transcribeDownloadFirstSize(formatBytes(bytes, locale)),
      ),
      actions: [
        TextButton(
          key: const ValueKey('transcribe-download-cancel'),
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.dialogCancel),
        ),
        TextButton(
          key: const ValueKey('transcribe-download-confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.transcribeDownloadConfirm),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  // The download needs the podcast stored: asks to follow first.
  final stored = await followToDownload(context, ref, podcast);
  if (stored == null) return;
  pending.add(stored, episode);
  await manager.enqueue(stored, episode);
}

/// The "Transcribe" action of the episode detail, with its states.
class TranscribeActionButton extends ConsumerWidget {
  const TranscribeActionButton({
    super.key,
    required this.podcast,
    required this.episode,
    required this.state,
  });

  final Podcast podcast;
  final Episode episode;
  final TranscribeActionState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final percent = (state.progress * 100 + 1e-9).floor();
    final label = switch (state.kind) {
      TranscribeActionKind.pending => l10n.transcribeDownloadingFor(percent),
      TranscribeActionKind.running => l10n.transcribeRunning(percent),
      _ => l10n.transcribeEpisodeAction,
    };
    return OutlinedButton.icon(
      key: const ValueKey('episode-transcribe'),
      icon: const Icon(Icons.subtitles_outlined, size: 18),
      label: Text(label),
      onPressed: () => unawaited(
        state.kind == TranscribeActionKind.available
            ? transcribeEpisode(context, ref, podcast, episode)
            : showTranscriptSheet(context, podcast: podcast, episode: episode),
      ),
    );
  }
}
