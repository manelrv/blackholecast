import 'package:blackholecast/data/carplay/carplay_channel.dart';
import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/domain/browse_tree.dart';
import 'package:blackholecast/domain/episode_player.dart' show PlaybackState;
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_playback_settings_repository.dart';
import '../player/episode_audio_handler_browse_test.dart'
    show FakeBrowseSource, show;
import '../player/episode_audio_handler_radio_test.dart'
    show FakeRadioSource, st, strings;

/// CarPlay with radio (D52, S5): the Library sections come through the same
/// tree with a `section` per item, a station plays through the handler, and
/// the Now Playing options of a live item have no speeds and no skips.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestWidgetsFlutterBinding.instance.defaultBinaryMessenger;
  const name = 'blackholecast/carplay';
  const channel = MethodChannel(name);
  late FakeEpisodePlayer player;
  late FakeRadioSource radio;
  late EpisodeAudioHandler handler;
  late CarPlayChannel carPlay;
  late List<MethodCall> sent;

  Future<Object?> fromNative(String method, Object? args) async {
    final reply = await messenger.handlePlatformMessage(
      name,
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
      null,
    );
    return reply == null
        ? null
        : const StandardMethodCodec().decodeEnvelope(reply);
  }

  setUp(() async {
    player = FakeEpisodePlayer();
    radio = FakeRadioSource();
    handler = EpisodeAudioHandler(
      player,
      flush: () async {},
      browse: FakeBrowseSource(BrowseData(subscriptions: [show])),
      radio: radio,
      browseStrings: () => strings,
      browseDebounce: Duration.zero,
    );
    sent = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent.add(call);
      return null;
    });
    carPlay = CarPlayChannel(
      handler,
      channel: channel,
      settings: FakePlaybackSettingsRepository(),
      browseStrings: () => strings,
    );
    await pumpEventQueue();
  });

  tearDown(() async {
    carPlay.dispose();
    await handler.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  List<Map<Object?, Object?>> options() => [
    for (final c in sent)
      if (c.method == 'playbackOptions') c.arguments as Map<Object?, Object?>,
  ];

  test(
    'Library is the Emisoras folder, then the podcasts, with no sections',
    () async {
      radio.favs = [st(1, favicon: 'https://live.test/1.png')];
      final items =
          await fromNative('children', {'parentId': 'tab:library'}) as List;
      expect(
        [for (final i in items) (i as Map)['title']],
        ['Emisoras', 'Show'],
      );
      expect((items.first as Map)['playable'], isFalse);
      expect(items.every((i) => !(i as Map).containsKey('section')), isTrue);
    },
  );

  test('the Emisoras folder has playable stations, then Destacadas', () async {
    radio.favs = [st(1, favicon: 'https://live.test/1.png')];
    final items =
        await fromNative('children', {'parentId': browseAllStationsId}) as List;
    expect(
      [for (final i in items) (i as Map)['title']],
      ['Radio 1', 'Destacadas'],
    );
    final station = items.first as Map;
    expect(station['id'], 'radio:id-1');
    expect(station['playable'], isTrue);
    expect(station['subtitle'], 'En directo');
    expect(station['artUri'], 'https://live.test/1.png');
    expect((items[1] as Map)['playable'], isFalse);
  });

  test('the root keeps the four tabs', () async {
    final items = await fromNative('children', {'parentId': 'root'}) as List;
    expect(
      [for (final i in items) (i as Map)['id']],
      ['tab:library', 'tab:continue', 'tab:up_next', 'tab:lists'],
    );
  });

  test('play of a station id plays it live', () async {
    radio.favs = [st(1)];
    expect(await fromNative('play', {'id': 'radio:id-1'}), isTrue);
    expect(player.stationCalls.map((s) => s.id), ['id-1']);
    expect(await fromNative('play', {'id': 'radio:nope'}), isFalse);
  });

  test('a live item sends options without speeds or skips, then podcast '
      'options are back unchanged', () async {
    expect(options().single, {
      'skipBackSeconds': defaultSkipBack,
      'skipForwardSeconds': defaultSkipForward,
      'speeds': speedPresets,
      'speed': defaultSpeed,
    });
    await player.playStation(st(1));
    await pumpEventQueue();
    expect(options().last, {
      'live': true,
      'skipBackSeconds': 0,
      'skipForwardSeconds': 0,
      'speeds': <double>[],
      'speed': 1.0,
    });
    player.emit(
      PlaybackState(podcast: show, episode: show.episodes[0], speed: 1.5),
    );
    await pumpEventQueue();
    expect(options().last, {
      'skipBackSeconds': defaultSkipBack,
      'skipForwardSeconds': defaultSkipForward,
      'speeds': speedPresets,
      'speed': 1.5,
    });
  });

  test('a live title change does not resend the options', () async {
    await player.playStation(st(1));
    await pumpEventQueue();
    final n = options().length;
    player.emit(player.state.copyWith(liveTitle: 'Song'));
    await pumpEventQueue();
    expect(options().length, n);
  });

  test('the rate button of a live item changes no speed', () async {
    await player.playStation(st(1));
    await fromNative('cycleSpeed', null);
    expect(player.speedCalls, isEmpty);
    expect(await fromNative('nowPlayingPodcast', null), isNull);
  });
}
