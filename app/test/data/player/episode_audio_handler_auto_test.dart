import 'dart:io';

import 'package:audio_service/audio_service.dart' as audio;
import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/domain/browse_tree.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/queue_advancer.dart';
import 'package:blackholecast/domain/queue_repository.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_playback_settings_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_queue_repository.dart';
import 'episode_audio_handler_browse_test.dart'
    show FakeBrowseSource, show, strings, idOf;

/// The Android speed control and the queue exposed to the media session
/// (S6 of `odd/tasks/carplay.md`: Android Auto follows CarPlay).
void main() {
  late FakeEpisodePlayer player;
  late FakeBrowseSource source;
  late QueueAdvancer advancer;
  late EpisodeAudioHandler handler;

  Future<void> build({
    bool speedControl = false,
    bool bookmarkControl = false,
    bool queueInSession = false,
    List<(Podcast, Episode)> queued = const [],
    bool load = true,
    bool carVisit = true,
  }) async {
    player = FakeEpisodePlayer();
    source = FakeBrowseSource(
      BrowseData(
        subscriptions: [show],
        queue: [
          for (final (p, e) in queued) QueueEntry(podcast: p, episode: e),
        ],
      ),
    );
    advancer = QueueAdvancer(
      player: player,
      queue: FakeQueueRepository(queued),
      settings: FakePlaybackSettingsRepository(),
      sleepTimer: SleepTimer(player, flush: () async {}),
      podcasts: FakePodcastRepository.new,
      states: FakeEpisodeStateRepository.new,
    );
    handler = EpisodeAudioHandler(
      player,
      flush: () async {},
      queue: advancer,
      speedControl: speedControl,
      bookmarkControl: bookmarkControl,
      queueInSession: queueInSession,
      browse: source,
      browseStrings: () => strings,
      browseDebounce: Duration.zero,
    );
    if (load) {
      await player.play(show, show.episodes[0]);
    }
    if (carVisit) {
      handler.subscribeToChildren(audio.AudioService.browsableRootId);
    }
    await pumpEventQueue();
  }

  tearDown(() async {
    await handler.dispose();
    await advancer.dispose();
  });

  List<audio.MediaControl> controls() => handler.playbackState.value.controls;

  bool isSpeed(audio.MediaControl c) =>
      c.action == audio.MediaAction.custom &&
      c.customAction?.name == speedActionName;

  group('speed control (Android)', () {
    test('is the last control, additive, compact view unchanged', () async {
      await build(speedControl: true, bookmarkControl: true);
      expect(controls().take(3), [
        skipBackControl,
        audio.MediaControl.pause,
        skipForwardControl,
      ]);
      expect(controls().map((c) => c.customAction?.name), [
        null,
        null,
        null,
        bookmarkActionName,
        speedActionName,
      ]);
      expect(controls().last.androidIcon, 'drawable/ic_speed_1x');
      expect(handler.playbackState.value.androidCompactActionIndices, [
        0,
        1,
        2,
      ]);
    });

    test('its label shows the current speed and follows it', () async {
      await build(speedControl: true);
      expect(controls().last.label, 'Speed 1x');
      await player.setSpeed(1.5);
      await pumpEventQueue();
      expect(controls().last.label, 'Speed 1.5x');
    });

    test('its icon shows the current speed and follows it', () async {
      final icons = {
        0.8: 'ic_speed_0_8x',
        1.0: 'ic_speed_1x',
        1.2: 'ic_speed_1_2x',
        1.5: 'ic_speed_1_5x',
        2.0: 'ic_speed_2x',
      };
      expect(icons.keys.toList(), speedPresets);
      for (final entry in icons.entries) {
        expect(
          speedMediaControl(entry.key).androidIcon,
          'drawable/${entry.value}',
        );
        final file = File(
          'android/app/src/main/res/drawable/${entry.value}.xml',
        );
        expect(file.existsSync(), isTrue, reason: file.path);
      }
      expect(
        speedMediaControl(1.3).androidIcon,
        'drawable/ic_speed_notification',
      );
      await build(speedControl: true);
      expect(controls().last.androidIcon, 'drawable/ic_speed_1x');
      await player.setSpeed(1.5);
      await pumpEventQueue();
      expect(controls().last.androidIcon, 'drawable/ic_speed_1_5x');
      await player.setSpeed(1.3);
      await pumpEventQueue();
      expect(controls().last.androidIcon, 'drawable/ic_speed_notification');
    });

    test('the action cycles the presets and wraps around', () async {
      await build(speedControl: true);
      final seen = <double>[];
      for (var n = 0; n < speedPresets.length; n++) {
        await handler.customAction(speedActionName);
        seen.add(player.speedCalls.last);
      }
      expect(seen, [1.2, 1.5, 2.0, 0.8, 1.0]);
    });

    test('a speed between presets goes to the next one up', () async {
      await build(speedControl: true);
      await player.setSpeed(1.3);
      await handler.customAction(speedActionName);
      expect(player.speedCalls.last, 1.5);
    });

    test('without the flag the controls stay as before', () async {
      await build(bookmarkControl: true);
      expect(controls().any(isSpeed), isFalse);
      expect(controls().map((c) => c.customAction?.name), [
        null,
        null,
        null,
        bookmarkActionName,
      ]);
    });

    test('a speed asked by the system goes to the player as is', () async {
      await build();
      await handler.setSpeed(1.75);
      expect(player.speedCalls, [1.75]);
    });

    test('other custom actions are unchanged', () async {
      await build(speedControl: true);
      await handler.customAction('other');
      expect(player.speedCalls, isEmpty);
    });
  });

  group('queue in the media session (Android Auto)', () {
    final queued = [(show, show.episodes[1]), (show, show.episodes[2])];

    test('shows Up Next: the loaded episode, then the queue', () async {
      await build(queueInSession: true, queued: queued);
      expect(
        [for (final i in handler.queue.value) i.id],
        [idOf(show, '1'), idOf(show, '2'), idOf(show, '3')],
      );
      expect(handler.queue.value[2].title, 'Special report');
    });

    test('follows a change of the queue', () async {
      await build(queueInSession: true, queued: queued);
      source.change(
        BrowseData(
          subscriptions: [show],
          queue: [QueueEntry(podcast: show, episode: show.episodes[2])],
        ),
      );
      await pumpEventQueue();
      expect(
        [for (final i in handler.queue.value) i.id],
        [idOf(show, '1'), idOf(show, '3')],
      );
    });

    test('a phone that never meets a car does not load or watch the '
        'library', () async {
      await build(queueInSession: true, queued: queued, carVisit: false);
      expect(source.watched, isFalse);
      expect(source.loads, 0);
      expect(handler.queue.value, isEmpty);
      await player.play(show, show.episodes[2]);
      await pumpEventQueue();
      expect(source.loads, 0);
    });

    test('the first visit of the car publishes the queue', () async {
      await build(queueInSession: true, queued: queued, carVisit: false);
      handler.subscribeToChildren(audio.AudioService.browsableRootId);
      await pumpEventQueue();
      expect(source.watched, isTrue);
      expect(
        [for (final i in handler.queue.value) i.id],
        [idOf(show, '1'), idOf(show, '2'), idOf(show, '3')],
      );
    });

    test('skipToQueueItem plays the chosen episode, like the tree', () async {
      await build(queueInSession: true, queued: queued);
      await handler.skipToQueueItem(2);
      expect(player.playCalls.last.$2.guid, '3');
    });

    test('an index out of range plays nothing', () async {
      await build(queueInSession: true, queued: queued);
      final calls = player.playCalls.length;
      await handler.skipToQueueItem(7);
      await handler.skipToQueueItem(-1);
      expect(player.playCalls, hasLength(calls));
    });

    test('the session accepts skip-to-queue-item only then', () async {
      await build(queueInSession: true, queued: queued);
      expect(
        handler.playbackState.value.systemActions,
        contains(audio.MediaAction.skipToQueueItem),
      );
      expect(handler.playbackState.value.androidCompactActionIndices, [
        0,
        1,
        2,
      ]);
      await handler.dispose();
      await advancer.dispose();
      await build(queued: queued);
      expect(handler.queue.value, isEmpty);
      expect(handler.playbackState.value.systemActions, {
        audio.MediaAction.seek,
        audio.MediaAction.seekBackward,
        audio.MediaAction.seekForward,
        audio.MediaAction.setSpeed,
      });
    });
  });
}
