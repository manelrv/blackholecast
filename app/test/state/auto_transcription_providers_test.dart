import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/data/transcription/platform_low_battery_status.dart';
import 'package:blackholecast/domain/auto_transcription.dart';
import 'package:blackholecast/domain/low_battery.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/transcription_model.dart';
import 'package:blackholecast/state/auto_transcription.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/state/transcribe_requests.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_account_repository.dart';
import '../support/fake_auto_transcription_support.dart';
import '../support/fake_download_manager.dart';
import '../support/fake_low_battery_status.dart';
import '../support/fake_model_manager.dart';
import '../support/fake_podcast_playback_settings_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_transcription_jobs.dart';

final _feed = Uri.parse('https://p.example/feed');
final _podcast = Podcast(
  feedUrl: _feed,
  title: 'P',
  language: 'es',
  episodes: [
    Episode(
      guid: 'a',
      title: 'A',
      enclosure: Enclosure(url: Uri.parse('https://cdn.example/a.mp3')),
      publishedAt: DateTime.utc(2026, 12, 2),
    ),
  ],
);

Future<void> settle() async {
  for (var i = 0; i < 40; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late AppDatabase db;
  late FakeDownloadManager downloads;
  late FakeAutoTranscriptionPreferences prefs;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    downloads = FakeDownloadManager();
    prefs = FakeAutoTranscriptionPreferences(DateTime.utc(2026, 12, 1));
  });
  tearDown(() => db.close());

  ProviderContainer container(
    TargetPlatform platform, {
    LowBatteryStatus? battery,
  }) {
    final models = FakeModelManager()
      ..set(TranscriptionModelId.standard, const ModelStatus.ready());
    final c = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        platformServicesProvider.overrideWithValue(
          platformServicesFor(platform),
        ),
        autoTranscriptionPreferencesProvider.overrideWithValue(prefs),
        accountRepositoryProvider.overrideWithValue(
          FakeAccountRepository(const SignedIn(email: 'a@b.c')),
        ),
        podcastRepositoryProvider.overrideWithValue(
          FakePodcastRepository([_podcast]),
        ),
        podcastPlaybackSettingsRepositoryProvider.overrideWithValue(
          FakePodcastPlaybackSettingsRepository(),
        ),
        downloadManagerProvider.overrideWithValue(downloads),
        transcriptionJobsProvider.overrideWithValue(FakeTranscriptionJobs()),
        transcriptionModelManagerProvider.overrideWithValue(models),
        transcriptionModelPreferencesProvider.overrideWithValue(
          FakeTranscriptionModelPreferences(),
        ),
        deviceLanguageProvider.overrideWithValue('en-US'),
        if (battery != null)
          lowBatteryStatusProvider.overrideWithValue(battery),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('on macOS the provider runs the queue', () async {
    final c = container(TargetPlatform.macOS, battery: FakeLowBatteryStatus());
    c.listen(autoTranscriptionStateProvider, (_, _) {});
    await settle();
    expect(downloads.enqueueCalls, hasLength(1));
    expect(downloads.temporaryKeys, hasLength(1));
    expect(c.read(autoTranscriptionQueueProvider).pending, hasLength(1));
  });

  test('D50: on macOS a low battery makes the queue wait', () async {
    final battery = FakeLowBatteryStatus(true);
    final c = container(TargetPlatform.macOS, battery: battery);
    c.listen(autoTranscriptionStateProvider, (_, _) {});
    await settle();
    expect(downloads.enqueueCalls, isEmpty);
    expect(
      c.read(autoTranscriptionQueueProvider).state,
      const AutoTranscriptionPaused(AutoTranscriptionPauseReason.lowBattery),
    );
    battery.set(false);
    await settle();
    expect(downloads.enqueueCalls, hasLength(1));
  });

  test('D50: the real reader is macOS only; elsewhere never low', () {
    for (final p in TargetPlatform.values) {
      final status = container(p).read(lowBatteryStatusProvider);
      expect(
        status is ChannelLowBatteryStatus,
        p == TargetPlatform.macOS,
        reason: '$p',
      );
    }
    expect(
      container(TargetPlatform.linux).read(lowBatteryStatusProvider).watch(),
      emits(false),
    );
  });

  test('on iOS the queue is inert', () async {
    final c = container(TargetPlatform.iOS);
    c.listen(autoTranscriptionStateProvider, (_, _) {});
    await settle();
    expect(downloads.enqueueCalls, isEmpty);
    expect(c.read(autoTranscriptionQueueProvider).pending, isEmpty);
    expect(
      c.read(autoTranscriptionQueueProvider).state,
      isA<AutoTranscriptionIdle>(),
    );
  });

  test(
    'a "transcribe when downloaded" request of the user goes first',
    () async {
      final c = container(
        TargetPlatform.macOS,
        battery: FakeLowBatteryStatus(),
      );
      c
          .read(pendingTranscriptionsProvider.notifier)
          .add(_podcast, _podcast.episodes.single);
      c.listen(autoTranscriptionStateProvider, (_, _) {});
      await settle();
      expect(downloads.enqueueCalls, isEmpty);
      c
          .read(pendingTranscriptionsProvider.notifier)
          .remove(_feed, _podcast.episodes.single.guid);
      await settle();
      expect(downloads.enqueueCalls, hasLength(1));
    },
  );

  test('the general setting provider follows the preferences', () async {
    final c = container(TargetPlatform.macOS);
    final seen = <bool>[];
    c.listen(
      autoTranscriptionSettingProvider,
      (_, next) => seen.add(next.value?.enabled ?? false),
      fireImmediately: true,
    );
    await settle();
    expect(seen.last, isTrue);
    prefs.set(null);
    await settle();
    expect(seen.last, isFalse);
  });
}
