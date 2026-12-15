import 'dart:async';

import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database/app_database.dart';
import '../data/transcription/auto_transcription_preferences.dart';
import '../data/transcription/auto_transcription_queue.dart';
import '../data/transcription/platform_low_battery_status.dart';
import '../domain/auto_transcription.dart';
import '../domain/low_battery.dart';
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

/// Whether the battery is low (D50). The real reader on macOS, never low
/// elsewhere. Tests override it.
final lowBatteryStatusProvider = Provider<LowBatteryStatus>(
  (ref) => ref.watch(platformServicesProvider).lowBatteryGate
      ? ChannelLowBatteryStatus()
      : const NeverLowBattery(),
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
    lowBattery: ref.watch(lowBatteryStatusProvider).watch(),
    deviceLanguage: () => ref.read(deviceLanguageProvider),
    settingsStamp: (feed) =>
        _watchSettingsStamp(ref.watch(databaseProvider), feed),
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

  /// Another device of the account that is a Windows or Linux computer made
  /// it.
  yourComputer,

  /// Another device made it, not a Mac or one that did not say.
  otherDevice,
}

/// The kind of desktop device a sync platform name is, for the words the UI
/// uses: a Mac is "your Mac", Windows and Linux are "your computer".
enum DesktopKind { mac, computer }

/// [DesktopKind] of an `originPlatform` (`macos`, `windows`, `linux`); null for
/// a phone, an unknown platform or none.
DesktopKind? desktopKindOf(String? originPlatform) => switch (originPlatform) {
  'macos' => DesktopKind.mac,
  'windows' || 'linux' => DesktopKind.computer,
  _ => null,
};

/// The sync platform names of the desktop devices that can transcribe on
/// their own (D35 on the Mac; Windows and Linux when they get the queue).
const desktopPlatforms = ['macos', 'windows', 'linux'];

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

  /// What kind of desktop made it (a Mac, or a Windows or Linux computer);
  /// null when a phone or an unknown device did.
  DesktopKind? get desktop => desktopKindOf(originPlatform);

  /// Made by a desktop device, this one or another.
  bool get madeOnDesktop => desktop != null;

  TranscriptOrigin get origin => !fromOtherDevice
      ? TranscriptOrigin.thisDevice
      : switch (desktop) {
          DesktopKind.mac => TranscriptOrigin.yourMac,
          DesktopKind.computer => TranscriptOrigin.yourComputer,
          null => TranscriptOrigin.otherDevice,
        };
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
    StreamProvider.family<DateTime?, Uri>(
      (ref, feedUrl) =>
          _watchSettingsStamp(ref.watch(databaseProvider), feedUrl),
    );

Stream<DateTime?> _watchSettingsStamp(AppDatabase db, Uri feedUrl) =>
    (db.select(
          db.podcastPlaybackSettings,
        )..where((t) => t.feedUrl.equals(normalizeFeedUrl(feedUrl).toString())))
        .watchSingleOrNull()
        .map((row) => row?.updatedAt);

/// What an episode row says about automatic transcription.
enum EpisodeTranscriptMark {
  none,

  /// A Mac made its transcript (this one or another).
  transcribedByMac,

  /// Waiting for the Mac.
  pendingOnMac,

  /// A Windows or Linux computer made its transcript.
  transcribedByComputer,

  /// Waiting for the desktop computer (the desktops known to the account are
  /// not only Macs).
  pendingOnComputer,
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
        return switch (entry.desktop) {
          DesktopKind.mac => EpisodeTranscriptMark.transcribedByMac,
          DesktopKind.computer => EpisodeTranscriptMark.transcribedByComputer,
          null => EpisodeTranscriptMark.none,
        };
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
      final pendingMark = ref.watch(desktopKindProvider) == DesktopKind.computer
          ? EpisodeTranscriptMark.pendingOnComputer
          : EpisodeTranscriptMark.pendingOnMac;
      final stamp = ref.watch(podcastAutoTranscribeStampProvider(key.feedUrl));
      final choice = ref
          .watch(podcastPlaybackSettingsProvider(key.feedUrl))
          .value
          ?.autoTranscribe;
      return choice == AutoTranscribe.always &&
              published != null &&
              stamp.value != null &&
              published.isAfter(stamp.value!)
          ? pendingMark
          : EpisodeTranscriptMark.none;
    });

