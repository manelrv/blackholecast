import 'dart:async';

import 'package:blackholecast/data/widget/widget_publisher.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/queue_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';

class FakeSink implements WidgetSink {
  final saved = <Map<String, Object?>>[];
  var refreshes = 0;
  var failing = false;
  var installed = true;
  var checks = 0;

  /// What the widget would read now.
  final current = <String, Object?>{};

  @override
  Future<bool> hasWidgets() async {
    checks++;
    return installed;
  }

  @override
  Future<void> save(Map<String, Object?> values) async {
    if (failing) throw StateError('no widget');
    saved.add(values);
    current.addAll(values);
  }

  @override
  Future<void> refresh() async {
    if (failing) throw StateError('no widget');
    refreshes++;
  }
}

class FakeArtwork implements WidgetArtwork {
  final fetched = <Uri>[];
  String? path = '/data/widget_artwork.png';

  @override
  Future<String?> fetch(Uri url, {bool Function()? isCurrent}) async {
    fetched.add(url);
    return path;
  }
}

final feed = Uri.parse('https://secret.test/feed?token=abc');
final podcast = Podcast(
  feedUrl: feed,
  title: 'Pod',
  imageUrl: Uri.parse('https://img.test/pod.jpg'),
);
Episode episode(String id, {Uri? image, Duration? duration}) => Episode(
  guid: id,
  title: 'Title $id',
  enclosure: Enclosure(url: Uri.parse('https://cdn.test/$id.mp3?key=zzz')),
  imageUrl: image,
  duration: duration,
);

