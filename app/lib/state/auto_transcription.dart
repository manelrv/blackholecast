import 'dart:async';

import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/transcription/auto_transcription_preferences.dart';
import '../data/transcription/auto_transcription_queue.dart';
import '../domain/auto_transcription.dart';
import '../domain/podcast.dart';
import '../domain/podcast_playback_settings.dart';
import '../domain/podcast_repository.dart' show normalizeFeedUrl;
import 'providers.dart';
import 'transcribe_requests.dart';

/// Where the device-local general setting is kept. Tests override it.
final autoTranscriptionPreferencesProvider =
    Provider<AutoTranscriptionPreferences>(
      (ref) =>
          SettingsAutoTranscriptionPreferences(ref.watch(databaseProvider)),
    );

/// The general setting (off until the user turns it on).
final autoTranscriptionSettingProvider =
    StreamProvider<AutoTranscriptionSetting>(
      (ref) => ref.watch(autoTranscriptionPreferencesProvider).watch(),
    );

/// The automatic transcription queue of this device (D35, S7, S12). Inert
/// unless `PlatformServices.autoTranscription` is true. It runs for as long
/// as this provider is read, so whatever shows the queue (or the app shell)
/// must keep it alive. Tests override it.
final autoTranscriptionQueueProvider = Provider<AutoTranscriptionQueue>((ref) {
  // A "transcribe when downloaded" request of the user goes before the queue.
  final manual = StreamController<bool>.broadcast();
  var requested = false;
  ref.listen(pendingTranscriptionsProvider, (_, pending) {
    requested = pending.isNotEmpty;
    manual.add(requested);
  }, fireImmediately: true);
  Stream<bool> manualRequested() async* {
    yield requested;
    yield* manual.stream;
  }

  final queue = EngineAutoTranscriptionQueue(
    platformEnabled: ref.watch(platformServicesProvider).autoTranscription,
    preferences: ref.watch(autoTranscriptionPreferencesProvider),
    account: ref.watch(accountRepositoryProvider).watch(),
    transcripts: ref.watch(generatedTranscriptsProvider),
    podcasts: ref.watch(podcastRepositoryProvider),
    podcastSettings: ref.watch(podcastPlaybackSettingsRepositoryProvider),
    downloads: ref.watch(downloadManagerProvider),
    jobs: ref.watch(transcriptionJobsProvider),
    models: ref.watch(transcriptionModelManagerProvider),
    modelPreferences: ref.watch(transcriptionModelPreferencesProvider),
    manualRequested: manualRequested(),
    deviceLanguage: () => ref.read(deviceLanguageProvider),
  );
  ref.onDispose(() {
    unawaited(queue.dispose());
    unawaited(manual.close());
  });
  return queue;
});

/// What the queue is doing now.
final autoTranscriptionStateProvider = StreamProvider<AutoTranscriptionState>(
  (ref) => ref.watch(autoTranscriptionQueueProvider).watch(),
);

/// The episodes waiting in the queue on this device (empty when inactive).
final autoTranscriptionPendingProvider =
    StreamProvider<List<AutoTranscriptionItem>>(
      (ref) => ref.watch(autoTranscriptionQueueProvider).watchPending(),
    );

/// The server's transcript quota as the screens show it: 100 MiB, the server
/// default, written as 100 MB. The server's limits are set by its operator
/// and the client cannot read them, so this is only the figure shown beside
/// the used space; "the quota is full" comes from the server's own answer
/// (`transcriptQuotaFullProvider`), never from comparing these numbers.
const transcriptQuotaDisplayBytes = 100 * 1000 * 1000;

/// Where a generated transcript was made, from this device's point of view.
enum TranscriptOrigin {
  /// This device made it.
  thisDevice,

  /// Another device of the account that is a Mac made it (`macos`).
  yourMac,

  /// Another device made it, not a Mac or one that did not say.
  otherDevice,
}

/// One live generated transcript of the local synced ledger
/// (`generated_transcripts`, rows not removed).
class GeneratedTranscriptEntry {
  const GeneratedTranscriptEntry({
    required this.feedUrl,
    required this.guid,
    required this.size,
    required this.createdAt,
    this.originPlatform,
    this.fromOtherDevice = false,
    this.downloaded = true,
  });

  /// The normalized feed URL.
  final Uri feedUrl;
  final String guid;

  /// Bytes of the WebVTT, uncompressed.
  final int size;
  final DateTime createdAt;

  /// `macos`, `ios`, `android`, `windows` or `linux`; null when it was not
  /// said.
  final String? originPlatform;

  /// Made by a device other than this installation.
  final bool fromOtherDevice;

  /// This device holds the text (false while it waits to be fetched).
  final bool downloaded;

  /// Made by a Mac, this one or another.
  bool get madeOnMac => originPlatform == 'macos';

  TranscriptOrigin get origin => !fromOtherDevice
      ? TranscriptOrigin.thisDevice
      : madeOnMac
      ? TranscriptOrigin.yourMac
      : TranscriptOrigin.otherDevice;
}