/// The episodes the Mac is expected to be queueing, as another device infers
/// them (S13, S14): podcasts whose own choice is Always, published after that
/// podcast's settings last changed, with neither a feed nor a generated
/// transcript; newest first. The general switch is Mac-only and not synced, so
/// it is not part of this list. Empty on the Mac itself (the queue has the real
/// list, `autoTranscriptionPendingProvider`).
final macQueueEstimateProvider = Provider<List<AutoTranscriptionItem>>((ref) {
  if (ref.watch(platformServicesProvider).autoTranscription) return const [];
  final podcasts = ref.watch(subscriptionsProvider).value ?? const <Podcast>[];
  final entries =
      ref.watch(generatedTranscriptEntriesProvider).value ??
      const <GeneratedTranscriptEntry>[];
  final done = {for (final e in entries) (normalizeFeedUrl(e.feedUrl), e.guid)};
  final found = <AutoTranscriptionItem>[];
  for (final podcast in podcasts) {
    final feed = normalizeFeedUrl(podcast.feedUrl);
    final choice = ref
        .watch(podcastPlaybackSettingsProvider(feed))
        .value
        ?.autoTranscribe;
    final since = ref.watch(podcastAutoTranscribeStampProvider(feed)).value;
    if (choice != AutoTranscribe.always || since == null) continue;
    for (final episode in podcast.episodes) {
      final published = episode.publishedAt;
      if (published == null || !published.isAfter(since)) continue;
      if (episode.transcripts.isNotEmpty) continue;
      if (done.contains((feed, episode.guid))) continue;
      found.add(AutoTranscriptionItem(podcast, episode));
    }
  }
  // Newest first; a stable sort keeps the subscription order for ties.
  final indexed = found.indexed.toList()
    ..sort((a, b) {
      final byDate = b.$2.episode.publishedAt!.compareTo(
        a.$2.episode.publishedAt!,
      );
      return byDate != 0 ? byDate : a.$1.compareTo(b.$1);
    });
  return List.unmodifiable([for (final e in indexed) e.$2]);
});

/// What the desktop device is called in the UI. On a Linux or Windows device
/// itself it is always "computer". Elsewhere it comes from the live generated
/// transcripts the account's desktops made: a Mac while it is the only kind
/// (or none is known), "computer" as soon as a Windows or Linux one shows up.
final desktopKindProvider = Provider<DesktopKind>((ref) {
  if (defaultTargetPlatform == TargetPlatform.linux ||
      defaultTargetPlatform == TargetPlatform.windows) {
    return DesktopKind.computer;
  }
  final entries =
      ref.watch(generatedTranscriptEntriesProvider).value ??
      const <GeneratedTranscriptEntry>[];
  final kinds = {for (final e in entries) ?e.desktop};
  return kinds.isEmpty || (kinds.length == 1 && kinds.contains(DesktopKind.mac))
      ? DesktopKind.mac
      : DesktopKind.computer;
});

/// Completes when the database reads behind [macLastSeenProvider] have their
/// first answer, so a one-off read of it is not an empty "not yet". Tests
/// override it.
final desktopSignsLoadedProvider = FutureProvider<void>((ref) async {
  await ref.watch(_desktopTranscriptRowsProvider.future);
  await ref.watch(_settingsStampsProvider.future);
});

/// Whether the account has another desktop device that transcribes on its own
/// (Mac, Windows or Linux): it made a live generated transcript, or showed
/// signs of life ([macLastSeenProvider]). Always false on a desktop device
/// itself (it is the one that transcribes).
final transcribingDesktopAvailableProvider = Provider<bool>((ref) {
  if (ref.watch(platformServicesProvider).autoTranscription) return false;
  final entries =
      ref.watch(generatedTranscriptEntriesProvider).value ??
      const <GeneratedTranscriptEntry>[];
  return entries.any((e) => e.madeOnDesktop && e.fromOtherDevice) ||
      ref.watch(macLastSeenProvider) != null;
});

