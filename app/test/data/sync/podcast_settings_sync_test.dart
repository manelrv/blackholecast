import 'dart:async';

import 'package:blackholecast/data/api/generated/exports.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/sync/sync_transport.dart';
import 'package:blackholecast/domain/playback_effects.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:blackholecast/domain/sync.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// The `podcast_settings` item kind (S18, S19): what the engine sends, how it
/// applies a remote one, the server's authoritative stamps and the session
/// fence, and two devices converging.
void main() {
  late FakeSyncServer server;
  late SyncDevice a;
  late SyncDevice b;
  late String id;

  final feed = Uri.parse('https://a.example.com/feed');
  final feedKey = feed.toString();
  const remoteFeed = 'https://remote.example.com/feed';
  final t0 = ms(syncEpoch);

  setUp(() async {
    server = FakeSyncServer(clock: () => a.now);
    a = SyncDevice(server);
    b = SyncDevice(server);
    id = await a.db.deviceId();
  });

  String smaller(String deviceId) => deviceId.substring(0, deviceId.length - 1);
  String larger(String deviceId) => '${deviceId}z';

  List<Map<String, Object?>> sent(SyncDevice d) => [
    for (final request in server.requests)
      for (final item
          in (((request['changes'] as Map?) ?? const {})['podcast_settings']
                  as List?) ??
              const [])
        item as Map<String, Object?>,
  ];

  Future<PodcastPlaybackSettingsRow?> row(SyncDevice d, [String? url]) =>
      (d.db.select(
        d.db.podcastPlaybackSettings,
      )..where((r) => r.feedUrl.equals(url ?? feedKey))).getSingleOrNull();

  group('what is sent', () {
    test('the item is built from the current row, with an explicit null '
        'speed', () async {
      await a.podcastSettings.setSkipIntro(feed, 30);
      a.now = a.now.add(const Duration(minutes: 1));
      await a.podcastSettings.setSkipOutro(feed, 45);

      await a.sync();

      // trim_level and voice_boost are omitted when null (follow global).
      expect(sent(a), [
        {
          'feed_url': feedKey,
          'speed': null,
          'skip_intro_seconds': 30,
          'skip_outro_seconds': 45,
          'episode_sort': null,
          'updated_at': inInclusiveRange(
            ms(syncEpoch.add(const Duration(minutes: 1))),
            ms(syncEpoch.add(const Duration(minutes: 1))) + 50,
          ),
          'device_id': id,
        },
      ]);
      expect(await a.outbox(), isEmpty, reason: 'acknowledged');
      expect(server.podcastSettings('u1', feedKey), isNotNull);
    });

    test(
      'trim level and boost go as a name and a bool; null stays null',
      () async {
        await a.podcastSettings.setTrimLevel(feed, TrimLevel.strong);
        await a.podcastSettings.setVoiceBoost(feed, false);
        await a.sync();
        expect(sent(a).single['trim_level'], 'strong');
        expect(sent(a).single['voice_boost'], false);
        expect(server.podcastSettings('u1', feedKey)?['trim_level'], 'strong');
      },
    );

    test('a remote item with trim and boost is applied; null follows '
        'global', () async {
      server.seedPodcastSettings(
        'u1',
        feedUrl: feedKey,
        trimLevel: 'light',
        voiceBoost: true,
        updatedAt: t0 + 1000,
      );
      await a.sync();
      var r = (await row(a))!;
      expect([r.trimLevel, r.voiceBoost], ['light', true]);
      server.seedPodcastSettings('u1', feedUrl: feedKey, updatedAt: t0 + 2000);
      await a.sync();
      r = (await row(a))!;
      expect([r.trimLevel, r.voiceBoost], [null, null]);
    });

    test('a remote item with an unknown trim level is refused', () async {
      server.seedPodcastSettings(
        'u1',
        feedUrl: feedKey,
        trimLevel: 'extreme',
        updatedAt: t0 + 1000,
      );
      await a.sync();
      expect(await row(a), isNull);
    });

    test('auto transcribe goes as a name and is omitted when null (follow the '
        'general setting)', () async {
      await a.podcastSettings.setAutoTranscribe(feed, AutoTranscribe.always);
      await a.sync();
      expect(sent(a).single['auto_transcribe'], 'always');
      expect(
        server.podcastSettings('u1', feedKey)?['auto_transcribe'],
        'always',
      );
      a.now = a.now.add(const Duration(minutes: 1));
      await a.podcastSettings.setAutoTranscribe(feed, AutoTranscribe.never);
      await a.sync();
      expect(sent(a).last['auto_transcribe'], 'never');
      a.now = a.now.add(const Duration(minutes: 1));
      await a.podcastSettings.setAutoTranscribe(feed, null);
      await a.sync();
      expect(sent(a).last.containsKey('auto_transcribe'), isFalse);
      expect((await row(a))!.autoTranscribe, isNull);
    });

    test('a remote item with auto_transcribe is applied; null or a missing '
        'key (an older server) follows the general setting', () async {
      server.seedPodcastSettings(
        'u1',
        feedUrl: feedKey,
        autoTranscribe: 'never',
        updatedAt: t0 + 1000,
      );
      await a.sync();
      expect((await row(a))!.autoTranscribe, 'never');
      server.seedPodcastSettings('u1', feedUrl: feedKey, updatedAt: t0 + 2000);
      await a.sync();
      expect((await row(a))!.autoTranscribe, isNull);
      server.seedPodcastSettings(
        'u1',
        feedUrl: feedKey,
        autoTranscribe: 'always',
        updatedAt: t0 + 3000,
      );
      await a.sync();
      expect((await row(a))!.autoTranscribe, 'always');
      // An item without the key at all, as a server from before it sends.
      server.seedRawPodcastSettings('u1', {
        'feed_url': feedKey,
        'speed': null,
        'skip_intro_seconds': 5,
        'skip_outro_seconds': 0,
        'episode_sort': null,
        'updated_at': t0 + 4000,
        'device_id': 'other-device',
      });
      await a.sync();
      final r = (await row(a))!;
      expect([r.autoTranscribe, r.skipIntroSeconds], [null, 5]);
    });

    test('a remote item with an unknown auto_transcribe value is refused '
        '(like an unknown trim level); an unknown extra field is '
        'ignored', () async {
      server.seedRawPodcastSettings('u1', {
        'feed_url': feedKey,
        'speed': null,
        'skip_intro_seconds': 5,
        'skip_outro_seconds': 0,
        'auto_transcribe': 'sometimes',
        'episode_sort': null,
        'updated_at': t0 + 1000,
        'device_id': 'other-device',
      });
      await a.sync();
      expect(await row(a), isNull);
      server.seedRawPodcastSettings('u1', {
        'feed_url': feedKey,
        'speed': null,
        'skip_intro_seconds': 5,
        'skip_outro_seconds': 0,
        'auto_transcribe': 'always',
        'episode_sort': null,
        'future_field': {'x': 1},
        'updated_at': t0 + 2000,
        'device_id': 'other-device',
      });
      await a.sync();
      final r = (await row(a))!;
      expect([r.autoTranscribe, r.skipIntroSeconds], ['always', 5]);
    });

    test('a speed goes as a number', () async {
      await a.podcastSettings.setSpeed(feed, 1.3);
      await a.sync();
      expect(sent(a).single['speed'], 1.3);
    });

    test('only what was queued is sent', () async {
      await a.podcastSettings.setSpeed(feed, 1.3);
      await a.sync();
      server.requests.clear();
      await a.sync();
      expect(sent(a), isEmpty);
    });

    test('the first sync of an account sends every stored row', () async {
      await a.podcastSettings.setSpeed(feed, 1.3);
      await a.podcastSettings.setSkipIntro(Uri.parse(remoteFeed), 10);
      await a.db.delete(a.db.syncOutbox).go();
      await a.sync();
      expect({for (final i in sent(a)) i['feed_url']}, {feedKey, remoteFeed});
    });

    test('a row for a podcast that is not subscribed (any more) '
        'still syncs', () async {
      await a.podcasts.subscribe(feed);
      await a.podcastSettings.setSkipOutro(feed, 20);
      await a.podcasts.unsubscribe(feed);
      await a.sync();
      expect(server.podcastSettings('u1', feedKey)?['skip_outro_seconds'], 20);
    });

    test('an item the server would refuse is dropped, the rest goes', () async {
      await a.podcastSettings.setSpeed(feed, 1.3);
      for (final bad in [
        'ftp://x.example.com/feed',
        'https://user:pw@x.example.com/feed',
        'https://x.example.com/${'a' * 2100}',
      ]) {
        await a.db
            .into(a.db.podcastPlaybackSettings)
            .insert(
              PodcastPlaybackSettingsCompanion.insert(
                feedUrl: bad,
                updatedAt: syncEpoch,
                deviceId: id,
              ),
            );
        await a.db.enqueueSync(SyncKind.podcastSettings, bad);
      }
      await a.sync();
      expect({for (final i in sent(a)) i['feed_url']}, {feedKey});
      expect(await a.outbox(), isEmpty);
    });

    test('a stored value that is not valid is not sent', () async {
      await a.db
          .into(a.db.podcastPlaybackSettings)
          .insert(
            PodcastPlaybackSettingsCompanion.insert(
              feedUrl: feedKey,
              speed: const Value(9.0),
              skipIntroSeconds: const Value(7),
              updatedAt: syncEpoch,
              deviceId: id,
            ),
          );
      await a.db.enqueueSync(SyncKind.podcastSettings, feedKey);
      await a.sync();
      expect(sent(a), isEmpty);
      expect(await a.outbox(), isEmpty);
    });
  });

  group('applying', () {
    setUp(() async {
      // Bound to the account already: no snapshot of local rows below.
      await a.sync();
      server.requests.clear();
    });

    test('a newer remote item writes the value and the stamp, and queues '
        'nothing', () async {
      server.seedPodcastSettings(
        'u1',
        feedUrl: feedKey,
        speed: 1.8,
        skipIntroSeconds: 15,
        skipOutroSeconds: 180,
        updatedAt: t0 + 10,
        deviceId: 'dev-x',
      );
      await a.sync();
      expect(
        await a.podcastSettings.watch(feed).first,
        const PodcastPlaybackSettings(
          speed: 1.8,
          skipIntroSeconds: 15,
          skipOutroSeconds: 180,
        ),
      );
      final r = (await row(a))!;
      expect(r.updatedAt.toUtc().millisecondsSinceEpoch, t0 + 10);
      expect(r.deviceId, 'dev-x');
      expect(await a.outbox(), isEmpty);
    });

    test('a null speed clears the local one', () async {
      await a.podcastSettings.setSpeed(feed, 2.0);
      await a.sync();
      a.now = a.now.add(const Duration(hours: 1));
      server.seedPodcastSettings(
        'u1',
        feedUrl: feedKey,
        speed: null,
        skipIntroSeconds: 5,
        updatedAt: ms(a.now),
      );
      await a.sync();
      expect(
        await a.podcastSettings.watch(feed).first,
        const PodcastPlaybackSettings(skipIntroSeconds: 5),
      );
    });

    test('an older remote item changes nothing', () async {
      a.now = a.now.add(const Duration(hours: 1));
      await a.podcastSettings.setSpeed(feed, 1.5);
      await a.engine.run();
      server.seedPodcastSettings(
        'u1',
        feedUrl: feedKey,
        speed: 2.5,
        updatedAt: t0,
      );
      await a.sync();
      expect((await a.podcastSettings.watch(feed).first).speed, 1.5);
    });

    test('a tie goes to the greater device id', () async {
      await a.podcastSettings.setSpeed(feed, 1.5);
      await a.engine.run();
      final stamp = ms((await row(a))!.updatedAt);
      server.seedPodcastSettings(
        'u1',
        feedUrl: feedKey,
        speed: 2.5,
        updatedAt: stamp,
        deviceId: smaller(id),
      );
      await a.sync();
      expect((await a.podcastSettings.watch(feed).first).speed, 1.5);
      server.seedPodcastSettings(
        'u1',
        feedUrl: feedKey,
        speed: 2.5,
        updatedAt: stamp,
        deviceId: larger(id),
      );
      await a.sync();
      expect((await a.podcastSettings.watch(feed).first).speed, 2.5);
    });

    test('a missing local row is older than anything', () async {
      server.seedPodcastSettings(
        'u1',
        feedUrl: remoteFeed,
        skipOutroSeconds: 10,
        updatedAt: 1,
      );
      await a.sync();
      expect(
        (await a.podcastSettings.watch(Uri.parse(remoteFeed)).first)
            .skipOutroSeconds,
        10,
      );
    });

    test('feed URLs are normalized', () async {
      server.seedPodcastSettings(
        'u1',
        feedUrl: 'HTTPS://Remote.Example.com/feed',
        skipIntroSeconds: 5,
        updatedAt: t0 + 1,
      );
      await a.sync();
      expect(await row(a, remoteFeed), isNotNull);
    });

    test('invalid items are ignored', () async {
      var at = t0 + 1;
      void seed(String url, {double? speed, int intro = 0, int outro = 0}) =>
          server.seedPodcastSettings(
            'u1',
            feedUrl: url,
            speed: speed,
            skipIntroSeconds: intro,
            skipOutroSeconds: outro,
            updatedAt: at++,
          );
      seed('https://x.example.com/1', speed: 9.0);
      seed('https://x.example.com/2', speed: 0.2);
      seed('https://x.example.com/3', speed: 1.25);
      seed('https://x.example.com/4', intro: 7);
      seed('https://x.example.com/5', outro: 185);
      seed('https://x.example.com/6', intro: -5);
      seed('ftp://x.example.com/7', intro: 5);
      await a.sync();
      expect(await a.db.select(a.db.podcastPlaybackSettings).get(), isEmpty);
    });

    test(
      'a credentialed URL cannot overwrite the normalized local row',
      () async {
        await a.podcastSettings.setSkipIntro(feed, 15);
        await a.sync();
        final before = await row(a);
        a.now = a.now.add(const Duration(minutes: 1));
        final stamp = ms(a.now);
        server.seedPodcastSettings(
          'u1',
          feedUrl: 'https://user:pw@a.example.com/feed',
          skipIntroSeconds: 60,
          updatedAt: stamp,
        );
        server.seedPodcastSettings(
          'u1',
          feedUrl: remoteFeed,
          skipOutroSeconds: 10,
          updatedAt: stamp,
        );
        await a.sync();
        expect(await row(a), before);
        expect((await row(a, remoteFeed))?.skipOutroSeconds, 10);
      },
    );

    test('a fractional skip entry is skipped, and its valid siblings still '
        'apply', () async {
      await a.podcastSettings.setSkipIntro(feed, 15);
      await a.sync();
      final before = await row(a);
      a.now = a.now.add(const Duration(minutes: 1));
      server.seedRawPodcastSettings('u1', {
        'feed_url': feedKey,
        'speed': null,
        'skip_intro_seconds': 12.5,
        'skip_outro_seconds': 0,
        'episode_sort': null,
        'updated_at': ms(a.now),
        'device_id': 'other-device',
      });
      server.seedPodcastSettings(
        'u1',
        feedUrl: remoteFeed,
        skipOutroSeconds: 10,
        updatedAt: ms(a.now),
      );
      await a.sync();
      expect(await row(a), before, reason: 'the original local row survives');
      expect((await row(a, remoteFeed))?.skipOutroSeconds, 10);
    });

    test('empty userinfo cannot overwrite the normalized row', () async {
      await a.podcastSettings.setSkipIntro(feed, 15);
      await a.sync();
      final before = await row(a);
      a.now = a.now.add(const Duration(minutes: 1));

      server.seedPodcastSettings(
        'u1',
        feedUrl: 'https://@a.example.com/feed',
        skipIntroSeconds: 60,
        updatedAt: ms(a.now),
      );
      const literalAt = 'https://a.example.com/feed?token=a@b';
      server.seedPodcastSettings(
        'u1',
        feedUrl: literalAt,
        skipIntroSeconds: 30,
        updatedAt: ms(a.now),
      );
      await a.sync();

      expect((await row(a, literalAt))?.skipIntroSeconds, 30);
      expect(await row(a), before);
    });

    test('items of other kinds are untouched', () async {
      await a.podcastSettings.setSpeed(feed, 1.5);
      await a.sync();
      expect(await a.db.select(a.db.podcastDownloadSettings).get(), isEmpty);
    });
  });

  group('server-authoritative stamps', () {
    test('a device a day ahead adopts the clamped stamp and yields', () async {
      var truth = syncEpoch;
      server = FakeSyncServer(clock: () => truth);
      final ahead = SyncDevice(
        server,
        start: truth.add(const Duration(days: 1)),
      );
      final other = SyncDevice(server, start: truth);
      await ahead.podcastSettings.setSpeed(feed, 2.0);
      await ahead.sync();
      final stored = server.podcastSettings('u1', feedKey)!;
      expect(stored['updated_at'], lessThanOrEqualTo(ms(truth)));
      expect(
        ms((await row(ahead))!.updatedAt),
        stored['updated_at'],
        reason: 'adopted',
      );
      // Another device, five minutes later, can still beat it.
      truth = truth.add(const Duration(minutes: 5));
      other.now = truth;
      await other.sync();
      await other.podcastSettings.setSpeed(feed, 1.0);
      await other.sync();
      await ahead.sync();
      expect((await ahead.podcastSettings.watch(feed).first).speed, 1.0);
    });

    test('an item changed again while the run was in flight is not '
        'overwritten by the answer', () async {
      await a.podcastSettings.setSpeed(feed, 1.5);
      server.onRequest = (_) async {
        server.onRequest = null;
        a.now = a.now.add(const Duration(seconds: 1));
        await a.podcastSettings.setSpeed(feed, 2.5);
      };
      await a.sync();
      expect((await a.podcastSettings.watch(feed).first).speed, 2.5);
      expect(await a.outbox(), {(SyncKind.podcastSettings, feedKey)});
      await a.sync();
      expect(server.podcastSettings('u1', feedKey)?['speed'], 2.5);
      expect(await a.outbox(), isEmpty);
    });

    test('the allocator is lowered after a clamp when the row is the newest '
        'stamp', () async {
      final ahead = SyncDevice(
        server,
        start: syncEpoch.add(const Duration(days: 1)),
      );
      await ahead.podcastSettings.setSpeed(feed, 2.0);
      await ahead.sync();
      expect(await ahead.db.lastStamp(), lessThan(ms(syncEpoch) + 1000 * 3600));
    });
  });

  group('the session fence', () {
    test('a response for an old session writes nothing', () async {
      server.seedPodcastSettings(
        'u1',
        feedUrl: remoteFeed,
        skipIntroSeconds: 10,
        updatedAt: t0 + 5,
      );
      final answer = Completer<void>();
      server.onRequest = (_) => answer.future;
      final run = a.engine.run();
      final outcome = run.then<Object?>((_) => null, onError: (Object e) => e);
      await pumpEventQueue();
      a.generation++;
      a.userId = 'u2';
      answer.complete();
      expect(await outcome, isA<SyncException>());
      expect(await a.db.select(a.db.podcastPlaybackSettings).get(), isEmpty);
      expect(await a.setting(SyncKeys.cursor), isNull);
    });
  });

  group('paging and compatibility', () {
    test('items are paged with the other kinds', () async {
      server.pageSize = 1;
      for (var i = 0; i < 3; i++) {
        server.seedPodcastSettings(
          'u1',
          feedUrl: 'https://p$i.example.com/f',
          skipIntroSeconds: 5,
          updatedAt: t0 + i,
        );
      }
      server.seedSetting(
        'u1',
        key: 'skip_back_seconds',
        value: 10,
        updatedAt: t0 + 9,
      );
      await a.sync();
      expect(
        await a.db.select(a.db.podcastPlaybackSettings).get(),
        hasLength(3),
      );
      expect(await a.setting('skip_back_seconds'), '10');
    });

    test('a response without the podcast_settings key means none', () async {
      final old = _WithoutPodcastSettings(server);
      final device = SyncDevice(server, transport: old);
      await device.podcastSettings.setSkipIntro(feed, 10);
      server.seedPodcastSettings(
        'u1',
        feedUrl: remoteFeed,
        skipIntroSeconds: 5,
        updatedAt: t0 + 1,
      );
      await device.sync();
      expect(
        (await device.db.select(device.db.podcastPlaybackSettings).get()).map(
          (r) => r.feedUrl,
        ),
        [feedKey],
      );
    });
  });

  group('two devices (S6)', () {
    void tick([Duration by = const Duration(minutes: 1)]) {
      a.now = a.now.add(by);
      b.now = b.now.add(by);
    }

    test('settings made on A show up on B and nothing echoes back', () async {
      await a.podcastSettings.setSpeed(feed, 1.4);
      await a.podcastSettings.setSkipIntro(feed, 25);
      await a.podcastSettings.setSkipOutro(feed, 60);
      await a.sync();
      await b.sync();
      expect(
        await b.podcastSettings.watch(feed).first,
        const PodcastPlaybackSettings(
          speed: 1.4,
          skipIntroSeconds: 25,
          skipOutroSeconds: 60,
        ),
      );
      expect(await b.outbox(), isEmpty);
    });

    test('the later change wins whichever device syncs first', () async {
      await a.podcastSettings.setSpeed(feed, 1.4);
      await a.sync();
      await b.sync();
      tick();
      await a.podcastSettings.setSpeed(feed, 2.0);
      tick();
      await b.podcastSettings.setSpeed(feed, null);
      await b.podcastSettings.setSkipOutro(feed, 15);

      await b.sync();
      await a.sync();
      await b.sync();

      for (final d in [a, b]) {
        expect(
          await d.podcastSettings.watch(feed).first,
          const PodcastPlaybackSettings(skipOutroSeconds: 15),
          reason: 'whole item: B wrote last',
        );
      }
    });

    test('the whole item is replaced, not merged per field', () async {
      await a.podcastSettings.setSkipIntro(feed, 30);
      await a.sync();
      await b.sync();
      tick();
      await a.podcastSettings.setSpeed(feed, 1.2);
      tick();
      await b.podcastSettings.setSkipOutro(feed, 10);
      await b.sync();
      await a.sync();
      await b.sync();
      // B's item (intro 30, outro 10, no speed) is the later whole item.
      for (final d in [a, b]) {
        expect(
          await d.podcastSettings.watch(feed).first,
          const PodcastPlaybackSettings(
            skipIntroSeconds: 30,
            skipOutroSeconds: 10,
          ),
        );
      }
    });

    test('auto_transcribe made on A reaches B; the later whole item wins, '
        'and an older one changes nothing', () async {
      await a.podcastSettings.setAutoTranscribe(feed, AutoTranscribe.always);
      await a.sync();
      await b.sync();
      expect(
        (await b.podcastSettings.watch(feed).first).autoTranscribe,
        AutoTranscribe.always,
      );
      expect(await b.outbox(), isEmpty, reason: 'applying queues nothing');
      tick();
      await b.podcastSettings.setAutoTranscribe(feed, AutoTranscribe.never);
      await b.sync();
      await a.sync();
      for (final d in [a, b]) {
        expect(
          (await d.podcastSettings.watch(feed).first).autoTranscribe,
          AutoTranscribe.never,
        );
      }
      // A remote item older than the local one is ignored.
      server.seedPodcastSettings(
        'u1',
        feedUrl: feedKey,
        autoTranscribe: 'always',
        updatedAt: t0 - 1000,
      );
      await a.sync();
      expect((await row(a))!.autoTranscribe, 'never');
    });

    test('a podcast with its own settings does not change the global '
        'ones', () async {
      await a.podcastSettings.setSpeed(feed, 2.0);
      await a.sync();
      await b.sync();
      expect((await b.settings.watch().first).speed, 1.0);
    });
  });
}

/// A transport of a server from before `podcast_settings`: the answer has no
/// such key.
class _WithoutPodcastSettings implements SyncTransport {
  _WithoutPodcastSettings(this._server);

  final FakeSyncServer _server;

  @override
  Future<SyncResponse> sync(String accessToken, SyncRequest request) async {
    final response = await _server.sync(accessToken, request);
    final json = Map<String, Object?>.of(response.toJson());
    final changes = Map<String, Object?>.of(
      json['changes']! as Map<String, Object?>,
    )..remove('podcast_settings');
    return SyncResponse.fromJson({...json, 'changes': changes});
  }
}