/// The live generated transcripts of the synced ledger, newest first. The
/// used space of the server quota is estimated from them: the sum of their
/// `size`, which is the uncompressed text, so it is never less than what the
/// server keeps (it stores them compressed). Tests override it.
final generatedTranscriptEntriesProvider =
    StreamProvider<List<GeneratedTranscriptEntry>>((ref) {
      final db = ref.watch(databaseProvider);
      final query = db.select(db.generatedTranscripts)
        ..where((t) => t.removed.equals(false))
        ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]);
      return query.watch().asyncMap((rows) async {
        final own = await db.deviceId();
        return [
          for (final r in rows)
            GeneratedTranscriptEntry(
              feedUrl: Uri.parse(r.feedUrl),
              guid: r.guid,
              size: r.size,
              createdAt: r.createdAt,
              originPlatform: r.originPlatform,
              fromOtherDevice: r.originDeviceId != own,
              downloaded: r.downloaded,
            ),
        ];
      });
    });

/// The live generated transcript of an episode (feed URL, GUID), null when
/// there is none (or the ledger has not loaded).
final generatedTranscriptEntryProvider = Provider.autoDispose
    .family<GeneratedTranscriptEntry?, (Uri, String)>((ref, episode) {
      final feed = normalizeFeedUrl(episode.$1);
      final entries = ref.watch(generatedTranscriptEntriesProvider).value;
      if (entries == null) return null;
      for (final e in entries) {
        if (e.guid == episode.$2 && normalizeFeedUrl(e.feedUrl) == feed) {
          return e;
        }
      }
      return null;
    });

/// When the settings of a podcast last changed (their sync stamp), null when
/// it has none. Other devices read it as the earliest moment "Always" can have
/// been chosen (S13). Tests override it.
final podcastAutoTranscribeStampProvider =
    StreamProvider.family<DateTime?, Uri>((ref, feedUrl) {
      final db = ref.watch(databaseProvider);
      return (db.select(db.podcastPlaybackSettings)..where(
            (t) => t.feedUrl.equals(normalizeFeedUrl(feedUrl).toString()),
          ))
          .watchSingleOrNull()
          .map((row) => row?.updatedAt);
    });

/// What an episode row says about automatic transcription.
enum EpisodeTranscriptMark {
  none,

  /// A Mac made its transcript (this one or another).
  transcribedByMac,

  /// Waiting for the Mac.
  pendingOnMac,
}

/// What [episodeTranscriptMarkProvider] needs to know about an episode.
typedef EpisodeMarkKey = ({
  Uri feedUrl,
  String guid,
  DateTime? publishedAt,
  bool hasFeedTranscript,
});

/// The key of [episode] of [podcast].
EpisodeMarkKey episodeMarkKey(Podcast podcast, Episode episode) => (
  feedUrl: normalizeFeedUrl(podcast.feedUrl),
  guid: episode.guid,
  publishedAt: episode.publishedAt,
  hasFeedTranscript: episode.transcripts.isNotEmpty,
);

/// The mark of an episode (S3, S13).
///
/// - A live generated transcript made on a Mac: [EpisodeTranscriptMark.transcribedByMac];
///   one made anywhere else: none (nothing else is claimed).
/// - Pending, **on the Mac**: the episode is in the queue's pending list.
/// - Pending, **on every other device** (inferred, the general switch is
///   Mac-only and not synced): the podcast's own choice is Always, the
///   episode was published after the podcast's settings last changed, and it
///   has neither a feed nor a generated transcript. Back catalog before that
///   moment, "Never" and "follow the general setting" are never marked.
final episodeTranscriptMarkProvider = Provider.autoDispose
    .family<EpisodeTranscriptMark, EpisodeMarkKey>((ref, key) {
      final entry = ref.watch(
        generatedTranscriptEntryProvider((key.feedUrl, key.guid)),
      );
      if (entry != null) {
        return entry.madeOnMac
            ? EpisodeTranscriptMark.transcribedByMac
            : EpisodeTranscriptMark.none;
      }
      if (key.hasFeedTranscript) return EpisodeTranscriptMark.none;
      if (ref.watch(platformServicesProvider).autoTranscription) {
        final pending =
            ref.watch(autoTranscriptionPendingProvider).value ?? const [];
        return pending.any(
              (i) =>
                  i.episode.guid == key.guid &&
                  normalizeFeedUrl(i.podcast.feedUrl) == key.feedUrl,
            )
            ? EpisodeTranscriptMark.pendingOnMac
            : EpisodeTranscriptMark.none;
      }
      final published = key.publishedAt;
      final stamp = ref.watch(podcastAutoTranscribeStampProvider(key.feedUrl));
      final choice = ref
          .watch(podcastPlaybackSettingsProvider(key.feedUrl))
          .value
          ?.autoTranscribe;
      return choice == AutoTranscribe.always &&
              published != null &&
              stamp.value != null &&
              published.isAfter(stamp.value!)
          ? EpisodeTranscriptMark.pendingOnMac
          : EpisodeTranscriptMark.none;
    });
