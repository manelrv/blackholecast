import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/download.dart';
import '../domain/podcast.dart';
import '../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../domain/transcription_jobs.dart';
import '../domain/transcription_model.dart';
import 'providers.dart';

/// An episode as a map key: the normalized feed URL and the GUID.
typedef EpisodeKey = ({Uri feed, String guid});

EpisodeKey episodeKeyOf(Uri feedUrl, String guid) =>
    (feed: normalizeFeedUrl(feedUrl), guid: guid);

/// "Transcribe when downloaded" requests (transcripts more S3): the user asked
/// to download an episode and transcribe it. The intent lives in memory only,
/// for the MVP: it is lost when the app closes (the download itself is not),
/// like the job, which also needs the app open.
///
/// When the download completes the job starts by itself with the default
/// model (or any model that is ready) and the language rule. If no model is
/// ready, or the language is unknown, nothing starts and the intent ends: the
/// user is told ([transcribeNeedsChoiceProvider]) and "Transcribe" in the sheet
/// asks for the model.
/// A failed or removed download ends the intent too.
class PendingTranscriptions
    extends Notifier<Map<EpisodeKey, ({Podcast podcast, Episode episode})>> {
  /// Intents whose download was seen in the list, so that it disappearing
  /// (cancelled) ends the intent.
  final _seen = <EpisodeKey>{};

  @override
  Map<EpisodeKey, ({Podcast podcast, Episode episode})> build() {
    ref.listen(downloadsProvider, (_, next) {
      final downloads = next.value;
      if (downloads != null) _onDownloads(downloads);
    });
    return const {};
  }

  /// Remembers that [episode] should be transcribed once it is downloaded.
  void add(Podcast podcast, Episode episode) {
    final key = episodeKeyOf(podcast.feedUrl, episode.guid);
    state = {...state, key: (podcast: podcast, episode: episode)};
  }

  /// Forgets the intent (the download goes on).
  void remove(Uri feedUrl, String guid) {
    final key = episodeKeyOf(feedUrl, guid);
    _seen.remove(key);
    if (!state.containsKey(key)) return;
    state = {...state}..remove(key);
  }

  bool has(Uri feedUrl, String guid) =>
      state.containsKey(episodeKeyOf(feedUrl, guid));

  void _onDownloads(List<EpisodeDownload> downloads) {
    for (final entry in [...state.entries]) {
      final key = entry.key;
      EpisodeDownload? download;
      for (final d in downloads) {
        if (episodeKeyOf(d.feedUrl, d.guid) == key) download = d;
      }
      if (download == null) {
        // Not listed yet (the request is being written), or cancelled.
        if (_seen.contains(key)) remove(entry.value.podcast.feedUrl, key.guid);
        continue;
      }
      _seen.add(key);
      switch (download.status) {
        case DownloadStatus.downloaded:
          final target = entry.value;
          remove(target.podcast.feedUrl, key.guid);
          unawaited(_start(target.podcast, target.episode));
        case DownloadStatus.failed:
          remove(entry.value.podcast.feedUrl, key.guid);
        default:
          break;
      }
    }
  }

  Future<void> _start(Podcast podcast, Episode episode) async {
    final manager = ref.read(transcriptionModelManagerProvider);
    TranscriptionModelId defaultId;
    try {
      defaultId = await ref
          .read(transcriptionModelPreferencesProvider)
          .watchDefault()
          .first;
    } catch (_) {
      defaultId = TranscriptionModelId.standard;
    }
    TranscriptionModelId? model;
    if (manager.status(defaultId).phase == ModelPhase.ready) {
      model = defaultId;
    } else {
      for (final m in transcriptionModels) {
        if (manager.status(m.id).phase == ModelPhase.ready) {
          model = m.id;
          break;
        }
      }
    }
    final language = whisperLanguageFor(
      feedLanguage: podcast.language,
      appLocale: ref.read(deviceLanguageProvider),
    );
    if (model == null || language == null) {
      ref.read(transcribeNeedsChoiceProvider.notifier).set(podcast, episode);
      return;
    }
    await ref
        .read(transcriptionJobsProvider)
        .start(podcast.feedUrl, episode, modelId: model, language: language);
  }
}

final pendingTranscriptionsProvider =
    NotifierProvider<
      PendingTranscriptions,
      Map<EpisodeKey, ({Podcast podcast, Episode episode})>
    >(PendingTranscriptions.new);

/// The episode whose "download then transcribe" could not start when the
/// download completed (no model ready, or unknown language): the shell tells
/// the user and offers to open the sheet. Set once per occurrence.
final transcribeNeedsChoiceProvider =
    NotifierProvider<
      TranscribeNeedsChoice,
      ({Podcast podcast, Episode episode})?
    >(TranscribeNeedsChoice.new);

class TranscribeNeedsChoice
    extends Notifier<({Podcast podcast, Episode episode})?> {
  @override
  ({Podcast podcast, Episode episode})? build() => null;

  void set(Podcast podcast, Episode episode) =>
      state = (podcast: podcast, episode: episode);

  void clear() => state = null;
}
