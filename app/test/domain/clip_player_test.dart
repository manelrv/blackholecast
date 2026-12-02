import 'package:blackholecast/domain/clip_player.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';

/// Playing a soundbite (discovery T3): the episode from the clip's start,
/// paused when the clip's length has played.
void main() {
  final podcast = Podcast(
    feedUrl: Uri.parse('https://a.test/feed'),
    title: 'P',
  );
  Episode episode(String guid) => Episode(
    guid: guid,
    title: guid,
    enclosure: Enclosure(url: Uri.parse('https://cdn.test/$guid.mp3')),
  );
  final e1 = episode('e1');
  const clip = Soundbite(
    start: Duration(seconds: 100),
    duration: Duration(seconds: 30),
    title: 'Bit',
  );

  late FakeEpisodePlayer player;
  late ClipController controller;

  setUp(() {
    player = FakeEpisodePlayer();
    controller = ClipController(
      player,
      states: () => FakeEpisodeStateRepository(),
    );
  });
  tearDown(() => controller.dispose());

  void tick(int seconds) =>
      player.emit(player.state.copyWith(position: Duration(seconds: seconds)));

  test('starts the episode at the start of the clip and pauses when its '
      'length has played', () async {
    await controller.play(podcast, e1, clip);
    expect(player.playCalls.single.$2, e1);
    expect(player.seekCalls, [const Duration(seconds: 100)]);
    expect(controller.active, isNotNull);
    expect(controller.active!.isFor(podcast, e1, clip), isTrue);

    tick(115);
    expect(player.pauseCalls, 0);
    tick(130);
    await pumpEventQueue();
    expect(player.pauseCalls, 1);
    expect(player.state.playing, isFalse);
    expect(controller.active, isNull);
    // Back at the resume point (nothing saved: zero).
    expect(player.seekCalls.last, Duration.zero);

    // Playing on afterwards is the listener's: the clip no longer pauses.
    await player.resume();
    tick(160);
    expect(player.pauseCalls, 1);
  });

  test('on the loaded episode it seeks to the start and resumes', () async {
    await player.play(podcast, e1);
    await player.pause();
    tick(5);
    await controller.play(podcast, e1, clip);
    // Only the test's own load: the clip did not load it again.
    expect(player.playCalls, hasLength(1));
    expect(player.seekCalls.first, const Duration(seconds: 100));
    expect(player.state.playing, isTrue);
    tick(131);
    await pumpEventQueue();
    expect(player.pauseCalls, 2);
  });

  test('another episode ends the clip without pausing it', () async {
    await controller.play(podcast, e1, clip);
    await player.play(podcast, episode('e2'));
    tick(1000);
    await pumpEventQueue();
    expect(controller.active, isNull);
    expect(player.pauseCalls, 0);
  });

  test('a reload of the same episode ends the clip', () async {
    await controller.play(podcast, e1, clip);
    await player.play(podcast, e1);
    await pumpEventQueue();
    expect(controller.active, isNull);
  });

  test('seeking far past or before the clip ends it without pausing', () async {
    await controller.play(podcast, e1, clip);
    tick(110);
    tick(900);
    await pumpEventQueue();
    expect(controller.active, isNull);
    expect(player.pauseCalls, 0);

    await controller.play(podcast, e1, clip);
    tick(110);
    tick(20);
    await pumpEventQueue();
    expect(controller.active, isNull);
    expect(player.pauseCalls, 0);
  });

  test('the end of the episode ends the clip', () async {
    await controller.play(podcast, e1, clip);
    tick(110);
    player.emit(player.state.copyWith(completed: true));
    await pumpEventQueue();
    expect(controller.active, isNull);
  });

  test('a second clip replaces the first', () async {
    await controller.play(podcast, e1, clip);
    const second = Soundbite(
      start: Duration(seconds: 500),
      duration: Duration(seconds: 10),
    );
    await controller.play(podcast, e1, second);
    expect(controller.active!.start, const Duration(seconds: 500));
    tick(511);
    await pumpEventQueue();
    expect(player.pauseCalls, 1);
  });

  test('changes announces the clip starting and ending', () async {
    final seen = <bool>[];
    final sub = controller.changes.listen((c) => seen.add(c != null));
    await controller.play(podcast, e1, clip);
    tick(110);
    tick(131);
    await pumpEventQueue();
    await sub.cancel();
    expect(seen, [true, false]);
  });

  test('a failing start leaves no clip and rethrows', () async {
    final failing = ClipController(
      _FailingPlayer(),
      states: () => FakeEpisodeStateRepository(),
    );
    addTearDown(failing.dispose);
    await expectLater(failing.play(podcast, e1, clip), throwsStateError);
    expect(failing.active, isNull);
  });
}

class _FailingPlayer extends FakeEpisodePlayer {
  @override
  Future<void> play(
    Podcast podcast,
    Episode episode, {
    bool exactStart = false,
  }) async => throw StateError('no audio');
}
