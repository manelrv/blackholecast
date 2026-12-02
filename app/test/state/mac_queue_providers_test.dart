import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/state/auto_transcription.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_podcast_repository.dart';

/// What the other devices show of the Mac's queue (S13, S14): the inferred
/// pending list and when a Mac was last seen.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  final stamp = DateTime.utc(2026, 12, 1, 12);
  final newer = DateTime.utc(2026, 12, 1, 18);
  final older = DateTime.utc(2026, 12, 1, 6);

  Episode ep(String guid, DateTime? at, {bool feedTranscript = false}) =>
      Episode(
        guid: guid,
        title: 'Episode $guid',
        enclosure: Enclosure(url: Uri.parse('https://cdn.example/$guid.mp3')),
        publishedAt: at,
        transcripts: [
          if (feedTranscript)
            TranscriptRef(
              url: Uri.parse('https://x/t.vtt'),
              mimeType: 'text/vtt',
            ),
        ],
      );
  Podcast pod(String name, List<Episode> episodes) => Podcast(
    feedUrl: Uri.parse('https://$name.example/feed'),
    title: name,
    episodes: episodes,
  );
  Uri feed(String name) => Uri.parse('https://$name.example/feed');

  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<void> setting(
    String name, {
    String? choice,
    DateTime? at,
    String device = 'phone',
  }) => db
      .into(db.podcastPlaybackSettings)
      .insertOnConflictUpdate(
        PodcastPlaybackSettingsCompanion.insert(
          feedUrl: feed(name).toString(),
          updatedAt: at ?? stamp,
          deviceId: device,
          autoTranscribe: Value(choice),
        ),
      );

  Future<void> transcript(
    String name,
    String guid, {
    String? platform,
    String origin = 'mac1',
    String stampedBy = 'mac1',
    DateTime? at,
    bool removed = false,
  }) => db
      .into(db.generatedTranscripts)
      .insertOnConflictUpdate(
        GeneratedTranscriptsCompanion.insert(
          id: '$name-$guid',
          feedUrl: feed(name).toString(),
          guid: guid,
          size: 10,
          sha256: 'x',
          createdAt: at ?? stamp,
          updatedAt: at ?? stamp,
          deviceId: stampedBy,
          originDeviceId: Value(origin),
          originPlatform: Value(platform),
          removed: Value(removed),
        ),
      );

  ProviderContainer container(
    List<Podcast> podcasts, {
    TargetPlatform platform = TargetPlatform.iOS,
  }) {
    final c = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        platformServicesProvider.overrideWithValue(
          platformServicesFor(platform),
        ),
        podcastRepositoryProvider.overrideWithValue(
          FakePodcastRepository(podcasts),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<List<String>> estimate(ProviderContainer c) async {
    c.listen(macQueueEstimateProvider, (_, _) {});
    await pumpEventQueue();
    return [for (final i in c.read(macQueueEstimateProvider)) i.episode.guid];
  }

  group('macQueueEstimateProvider', () {
    test('always + published after the setting stamp + no transcript: '
        'listed, newest first; everything else is not', () async {
      final c = container([
        pod('al', [
          ep('a-new', newer),
          ep('a-newest', newer.add(const Duration(hours: 1))),
          ep('a-old', older),
          ep('a-undated', null),
          ep('a-feed', newer, feedTranscript: true),
          ep('a-done', newer),
        ]),
        pod('ne', [ep('n1', newer)]),
        pod('fo', [ep('f1', newer)]),
        pod('nostamp', [ep('s1', newer)]),
      ]);
      await setting('al', choice: 'always');
      await setting('ne', choice: 'never');
      await setting('fo');
      await transcript('al', 'a-done', platform: 'macos');
      expect(await estimate(c), ['a-newest', 'a-new']);
    });

    test('a podcast set to always but never changed (no row) is not '
        'listed', () async {
      final c = container([
        pod('al', [ep('a1', newer)]),
      ]);
      expect(await estimate(c), isEmpty);
    });

    test('a transcript from any device counts as done; a tombstone does '
        'not', () async {
      final c = container([
        pod('al', [ep('a1', newer), ep('a2', newer)]),
      ]);
      await setting('al', choice: 'always');
      await transcript('al', 'a1', platform: 'ios', origin: 'p');
      await transcript('al', 'a2', platform: 'macos', removed: true);
      expect(await estimate(c), ['a2']);
    });

    test('follows changes: the count grows when always is chosen', () async {
      final c = container([
        pod('al', [ep('a1', newer)]),
      ]);
      expect(await estimate(c), isEmpty);
      await setting('al', choice: 'always');
      await pumpEventQueue();
      expect(c.read(macQueueEstimateProvider), hasLength(1));
    });

    test('on the Mac itself it is empty (the queue has the list)', () async {
      final c = container([
        pod('al', [ep('a1', newer)]),
      ], platform: TargetPlatform.macOS);
      await setting('al', choice: 'always');
      expect(await estimate(c), isEmpty);
    });
  });

  group('macLastSeenProvider', () {
    Future<DateTime?> seen(ProviderContainer c) async {
      c.listen(macLastSeenProvider, (_, _) {});
      await pumpEventQueue();
      return c.read(macLastSeenProvider);
    }

    test('null when no Mac ever made a transcript', () async {
      final c = container(const []);
      await transcript('al', 'x', platform: 'ios', origin: 'p', stampedBy: 'p');
      expect(await seen(c), isNull);
    });

    test('the latest stamp of a live transcript made and stamped by a '
        'Mac', () async {
      final c = container(const []);
      await transcript('al', 'x', platform: 'macos', at: older);
      await transcript('al', 'y', platform: 'macos', at: stamp);
      await transcript(
        'al',
        'z',
        platform: 'ios',
        origin: 'p',
        stampedBy: 'p',
        at: newer,
      );
      // Deleted later by the phone: not a sign of the Mac.
      await transcript(
        'al',
        'w',
        platform: 'macos',
        stampedBy: 'phone',
        at: newer,
        removed: true,
      );
      expect(await seen(c), stamp);
    });

    test('a podcast setting written by a Mac device counts; one from '
        'another device does not', () async {
      final c = container(const []);
      await transcript('al', 'x', platform: 'macos', at: older);
      await setting('al', choice: 'always', at: newer, device: 'mac1');
      await setting(
        'bo',
        choice: 'always',
        at: newer.add(const Duration(hours: 5)),
      );
      expect(await seen(c), newer);
    });

    test('a Windows or Linux computer counts as a desktop too', () async {
      final c = container(const []);
      await transcript('al', 'x', platform: 'windows', at: older);
      await transcript('al', 'y', platform: 'linux', at: stamp);
      expect(await seen(c), stamp);
    });

    test('updates when a new Mac transcript arrives', () async {
      final c = container(const []);
      expect(await seen(c), isNull);
      await transcript('al', 'x', platform: 'macos', at: stamp);
      await pumpEventQueue();
      expect(c.read(macLastSeenProvider), stamp);
    });
  });
}
