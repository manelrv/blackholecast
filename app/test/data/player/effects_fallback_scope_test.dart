import '../../support/fake_podcast_playback_settings_repository.dart';

import 'package:blackholecast/domain/podcast_effects.dart';

import 'dart:async';

import 'package:blackholecast/data/player/effect_routing_episode_player.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/data/player/native_effects_engine.dart';
import 'package:blackholecast/domain/playback_effects.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast_audio_engine/blackholecast_audio_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_audio_engine_channel.dart';
import '../../support/fake_local_episode_files.dart';
import '../../support/fake_playback_engine.dart';

class _GatedChannel extends FakeAudioEngineChannel {
  Completer<void>? nextTrimReply;

  @override
  Future<void> setTrimLevel(EngineTrimLevel level) {
    final reply = nextTrimReply;
    nextTrimReply = null;
    return super.setTrimLevel(level).then((_) => reply?.future);
  }
}

void main() {
  final podcast = Podcast(feedUrl: Uri.parse('https://a.test/rss'), title: 'A');
  Episode episode(String id) => Episode(
    guid: id,
    title: id,
    enclosure: Enclosure(url: Uri.parse('https://a.test/$id.mp3')),
  );
  const position = Duration(seconds: 7);
  late FakePlaybackEngine standard;
  late _GatedChannel channel;
  late InMemoryPlaybackEffects effects;
  late EffectRoutingEpisodePlayer player;

  setUp(() {
    standard = FakePlaybackEngine('standard');
    channel = _GatedChannel();
    effects = InMemoryPlaybackEffects()
      ..set(const PlaybackEffects(trim: TrimLevel.light, boost: true));
    final files = FakeLocalEpisodeFiles({
      (podcast.feedUrl, 'one'): '/one.mp3',
      (podcast.feedUrl, 'two'): '/two.mp3',
    });
    player = EffectRoutingEpisodePlayer(
      core: JustAudioEpisodePlayer(engine: standard, localFiles: files),
      effects: NativeEffectsEngine(channel: channel, effects: effects),
      effectsSource: effects,
      localFiles: files,
      nativeEngine: () => true,
    );
    addTearDown(player.dispose);
  });

  Future<void> play(String id) async {
    await player.startAt(podcast, episode(id), position);
    channel.emit(const StateEvent(EngineState.playing));
    channel.emit(const PositionEvent(position));
    await pumpEventQueue();
  }

  test('a pending live reply cannot fall back a different episode', () async {
    await play('one');
    final reply = Completer<void>();
    channel.nextTrimReply = reply;
    await effects.setTrim(TrimLevel.strong);
    await pumpEventQueue();
    expect(channel.nextTrimReply, isNull);
    await play('two');
    reply.completeError(PlatformException(code: 'read_failed'));
    await pumpEventQueue();
    expect(player.state.episode!.guid, 'two');
    expect(standard.loads, isEmpty);
    expect(player.state.effectsUnavailable, isFalse);
  });

  test(
    'failure rebuilding after native pause does not resume on standard',
    () async {
      await play('one');
      channel.emit(const StateEvent(EngineState.paused));
      await pumpEventQueue();
      expect(player.state.playing, isFalse);
      channel.emit(const ErrorEvent('read_failed', 'route rebuild failed'));
      channel.emit(const StateEvent(EngineState.error));
      await pumpEventQueue();
      expect(standard.loads, [('file', '/one.mp3', position)]);
      expect(player.state.effectsUnavailable, isTrue);
      expect(standard.playCalls, 0);
    },
  );

  test(
    'undecodable download falls back at source position and never retries',
    () async {
      channel.loadError = PlatformException(code: 'file_open_failed');
      await player.startAt(podcast, episode('one'), position);
      await pumpEventQueue();
      expect(standard.loads.single, ('file', '/one.mp3', position));
      expect(player.state.effectsUnavailable, isTrue);
      await effects.setTrim(TrimLevel.strong);
      await player.startAt(podcast, episode('one'), position);
      await pumpEventQueue();
      expect(channel.calls.where((c) => c.startsWith('load(')), hasLength(1));
      expect(standard.loads, hasLength(2));
    },
  );

  test('iOS applies both overrides on the loaded native engine', () async {
    final settings = FakePodcastPlaybackSettingsRepository();
    final fx = PodcastEffects(global: effects, settings: settings);
    final files = FakeLocalEpisodeFiles({(podcast.feedUrl, 'one'): '/one.mp3'});
    final native = FakeAudioEngineChannel();
    final fallback = FakePlaybackEngine('fallback');
    final router = EffectRoutingEpisodePlayer(
      core: JustAudioEpisodePlayer(
        engine: fallback,
        localFiles: files,
        podcastSettings: settings,
        effectsFollower: fx,
      ),
      effects: NativeEffectsEngine(channel: native, effects: fx),
      effectsSource: fx,
      localFiles: files,
      follower: fx,
      nativeEngine: () => true,
    );
    addTearDown(() async {
      await router.dispose();
      await fx.dispose();
    });
    await router.startAt(podcast, episode('one'), position);
    native.emit(const StateEvent(EngineState.playing));
    await pumpEventQueue();
    expect(router.state.playing, isTrue);
    native.calls.clear();
    await settings.setVoiceBoost(podcast.feedUrl, false);
    await settings.setTrimLevel(podcast.feedUrl, TrimLevel.strong);
    await pumpEventQueue();
    expect(
      native.calls,
      containsAll(['setBoost(false)', 'setTrimLevel(strong)']),
    );
    expect(native.calls.where((s) => s.startsWith('load(')), isEmpty);
    expect(fallback.loads, isEmpty);
  });
}
