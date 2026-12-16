import 'dart:async';
import 'dart:ui' show Locale;

import 'package:blackholecast/data/widget/widget_commands.dart';
import 'package:blackholecast/data/widget/widget_publisher.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/queue_repository.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';

/// The home-screen widget with a live station (D52, S5): the station name,
/// "En directo" or the stream's title, the logo, play/pause only.
class _Sink implements WidgetSink {
  final saved = <Map<String, Object?>>[];
  var refreshes = 0;
  final current = <String, Object?>{};

  @override
  Future<bool> hasWidgets() async => true;

  @override
  Future<void> save(Map<String, Object?> values) async {
    saved.add(values);
    // The platform sink removes a key saved as null.
    for (final e in values.entries) {
      if (e.value == null) {
        current.remove(e.key);
      } else {
        current[e.key] = e.value;
      }
    }
  }

  @override
  Future<void> refresh() async => refreshes++;
}

class _Artwork implements WidgetArtwork {
  final fetched = <Uri>[];

  @override
  Future<String?> fetch(Uri url, {bool Function()? isCurrent}) async {
    fetched.add(url);
    return '/data/widget_artwork.png';
  }
}

const station = RadioStation(
  id: 'id-1',
  name: 'Radio Uno',
  streamUrl: 'https://live.test/uno?token=SECRET',
  favicon: 'https://live.test/uno.png',
);

final podcast = Podcast(feedUrl: Uri.parse('https://p.test/f'), title: 'Pod');
final episode = Episode(
  guid: 'A',
  title: 'Title A',
  enclosure: Enclosure(url: Uri.parse('https://cdn.test/a.mp3')),
  duration: const Duration(minutes: 10),
);

