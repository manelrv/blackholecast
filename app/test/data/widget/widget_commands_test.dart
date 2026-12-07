import 'dart:async';

import 'package:blackholecast/data/widget/widget_commands.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';

const _channel = MethodChannel('blackholecast/widget_commands');

final _podcast = Podcast(feedUrl: Uri.parse('https://x.test/f'), title: 'Pod');
final _episode = Episode(
  guid: 'A',
  title: 'A',
  enclosure: Enclosure(url: Uri.parse('https://x.test/a.mp3')),
);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  group('MethodChannelWidgetCommandSource', () {
    late List<Object?> pending;
    late int takeCalls;
    final now = DateTime.fromMillisecondsSinceEpoch(1000000);

    setUp(() {
      pending = [];
      takeCalls = 0;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
        call,
      ) async {
        if (call.method == 'takePending') {
          takeCalls++;
          final out = List<Object?>.of(pending);
          pending.clear();
          return out;
        }
        return null;
      });
    });
    tearDown(() {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    });

    Future<void> nativeRun(Object? args) async {
      await binding.defaultBinaryMessenger.handlePlatformMessage(
        _channel.name,
        const StandardMethodCodec().encodeMethodCall(MethodCall('run', args)),
        (_) {},
      );
    }

    test('ids are stable', () {
      expect(WidgetCommand.togglePlayPause.id, 'toggle');
      expect(WidgetCommand.skipForward.id, 'skip_forward');
      expect(WidgetCommand.fromId('toggle'), WidgetCommand.togglePlayPause);
      expect(WidgetCommand.fromId('nope'), isNull);
      expect(WidgetCommand.fromId(null), isNull);
    });

    test('a run call delivers the command at once', () async {
      final got = <WidgetCommand>[];
      MethodChannelWidgetCommandSource(now: () => now)
          .listen((c) async => got.add(c));
      await nativeRun('toggle');
      await nativeRun('skip_forward');
      expect(got, WidgetCommand.values);
    });

    test('unknown or malformed ids are ignored', () async {
      final got = <WidgetCommand>[];
      MethodChannelWidgetCommandSource(now: () => now)
          .listen((c) async => got.add(c));
      await nativeRun('bogus');
      await nativeRun(null);
      await nativeRun(7);
      expect(got, isEmpty);
    });

    test('pending commands run once, but only the recent ones', () async {
      pending = [
        {'id': 'toggle', 'at': now.millisecondsSinceEpoch - 5000},
        {'id': 'skip_forward', 'at': now.millisecondsSinceEpoch - 31000},
        {'id': 'bogus', 'at': now.millisecondsSinceEpoch},
        'toggle',
        {'id': 'skip_forward', 'at': now.millisecondsSinceEpoch - 29000},
      ];
      final got = <WidgetCommand>[];
      MethodChannelWidgetCommandSource(now: () => now)
          .listen((c) async => got.add(c));
      await Future<void>.delayed(Duration.zero);
      expect(got, [WidgetCommand.togglePlayPause, WidgetCommand.skipForward]);
      expect(takeCalls, 1);
    });

    test('the run call is answered only after the command finished', () async {
      final done = Completer<void>();
      final order = <String>[];
      MethodChannelWidgetCommandSource(now: () => now).listen((c) async {
        await done.future;
        order.add('finished');
      });
      final answered = binding.defaultBinaryMessenger.handlePlatformMessage(
        _channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('run', 'toggle'),
        ),
        (_) => order.add('answered'),
      );
      await pumpEventQueue();
      expect(order, isEmpty);
      done.complete();
      await answered;
      await pumpEventQueue();
      expect(order, ['finished', 'answered']);
    });

    test('no native side: nothing happens', () async {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
      MethodChannelWidgetCommandSource().listen((_) async {});
      await Future<void>.delayed(Duration.zero);
    });
  });

  group('WidgetCommandRunner', () {
    late FakeEpisodePlayer player;
    late int skips;
    late int resumes;
    late WidgetCommandRunner runner;

    setUp(() {
      player = FakeEpisodePlayer();
      skips = 0;
      resumes = 0;
      runner = WidgetCommandRunner(
        player: player,
        skipForward: () async => skips++,
        resumeLast: () async {
          resumes++;
          return false;
        },
      );
    });

    test('toggle pauses what plays and resumes what is paused', () async {
      await player.play(_podcast, _episode);
      await runner.run(WidgetCommand.togglePlayPause);
      expect(player.pauseCalls, 1);
      expect(player.resumeCalls, 0);
      await runner.run(WidgetCommand.togglePlayPause);
      expect(player.resumeCalls, 1);
      expect(resumes, 0);
    });

    test('toggle with nothing loaded resumes the last episode', () async {
      await runner.run(WidgetCommand.togglePlayPause);
      expect(resumes, 1);
      expect(player.pauseCalls, 0);
      expect(player.resumeCalls, 0);
    });

    test(
      'skip forward uses the skip action; nothing loaded: nothing',
      () async {
        await runner.run(WidgetCommand.skipForward);
        expect(skips, 0);
        await player.play(_podcast, _episode);
        await runner.run(WidgetCommand.skipForward);
        expect(skips, 1);
      },
    );

    test('ordinary progress does not acknowledge a pending skip', () async {
      await player.play(_podcast, _episode);
      final delayed = WidgetCommandRunner(
        player: player,
        skipForward: () async {},
        resumeLast: () async => false,
      );
      var answered = false;
      final reply = delayed.run(WidgetCommand.skipForward).then((_) {
        answered = true;
      });
      player.emit(player.state.copyWith(position: const Duration(seconds: 1)));
      await pumpEventQueue();
      final answeredOnProgress = answered;
      await player.seek(const Duration(seconds: 31));
      await pumpEventQueue();
      expect(answered, isTrue, reason: 'the seek answers, not the timeout');
      await reply;
      expect(answeredOnProgress, isFalse);
    });

    test('toggle with nothing to resume answers at once', () async {
      final done = await Future.any([
        runner.run(WidgetCommand.togglePlayPause).then((_) => true),
        Future<bool>.delayed(const Duration(milliseconds: 500), () => false),
      ]);
      expect(done, isTrue);
      expect(resumes, 1);
    });

    test('a failure never throws into the system', () async {
      final failing = WidgetCommandRunner(
        player: player,
        skipForward: () async => throw StateError('x'),
        resumeLast: () async => throw StateError('y'),
      );
      await failing.run(WidgetCommand.togglePlayPause);
      await player.play(_podcast, _episode);
      await failing.run(WidgetCommand.skipForward);
    });
  });
}