/// When a desktop device (a Mac, or a Windows or Linux computer) of this
/// account last showed signs of life, null when none ever did (S13). The name
/// stays from when only the Mac existed. Nothing is sent for it: it is the
/// latest of the stamp of a live generated transcript made on a desktop, and
/// the stamp of a podcast setting written by a device that made one.
final macLastSeenProvider = Provider<DateTime?>((ref) {
  final transcripts =
      ref.watch(_desktopTranscriptRowsProvider).value ??
      const <GeneratedTranscriptRow>[];
  final settings =
      ref.watch(_settingsStampsProvider).value ??
      const <PodcastPlaybackSettingsRow>[];
  DateTime? latest;
  void see(DateTime at) {
    if (latest == null || at.isAfter(latest!)) latest = at;
  }

  final macs = <String>{};
  for (final r in transcripts) {
    if (r.originDeviceId.isEmpty) continue;
    macs.add(r.originDeviceId);
    // Stamped by the Mac itself and live: a later delete or edit elsewhere
    // says nothing about the Mac.
    if (!r.removed && r.deviceId == r.originDeviceId) see(r.updatedAt);
  }
  for (final r in settings) {
    if (macs.contains(r.deviceId)) see(r.updatedAt);
  }
  return latest;
});

/// Every ledger row made on a desktop device, tombstones too (they still name
/// its device id).
final _desktopTranscriptRowsProvider =
    StreamProvider<List<GeneratedTranscriptRow>>((ref) {
      final db = ref.watch(databaseProvider);
      return (db.select(
        db.generatedTranscripts,
      )..where((t) => t.originPlatform.isIn(desktopPlatforms))).watch();
    });

final _settingsStampsProvider =
    StreamProvider<List<PodcastPlaybackSettingsRow>>((ref) {
      final db = ref.watch(databaseProvider);
      return db.select(db.podcastPlaybackSettings).watch();
    });

/// Opening BlackholeCast when the user signs in to the Mac (S14): a login item
/// of the app itself (`SMAppService.mainApp`, macOS 13 and later).
abstract interface class OpenAtLoginService {
  /// False where the system has no such login item (macOS 12, other platforms).
  Future<bool> isSupported();

  /// Whether the system has the login item enabled (read back from it).
  Future<bool> isEnabled();

  /// Registers or unregisters the login item and returns what the system now
  /// says; throws when the system refuses.
  Future<bool> setEnabled(bool enabled);
}

/// The `blackholecast/login_item` channel of `MainFlutterWindow.swift`
/// (`isSupported`, `isEnabled`, `setEnabled`). A missing handler (a platform
/// without it) means unsupported.
class ChannelOpenAtLoginService implements OpenAtLoginService {
  ChannelOpenAtLoginService([
    MethodChannel channel = const MethodChannel('blackholecast/login_item'),
  ]) : _channel = channel;

  final MethodChannel _channel;

  @override
  Future<bool> isSupported() async {
    try {
      return await _channel.invokeMethod<bool>('isSupported') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> isEnabled() async =>
      await _channel.invokeMethod<bool>('isEnabled') ?? false;

  @override
  Future<bool> setEnabled(bool enabled) async =>
      await _channel.invokeMethod<bool>('setEnabled', enabled) ?? false;
}

/// Where the login item lives. Tests override it.
final openAtLoginServiceProvider = Provider<OpenAtLoginService>(
  (ref) => ChannelOpenAtLoginService(),
);

/// The state of the login item: null where it is unsupported (the row is
/// hidden), else whether the system has it enabled. [OpenAtLoginController.set]
/// always ends by reading the state back from the system, so a refusal (the
/// user must approve it in System Settings) leaves the switch off.
final openAtLoginProvider = AsyncNotifierProvider<OpenAtLoginController, bool?>(
  OpenAtLoginController.new,
);

class OpenAtLoginController extends AsyncNotifier<bool?> {
  @override
  Future<bool?> build() async {
    final service = ref.watch(openAtLoginServiceProvider);
    return await service.isSupported() ? await service.isEnabled() : null;
  }

  Future<void> set(bool enabled) async {
    final service = ref.read(openAtLoginServiceProvider);
    try {
      state = AsyncData(await service.setEnabled(enabled));
    } catch (_) {
      state = AsyncData(await service.isEnabled());
    }
  }
}

/// Whether some subscribed podcast is on Always: the Mac transcribes it with
/// the general switch off too (S14).
final anyPodcastAlwaysProvider = Provider<bool>((ref) {
  final podcasts = ref.watch(subscriptionsProvider).value ?? const <Podcast>[];
  var any = false;
  for (final podcast in podcasts) {
    final choice = ref
        .watch(
          podcastPlaybackSettingsProvider(normalizeFeedUrl(podcast.feedUrl)),
        )
        .value
        ?.autoTranscribe;
    if (choice == AutoTranscribe.always) any = true;
  }
  return any;
});