void main() {
  late FakeEpisodePlayer player;
  late StreamController<List<QueueEntry>> queue;
  late StreamController<int> skip;
  late StreamController<AppLocalizations> labels;
  late _Sink sink;
  late _Artwork artwork;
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
    artwork = _Artwork();
    publisher = WidgetPublisher(
      player: player,
      queue: queue.stream,
      skipForward: skip.stream,
      labels: labels.stream,
      sink: sink,
      artwork: artwork,
      now: () => clock,
    );
    skip.add(45);
    await settle();
  });
  tearDown(() async {
    await publisher.dispose();
    await queue.close();
    await skip.close();
    await labels.close();
  });

  test('a station publishes its name, the live line and the logo', () async {
    labels.add(lookupAppLocalizations(const Locale('es')));
    queue.add([QueueEntry(podcast: podcast, episode: episode)]);
    await settle();
    await player.playStation(station);
    await settle();
    expect(sink.current[WidgetKeys.live], true);
    expect(sink.current[WidgetKeys.hasEpisode], true);
    expect(sink.current[WidgetKeys.title], 'Radio Uno');
    expect(sink.current[WidgetKeys.podcast], 'En directo');
    expect(sink.current[WidgetKeys.playing], true);
    expect(sink.current[WidgetKeys.artworkPath], '/data/widget_artwork.png');
    expect(artwork.fetched, [Uri.parse('https://live.test/uno.png')]);
  });

  test('no progress, no next title and no skip for a station', () async {
    queue.add([QueueEntry(podcast: podcast, episode: episode)]);
    await settle();
    await player.playStation(station);
    await settle();
    expect(sink.current.containsKey(WidgetKeys.positionMs), isFalse);
    expect(sink.current.containsKey(WidgetKeys.durationMs), isFalse);
    expect(sink.current.containsKey(WidgetKeys.nextTitle), isFalse);
    expect(sink.current.containsKey(WidgetKeys.skipForwardSeconds), isFalse);
  });

  test(
    'without labels (Android) the live line is left for the widget',
    () async {
      await player.playStation(station);
      await settle();
      expect(sink.current.containsKey(WidgetKeys.podcast), isFalse);
      expect(sink.current[WidgetKeys.live], true);
    },
  );

  test('the stream title is the line under the name, and a change is '
      'published', () async {
    labels.add(lookupAppLocalizations(const Locale('es')));
    await player.playStation(station);
    await settle();
    player.emit(player.state.copyWith(liveTitle: 'Artist - Song'));
    await settle();
    expect(sink.current[WidgetKeys.podcast], 'Artist - Song');
  });

  test('pause shows paused, play shows playing', () async {
    await player.playStation(station);
    await settle();
    await player.pause();
    await settle();
    expect(sink.current[WidgetKeys.playing], false);
    await player.resume();
    await settle();
    expect(sink.current[WidgetKeys.playing], true);
  });

  test('a playing station is published again every progress interval '
      '(the widget trusts "playing" for 30 s)', () async {
    await player.playStation(station);
    await settle();
    final saved = sink.saved.length;
    clock = clock.add(widgetProgressInterval);
    player.emit(player.state.copyWith());
    await settle();
    expect(sink.saved.length, saved + 1);
    expect(
      sink.current[WidgetKeys.publishedAtMs],
      clock.millisecondsSinceEpoch,
    );
  });

  test(
    'back to a podcast clears live and publishes the podcast payload',
    () async {
      await player.playStation(station);
      await settle();
      await player.play(podcast, episode);
      await settle();
      expect(sink.current.containsKey(WidgetKeys.live), isFalse);
      expect(sink.current, {
        WidgetKeys.hasEpisode: true,
        WidgetKeys.title: 'Title A',
        WidgetKeys.podcast: 'Pod',
        WidgetKeys.playing: true,
        WidgetKeys.positionMs: 0,
        WidgetKeys.durationMs: 600000,
        WidgetKeys.skipForwardSeconds: 45,
        WidgetKeys.publishedAtMs: clock.millisecondsSinceEpoch,
      });
    },
  );

  test('a podcast never publishes live as true', () async {
    await player.play(podcast, episode);
    await settle();
    expect(sink.saved.any((m) => m[WidgetKeys.live] == true), isFalse);
    expect(sink.current.containsKey(WidgetKeys.live), isFalse);
  });

  test('the widget skip button does nothing for a station', () async {
    var skips = 0;
    final runner = WidgetCommandRunner(
      player: player,
      skipForward: () async => skips++,
      resumeLast: () async => false,
    );
    await player.playStation(station);
    await runner.run(WidgetCommand.skipForward);
    expect(skips, 0);
    await runner.run(WidgetCommand.togglePlayPause);
    expect(player.pauseCalls, 1);
  });

  group('a podcast clears a stored live flag', () {
    const station = RadioStation(
      id: 's',
      name: 'Station',
      streamUrl: 'https://radio.example/s',
    );
    final show = Podcast(
      feedUrl: Uri.parse('https://pod.example/feed'),
      title: 'Pod',
    );
    final episode = Episode(
      guid: 'e',
      title: 'Episode',
      enclosure: Enclosure(url: Uri.parse('https://pod.example/e')),
    );

    test('when the station save is still in flight', () async {
      final started = Completer<void>();
      final release = Completer<void>();
      final blocking = _BlockingSink(started, release);
      final p = WidgetPublisher(
        player: player,
        queue: const Stream.empty(),
        skipForward: const Stream.empty(),
        sink: blocking,
        artwork: artwork,
      );
      addTearDown(p.dispose);
      await player.playStation(station);
      await started.future;
      await player.play(show, episode);
      await pumpEventQueue();
      release.complete();
      await p.settled();
      expect(blocking.current['title'], 'Episode');
      expect(blocking.current.containsKey('live'), isFalse);
    });

    test('after an app restart (the native prefs outlive it)', () async {
      final shared = _Sink();
      final first = FakeEpisodePlayer();
      final old = WidgetPublisher(
        player: first,
        queue: const Stream.empty(),
        skipForward: const Stream.empty(),
        sink: shared,
        artwork: artwork,
      );
      await first.playStation(station);
      await old.settled();
      await old.dispose();
      final next = FakeEpisodePlayer();
      final p = WidgetPublisher(
        player: next,
        queue: const Stream.empty(),
        skipForward: const Stream.empty(),
        sink: shared,
        artwork: artwork,
      );
      addTearDown(p.dispose);
      await next.play(show, episode);
      await p.settled();
      expect(shared.current['title'], 'Episode');
      expect(shared.current.containsKey('live'), isFalse);
    });
  });
}

/// Holds the save of the station until released.
class _BlockingSink extends _Sink {
  _BlockingSink(this.started, this.release);
  final Completer<void> started;
  final Completer<void> release;

  @override
  Future<void> save(Map<String, Object?> values) async {
    if (values['title'] == 'Station') {
      started.complete();
      await release.future;
    }
    await super.save(values);
  }
}
