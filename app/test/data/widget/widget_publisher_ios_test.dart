import 'dart:async';
import 'dart:ui' show Locale;

import 'package:blackholecast/data/widget/widget_publisher.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/queue_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';

class _Sink implements WidgetSink {
  final saved = <Map<String, Object?>>[];
  var refreshes = 0;
  final current = <String, Object?>{};

  @override
  Future<bool> hasWidgets() async => true;

  @override
  Future<void> save(Map<String, Object?> values) async {
    saved.add(values);
    current.addAll(values);
  }

  @override
  Future<void> refresh() async => refreshes++;
}

class _Artwork implements WidgetArtwork {
  @override
  Future<String?> fetch(Uri url, {bool Function()? isCurrent}) async =>
      '/group/widget_artwork.png';
}

final _feed = Uri.parse('https://secret.test/feed?token=abc');
final _podcast = Podcast(feedUrl: _feed, title: 'Pod');
Episode _episode(String id) => Episode(
  guid: id,
  title: 'Title $id',
  enclosure: Enclosure(url: Uri.parse('https://cdn.test/$id.mp3?key=zzz')),
  imageUrl: Uri.parse('https://img.test/$id.jpg'),
);

const _labelKeys = [
  WidgetKeys.labelNothingPlaying,
  WidgetKeys.labelOpenApp,
  WidgetKeys.labelUpNext,
  WidgetKeys.labelPlaying,
  WidgetKeys.labelPaused,
  WidgetKeys.labelPlay,
  WidgetKeys.labelPause,
  WidgetKeys.labelSkipForward,
  WidgetKeys.labelElapsed,
  WidgetKeys.labelRemaining,
];

