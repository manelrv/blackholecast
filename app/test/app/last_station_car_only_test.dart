import 'dart:async';
import 'dart:io';

import 'package:blackholecast/app/bootstrap.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/data/widget/widget_commands.dart';
import 'package:blackholecast/data/widget/widget_publisher.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/state/radio.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import '../data/database/drift_queue_repository_test.dart' show subscribeAll;
import '../data/player/episode_audio_handler_browse_test.dart' show show;
import '../support/fake_background_refresh_scheduler.dart';
import '../support/fake_downloader.dart';
import '../support/fake_episode_player.dart';

const station = RadioStation(
  id: 'a',
  name: 'A',
  streamUrl: 'https://radio.test/a',
);

class ColdWidgetCommand implements WidgetCommandSource {
  late final Future<void> completed;
  @override
  void listen(Future<void> Function(WidgetCommand) onCommand) {
    completed = onCommand(WidgetCommand.togglePlayPause);
  }
}

class NoWidgets implements WidgetSink {
  @override
  Future<bool> hasWidgets() async => false;
  @override
  Future<bool> save(Map<String, Object?> values) async => true;
  @override
  Future<void> refresh() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late FakeEpisodePlayer player;
  late Directory dir;
  late Completer<void> allowSession;
  late Future<EpisodeAudioHandler> startedHandler;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    player = FakeEpisodePlayer();
    dir = await Directory.systemTemp.createTemp('i58-station');
    allowSession = Completer<void>();
    addTearDown(() async {
      await player.dispose();
      await db.close();
      await dir.delete(recursive: true);
      debugDefaultTargetPlatformOverride = null;
    });
    await db.customStatement('CREATE TABLE i58_writes (value TEXT NOT NULL)');
    for (final (label, event) in [('insert', 'INSERT'), ('update', 'UPDATE')]) {
      await db.customStatement('''
        CREATE TRIGGER i58_$label AFTER $event ON settings
        WHEN NEW.key = 'last_station' BEGIN
          INSERT INTO i58_writes VALUES (NEW.value);
        END
      ''');
    }
  });

  Future<ProviderContainer> boot({
    Duration? timeout,
    ColdWidgetCommand? widget,
  }) async {
    final c = ProviderContainer(
      overrides: await bootstrapAudio(
        database: db,
        createPlayer: (_, _, _) => player,
        downloader: FakeDownloader(dir.path),
        refreshScheduler: FakeBackgroundRefreshScheduler(),
        initTimeout: timeout,
        initService: (builder) =>
            startedHandler = allowSession.future.then((_) {
              final h = builder();
              addTearDown(h.dispose);
              return h;
            }),
        setUpSession: (_) async {
          if (widget != null) await widget.completed;
        },
        widgetSink: widget == null ? null : NoWidgets(),
        widgetCommands: widget,
        createClient: () => MockClient(
          (req) async => throw StateError('unexpected HTTP: ${req.url}'),
        ),
      ),
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<List<String>> writes() async {
    await pumpEventQueue();
    return (await db.customSelect('SELECT value FROM i58_writes').get())
        .map((r) => r.read<String>('value'))
        .toList();
  }

  for (final lateSession in [false, true]) {
    test('only one writer (late audio service: $lateSession)', () async {
      if (!lateSession) allowSession.complete();
      final c = await boot(
        timeout: lateSession ? const Duration(milliseconds: 15) : null,
      );
      c.read(lastStationTrackerProvider);
      await c.read(lastStationProvider.future);
      if (lateSession) allowSession.complete();
      await startedHandler;
      await player.playStation(station);
      expect(await writes(), hasLength(1));
      expect(c.read(resumeStationProvider), station);
      await player.play(show, show.episodes[0]);
      expect((await writes()).last, 'null');
      expect(await writes(), hasLength(2));
      expect(c.read(resumeStationProvider), isNull);
    });
  }

  test(
    'a cold iOS widget Play before the shell does not write last_station',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(pathProvider, (_) async => dir.path);
      addTearDown(() => messenger.setMockMethodCallHandler(pathProvider, null));
      await subscribeAll(db, [show]);
      await DriftEpisodeStateRepository(db)
          .savePosition(show.feedUrl, '2', const Duration(minutes: 2));
      allowSession.complete();
      await boot(widget: ColdWidgetCommand());
      expect(player.playCalls.single.$2.guid, '2');
      expect(await writes(), isEmpty);
    },
  );
}