void main() {
  late FakeEpisodePlayer player;
  late StreamController<List<QueueEntry>> queue;
  late StreamController<int> skip;
  late FakeSink sink;
  late FakeArtwork artwork;
  late WidgetPublisher publisher;
  var clock = DateTime(2026, 1, 1);

  Future<void> settle() => pumpEventQueue();

  setUp(() async {
    clock = DateTime(2026, 1, 1);
    player = FakeEpisodePlayer();
    queue = StreamController<List<QueueEntry>>.broadcast();
    skip = StreamController<int>.broadcast();
    sink = FakeSink();
    artwork = FakeArtwork();
    publisher = WidgetPublisher(
      player: player,
      queue: queue.stream,
      skipForward: skip.stream,
      sink: sink,
      artwork: artwork,
      now: () => clock,
    );
    await settle();
  });
  tearDown(() async {
    await publisher.dispose();
    await queue.close();
    await skip.close();
  });

  test('nothing loaded publishes the empty state', () {
    expect(sink.current[WidgetKeys.hasEpisode], false);
    expect(sink.current[WidgetKeys.title], isNull);
    expect(sink.current[WidgetKeys.artworkPath], isNull);
    expect(sink.refreshes, greaterThan(0));
  });

  test('a load publishes what the widget shows, at once', () async {
    skip.add(45);
    queue.add([QueueEntry(podcast: podcast, episode: episode('N'))]);
    await settle();
    final before = sink.refreshes;
    await player.play(
      podcast,
      episode('A', duration: const Duration(minutes: 10)),
    );
    await settle();
    expect(sink.refreshes, greaterThan(before));
    expect(sink.current, {
      WidgetKeys.hasEpisode: true,
      WidgetKeys.title: 'Title A',
      WidgetKeys.podcast: 'Pod',
      WidgetKeys.playing: true,
      WidgetKeys.positionMs: 0,
      WidgetKeys.durationMs: 600000,
      WidgetKeys.nextTitle: 'Title N',
      WidgetKeys.skipForwardSeconds: 45,
      WidgetKeys.artworkPath: '/data/widget_artwork.png',
      // The first save may meet a `live` a previous run left: it removes it.
      WidgetKeys.live: null,
      WidgetKeys.publishedAtMs: DateTime(2026, 1, 1).millisecondsSinceEpoch,
    });
  });

  test('artwork: the episode image first, else the podcast cover', () async {
    await player.play(
      podcast,
      episode('A', image: Uri.parse('https://img.test/ep.jpg')),
    );
    await settle();
    await player.play(podcast, episode('B'));
    await settle();
    expect(artwork.fetched, [
      Uri.parse('https://img.test/ep.jpg'),
      Uri.parse('https://img.test/pod.jpg'),
    ]);
  });

  test(
    'artwork is fetched once per image; a failure shows no artwork',
    () async {
      artwork.path = null;
      await player.play(podcast, episode('A'));
      await settle();
      player.emit(player.state.copyWith(playing: false));
      await settle();
      expect(artwork.fetched, hasLength(1));
      expect(sink.current[WidgetKeys.artworkPath], isNull);
    },
  );

  test('no feed, enclosure or image URL and no token is stored', () async {
    await player.play(
      podcast,
      episode('A', image: Uri.parse('https://img.test/ep.jpg')),
    );
    queue.add([QueueEntry(podcast: podcast, episode: episode('N'))]);
    await settle();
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
  });

  test('pause, play and seek publish at once', () async {
    await player.play(podcast, episode('A'));
    await settle();
    var n = sink.refreshes;
    player.emit(player.state.copyWith(playing: false));
    await settle();
    expect(sink.refreshes, n + 1);
    expect(sink.current[WidgetKeys.playing], false);
    n = sink.refreshes;
    player.emit(
      player.state.copyWith(
        position: const Duration(seconds: 90),
        seekCount: 1,
      ),
    );
    await settle();
    expect(sink.refreshes, n + 1);
    expect(sink.current[WidgetKeys.positionMs], 90000);
    n = sink.refreshes;
    player.emit(player.state.copyWith(playing: true));
    await settle();
    expect(sink.refreshes, n + 1);
    expect(sink.current[WidgetKeys.playing], true);
  });

  test('progress while playing is published at most every 15 s', () async {
    await player.play(podcast, episode('A'));
    await settle();
    final n = sink.refreshes;
    clock = clock.add(const Duration(seconds: 5));
    player.emit(player.state.copyWith(position: const Duration(seconds: 5)));
    clock = clock.add(const Duration(seconds: 9));
    player.emit(player.state.copyWith(position: const Duration(seconds: 14)));
    await settle();
    expect(sink.refreshes, n);
    clock = clock.add(const Duration(seconds: 1));
    player.emit(player.state.copyWith(position: const Duration(seconds: 15)));
    await settle();
    expect(sink.refreshes, n + 1);
    expect(sink.current[WidgetKeys.positionMs], 15000);
    clock = clock.add(const Duration(seconds: 3));
    player.emit(player.state.copyWith(position: const Duration(seconds: 18)));
    await settle();
    expect(sink.refreshes, n + 1);
  });

  test('progress while paused is not published', () async {
    await player.play(podcast, episode('A'));
    player.emit(player.state.copyWith(playing: false));
    await settle();
    final n = sink.refreshes;
    clock = clock.add(const Duration(minutes: 5));
    player.emit(player.state.copyWith(position: const Duration(seconds: 30)));
    await settle();
    expect(sink.refreshes, n);
  });

  test('the titles drop a leading podcast name, as in the player', () async {
    Episode prefixed(String id) => Episode(
      guid: id,
      title: 'POD - 0$id - Topic',
      enclosure: Enclosure(url: Uri.parse('https://cdn.test/$id.mp3')),
    );
    await player.play(podcast, prefixed('4'));
    queue.add([QueueEntry(podcast: podcast, episode: prefixed('5'))]);
    await settle();
    expect(sink.current[WidgetKeys.title], '04 - Topic');
    expect(sink.current[WidgetKeys.nextTitle], '05 - Topic');
    expect(sink.current[WidgetKeys.podcast], 'Pod');
  });

  test('a new queue head or skip setting publishes at once', () async {
    await player.play(podcast, episode('A'));
    await settle();
    var n = sink.refreshes;
    queue.add([QueueEntry(podcast: podcast, episode: episode('N'))]);
    await settle();
    expect(sink.refreshes, n + 1);
    expect(sink.current[WidgetKeys.nextTitle], 'Title N');
    n = sink.refreshes;
    queue.add([
      QueueEntry(podcast: podcast, episode: episode('N')),
      QueueEntry(podcast: podcast, episode: episode('M')),
    ]);
    await settle();
    expect(sink.refreshes, n, reason: 'same head, nothing changes');
    skip.add(10);
    await settle();
    expect(sink.refreshes, n + 1);
    expect(sink.current[WidgetKeys.skipForwardSeconds], 10);
    queue.add([]);
    await settle();
    expect(sink.current[WidgetKeys.nextTitle], isNull);
  });

  test('stopping back to idle clears the widget', () async {
    await player.play(podcast, episode('A'));
    await settle();
    player.emit(PlaybackState.idle);
    await settle();
    expect(sink.current[WidgetKeys.hasEpisode], false);
    expect(sink.current[WidgetKeys.title], isNull);
    expect(sink.current[WidgetKeys.artworkPath], isNull);
  });

  test('a failing widget never breaks the publisher', () async {
    sink.failing = true;
    await player.play(podcast, episode('A'));
    await settle();
    sink.failing = false;
    player.emit(player.state.copyWith(playing: false));
    await settle();
    expect(sink.current[WidgetKeys.playing], false);
  });

  test('no widget installed: no artwork download, nothing saved', () async {
    sink.installed = false;
    final saved = sink.saved.length;
    await player.play(podcast, episode('A'));
    await settle();
    expect(artwork.fetched, isEmpty);
    expect(sink.saved.length, saved);
    expect(sink.current[WidgetKeys.title], isNull);
  });

  test('a widget added later gets the current state and artwork', () async {
    sink.installed = false;
    await player.play(podcast, episode('A'));
    await settle();
    sink.installed = true;
    clock = clock.add(const Duration(seconds: 16));
    player.emit(player.state.copyWith(position: const Duration(seconds: 16)));
    await settle();
    expect(artwork.fetched, hasLength(1));
    expect(sink.current[WidgetKeys.title], 'Title A');
    expect(sink.current[WidgetKeys.artworkPath], '/data/widget_artwork.png');
  });

  test('no widget installed: no polling while nothing happens', () async {
    await publisher.dispose();
    sink.installed = false;
    publisher = WidgetPublisher(
      player: player,
      queue: queue.stream,
      skipForward: skip.stream,
      sink: sink,
      artwork: artwork,
      now: () => clock,
      progressInterval: const Duration(milliseconds: 20),
    );
    await player.play(podcast, episode('A'));
    await settle();
    final checks = sink.checks;
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(sink.checks, checks);
  });

  test('a widget added later is found when the app resumes', () async {
    sink.installed = false;
    await player.play(podcast, episode('A'));
    player.emit(player.state.copyWith(playing: false));
    await settle();
    sink.installed = true;
    publisher.onAppResumed();
    await settle();
    expect(sink.current[WidgetKeys.title], 'Title A');
    expect(sink.current[WidgetKeys.playing], false);
    expect(artwork.fetched, hasLength(1));
  });

  test('a failed publish is retried on the next state change', () async {
    sink.failing = true;
    await player.play(podcast, episode('A'));
    await settle();
    sink.failing = false;
    clock = clock.add(const Duration(seconds: 1));
    player.emit(player.state.copyWith(position: const Duration(seconds: 1)));
    await settle();
    expect(sink.current[WidgetKeys.title], 'Title A');
    expect(sink.current[WidgetKeys.playing], true);
  });

  test('a superseded artwork load is told it is no longer current', () async {
    final checks = <bool Function()>[];
    final late = _CapturingArtwork(checks);
    final p2 = WidgetPublisher(
      player: player,
      queue: queue.stream,
      skipForward: skip.stream,
      sink: sink,
      artwork: late,
      now: () => clock,
    );
    await player.play(podcast, episode('A', image: Uri.parse('https://i/a')));
    await settle();
    await player.play(podcast, episode('B', image: Uri.parse('https://i/b')));
    await settle();
    expect(checks, hasLength(2));
    expect(checks[0](), isFalse);
    expect(checks[1](), isTrue);
    await p2.dispose();
    expect(checks[1](), isFalse);
  });
}

class _CapturingArtwork implements WidgetArtwork {
  _CapturingArtwork(this.checks);
  final List<bool Function()> checks;

  @override
  Future<String?> fetch(Uri url, {bool Function()? isCurrent}) async {
    checks.add(isCurrent!);
    return null;
  }
}