void main() {
  late FakeEpisodePlayer player;
  late StreamController<List<QueueEntry>> queue;
  late StreamController<int> skip;
  late StreamController<AppLocalizations> labels;
  late _Sink sink;
  late WidgetPublisher publisher;
  var clock = DateTime(2026, 1, 1);

  Future<void> settle() => pumpEventQueue();

  setUp(() async {
    clock = DateTime(2026, 1, 1);
    player = FakeEpisodePlayer();
    queue = StreamController<List<QueueEntry>>.broadcast();
    skip = StreamController<int>.broadcast();
    labels = StreamController<AppLocalizations>.broadcast();
    sink = _Sink();
    publisher = WidgetPublisher(
      player: player,
      queue: queue.stream,
      skipForward: skip.stream,
      labels: labels.stream,
      sink: sink,
      artwork: _Artwork(),
      now: () => clock,
    );
    await settle();
  });
  tearDown(() async {
    await publisher.dispose();
    await queue.close();
    await skip.close();
    await labels.close();
  });

  test('without labels yet, no label key is published', () {
    for (final key in _labelKeys) {
      expect(sink.current.containsKey(key), isFalse, reason: key);
    }
  });

  test('labels per locale come from the ARB strings', () async {
    skip.add(45);
    labels.add(lookupAppLocalizations(const Locale('es')));
    await settle();
    expect(
      sink.current[WidgetKeys.labelNothingPlaying],
      'Nada en reproducción',
    );
    expect(sink.current[WidgetKeys.labelOpenApp], 'Abrir BlackholeCast');
    expect(sink.current[WidgetKeys.labelUpNext], 'A continuación');
    expect(sink.current[WidgetKeys.labelPlay], 'Reproducir');
    expect(sink.current[WidgetKeys.labelPause], 'Pausar');
    expect(sink.current[WidgetKeys.labelSkipForward], 'Avanzar 45 segundos');
    labels.add(lookupAppLocalizations(const Locale('ca')));
    await settle();
    expect(sink.current[WidgetKeys.labelNothingPlaying], 'Res en reproducció');
    expect(sink.current[WidgetKeys.labelUpNext], 'A continuació');
    expect(sink.current[WidgetKeys.labelPause], 'Pausa');
    labels.add(lookupAppLocalizations(const Locale('en')));
    await settle();
    expect(sink.current[WidgetKeys.labelNothingPlaying], 'Nothing playing');
    expect(sink.current[WidgetKeys.labelOpenApp], 'Open BlackholeCast');
    expect(sink.current[WidgetKeys.labelUpNext], 'Up next');
    expect(sink.current[WidgetKeys.labelPlaying], 'Playing');
    expect(sink.current[WidgetKeys.labelPaused], 'Paused');
    expect(sink.current[WidgetKeys.labelElapsed], 'elapsed');
    expect(sink.current[WidgetKeys.labelRemaining], '{time} left');
    expect(sink.current[WidgetKeys.labelSkipForward], 'Forward 45 seconds');
    for (final key in _labelKeys) {
      expect(sink.current[key], isA<String>(), reason: key);
    }
  });

  test('a language change is published at once; the same one is not', () async {
    labels.add(lookupAppLocalizations(const Locale('en')));
    await settle();
    final n = sink.refreshes;
    labels.add(lookupAppLocalizations(const Locale('en')));
    await settle();
    expect(sink.refreshes, n);
    labels.add(lookupAppLocalizations(const Locale('es')));
    await settle();
    expect(sink.refreshes, n + 1);
  });

  test('the skip label follows the skip setting', () async {
    labels.add(lookupAppLocalizations(const Locale('en')));
    await settle();
    skip.add(10);
    await settle();
    expect(sink.current[WidgetKeys.labelSkipForward], 'Forward 10 seconds');
    expect(sink.current[WidgetKeys.skipForwardSeconds], 10);
  });

  test('playing, paused, empty and up next carry the labels', () async {
    labels.add(lookupAppLocalizations(const Locale('en')));
    queue.add([QueueEntry(podcast: _podcast, episode: _episode('N'))]);
    await settle();
    expect(sink.current[WidgetKeys.hasEpisode], false);
    expect(sink.current[WidgetKeys.labelNothingPlaying], 'Nothing playing');
    await player.play(_podcast, _episode('A'));
    await settle();
    expect(sink.current[WidgetKeys.playing], true);
    expect(sink.current[WidgetKeys.nextTitle], 'Title N');
    expect(sink.current[WidgetKeys.labelPause], 'Pause');
    player.emit(player.state.copyWith(playing: false));
    await settle();
    expect(sink.current[WidgetKeys.playing], false);
    expect(sink.current[WidgetKeys.labelPlay], 'Play');
    expect(sink.current[WidgetKeys.labelPlaying], 'Playing');
  });

  test('progress is still throttled to 15 s with labels on', () async {
    labels.add(lookupAppLocalizations(const Locale('en')));
    await player.play(_podcast, _episode('A'));
    await settle();
    final n = sink.refreshes;
    clock = clock.add(const Duration(seconds: 14));
    player.emit(player.state.copyWith(position: const Duration(seconds: 14)));
    await settle();
    expect(sink.refreshes, n);
    clock = clock.add(const Duration(seconds: 1));
    player.emit(player.state.copyWith(position: const Duration(seconds: 15)));
    await settle();
    expect(sink.refreshes, n + 1);
  });

  test(
    'privacy: only what is shown, no URL and no token, in any locale',
    () async {
      for (final code in ['en', 'es', 'ca']) {
        labels.add(lookupAppLocalizations(Locale(code)));
      }
      await player.play(_podcast, _episode('A'));
      queue.add([QueueEntry(podcast: _podcast, episode: _episode('N'))]);
      await settle();
      final allowed = {
        WidgetKeys.hasEpisode,
        WidgetKeys.title,
        WidgetKeys.podcast,
        WidgetKeys.playing,
        WidgetKeys.positionMs,
        WidgetKeys.durationMs,
        WidgetKeys.nextTitle,
        WidgetKeys.skipForwardSeconds,
        WidgetKeys.artworkPath,
        WidgetKeys.publishedAtMs,
        WidgetKeys.live, // only ever null for a podcast
        ..._labelKeys,
      };
      for (final saved in sink.saved) {
        expect(saved[WidgetKeys.live], isNull);
        expect(
          allowed.containsAll(saved.keys),
          isTrue,
          reason: '${saved.keys}',
        );
      }
      final everything = sink.saved.expand((m) => m.values).join('|');
      for (final secret in [
        'secret.test',
        'token',
        'cdn.test',
        'zzz',
        'img.test',
      ]) {
        expect(everything, isNot(contains(secret)), reason: secret);
      }
    },
  );

  test(
    'settled waits for the save and the reload that follow a change',
    () async {
      await player.play(_podcast, _episode('A'));
      player.emit(player.state.copyWith(playing: false));
      await publisher.settled();
      expect(sink.current[WidgetKeys.playing], false);
      expect(sink.refreshes, greaterThan(1));
    },
  );

  test('pause publishes at once, frozen, and asks for a reload', () async {
    await player.play(_podcast, _episode('A'));
    await settle();
    // Two progress publishes, 15 s apart, then a pause 3 s after the last.
    clock = clock.add(const Duration(seconds: 15));
    player.emit(player.state.copyWith(position: const Duration(seconds: 15)));
    await settle();
    clock = clock.add(const Duration(seconds: 3));
    final before = sink.refreshes;
    final saves = sink.saved.length;
    player.emit(
      player.state.copyWith(
        playing: false,
        position: const Duration(seconds: 18),
      ),
    );
    await settle();
    expect(sink.saved.length, saves + 1, reason: 'not throttled');
    expect(sink.refreshes, before + 1, reason: 'a reload follows the save');
    expect(sink.current[WidgetKeys.playing], false);
    expect(sink.current[WidgetKeys.positionMs], 18000);
    expect(
      sink.current[WidgetKeys.publishedAtMs],
      clock.millisecondsSinceEpoch,
    );
  });

  test('a seek while paused publishes the new position and reloads', () async {
    await player.play(_podcast, _episode('A'));
    player.emit(player.state.copyWith(playing: false));
    await settle();
    final before = sink.refreshes;
    player.emit(
      player.state.copyWith(
        position: const Duration(seconds: 90),
        seekCount: 1,
      ),
    );
    await settle();
    expect(sink.refreshes, before + 1);
    expect(sink.current[WidgetKeys.positionMs], 90000);
    expect(sink.current[WidgetKeys.playing], false);
  });

  group(
    'with a progress reload interval (iOS: the widget animates itself)',
    () {
      late FakeEpisodePlayer p2;
      late _Sink sink2;
      late WidgetPublisher pub2;
      var clock2 = DateTime(2026, 1, 1);

      setUp(() async {
        clock2 = DateTime(2026, 1, 1);
        p2 = FakeEpisodePlayer();
        sink2 = _Sink();
        pub2 = WidgetPublisher(
          player: p2,
          queue: const Stream<List<QueueEntry>>.empty(),
          skipForward: const Stream<int>.empty(),
          sink: sink2,
          artwork: _Artwork(),
          now: () => clock2,
          progressReloadInterval: const Duration(minutes: 2),
        );
        await p2.play(_podcast, _episode('A'));
        await settle();
      });
      tearDown(() => pub2.dispose());

      Future<void> tick(int seconds) async {
        clock2 = clock2.add(const Duration(seconds: 15));
        p2.emit(p2.state.copyWith(position: Duration(seconds: seconds)));
        await settle();
      }

      test(
        'progress is still saved every 15 s but reloads only every 2 min',
        () async {
          final saves = sink2.saved.length;
          final reloads = sink2.refreshes;
          for (var i = 1; i <= 7; i++) {
            await tick(15 * i);
          }
          expect(sink2.saved.length, saves + 7, reason: 'data stays current');
          expect(sink2.refreshes, reloads, reason: '105 s: no reload yet');
          await tick(120);
          expect(sink2.saved.length, saves + 8);
          expect(
            sink2.refreshes,
            reloads + 1,
            reason: '120 s since the last reload',
          );
          expect(sink2.current[WidgetKeys.positionMs], 120000);
        },
      );

      test(
        'a different load with identical display fields reloads immediately',
        () async {
          Episode bonus(String guid) => Episode(
            guid: guid,
            title: 'Bonus',
            duration: const Duration(minutes: 30),
            enclosure: Enclosure(url: Uri.parse('https://cdn.test/$guid.mp3')),
          );
          await p2.play(_podcast, bonus('bonus-a'));
          await settle();
          await tick(15);
          expect(sink2.current[WidgetKeys.positionMs], 15000);
          final reloads = sink2.refreshes;
          await p2.play(_podcast, bonus('bonus-b'));
          await settle();
          expect(sink2.current[WidgetKeys.positionMs], 0);
          expect(sink2.refreshes, reloads + 1);
          final everything = sink2.saved.expand((m) => m.values).join('|');
          expect(
            everything,
            isNot(contains('bonus-')),
            reason: 'S3: no identity',
          );
        },
      );

      test('play, pause and seek always reload at once', () async {
        var n = sink2.refreshes;
        p2.emit(
          p2.state.copyWith(
            playing: false,
            position: const Duration(seconds: 7),
          ),
        );
        await settle();
        expect(sink2.refreshes, n + 1);
        n = sink2.refreshes;
        p2.emit(p2.state.copyWith(playing: true));
        await settle();
        expect(sink2.refreshes, n + 1);
        n = sink2.refreshes;
        p2.emit(
          p2.state.copyWith(
            position: const Duration(seconds: 90),
            seekCount: 1,
          ),
        );
        await settle();
        expect(sink2.refreshes, n + 1);
      });
    },
  );

  group('HomeWidgetSink on iOS', () {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('home_widget');
    late List<MethodCall> calls;

    setUp(() {
      calls = [];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        if (call.method == 'getInstalledWidgets') {
          return [
            {'kind': 'BlackholeCastPlayer', 'family': 'systemSmall'},
            {'kind': 'Other'},
          ];
        }
        return true;
      });
    });
    tearDown(() {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    });

    test('sets the app group, saves into it, reloads our kind', () async {
      const sink = HomeWidgetSink(platform: TargetPlatform.iOS);
      await sink.save({'title': 'T', 'gone': null});
      await sink.save({'title': 'U'});
      await sink.refresh();
      expect(calls.first.method, 'setAppGroupId');
      expect(calls.first.arguments, {'groupId': iosAppGroupId});
      expect(iosAppGroupId, 'group.com.blackholecast.app');
      final saves = calls.where((c) => c.method == 'saveWidgetData');
      expect(saves.map((c) => (c.arguments as Map)['id']), [
        'title',
        'gone',
        'title',
      ]);
      final reload = calls.singleWhere((c) => c.method == 'updateWidget');
      expect((reload.arguments as Map)['ios'], iosWidgetKind);
      expect(iosWidgetKind, 'BlackholeCastPlayer');
    });

    test('hasWidgets: true only when one of our kinds is installed', () async {
      const sink = HomeWidgetSink(platform: TargetPlatform.iOS);
      expect(await sink.hasWidgets(), isTrue);
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'getInstalledWidgets') {
          return [
            {'kind': 'Other'},
          ];
        }
        return true;
      });
      expect(await sink.hasWidgets(), isFalse);
    });

    test('Android keeps reloading its two providers', () async {
      const sink = HomeWidgetSink(platform: TargetPlatform.android);
      await sink.refresh();
      expect(calls.where((c) => c.method == 'setAppGroupId'), isEmpty);
      final names = calls
          .where((c) => c.method == 'updateWidget')
          .map((c) => (c.arguments as Map)['qualifiedAndroidName'])
          .toList();
      expect(names, widgetProviders);
    });
  });
}
