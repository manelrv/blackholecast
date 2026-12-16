import 'package:blackholecast/data/player/just_audio_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'just_audio_episode_player_test.dart' show ControlledAudio;

/// The just_audio side of live radio: the stream's own title (ICY) and an HLS
/// source, on the standard engine.
void main() {
  late ControlledAudio audio;
  late JustAudioEngine engine;

  setUp(() {
    audio = ControlledAudio();
    engine = JustAudioEngine(audio: audio);
  });

  test('a stream loads as a plain URL', () async {
    final loaded = engine.loadLive('https://live.test/uno');
    audio.setUrlCompleters.single.complete(null);
    await loaded;
    expect(audio.setUrlCalls, ['https://live.test/uno']);
    expect(audio.liveSources, isEmpty);
  });

  test('an HLS station loads as an HLS source, whatever its URL', () async {
    await engine.loadLive('https://live.test/index', hls: true);
    expect(audio.setUrlCalls, isEmpty);
    final source = audio.liveSources.single;
    expect(source, isA<HlsAudioSource>());
    expect(
      (source as HlsAudioSource).uri,
      Uri.parse('https://live.test/index'),
    );
  });

  test('the ICY title is the stream title, null without one', () async {
    final titles = <String?>[];
    final sub = engine.icyTitles.listen(titles.add);
    audio.icyCtl.add(
      IcyMetadata(
        info: IcyInfo(title: 'Artist - Song', url: null),
        headers: null,
      ),
    );
    audio.icyCtl.add(IcyMetadata(info: null, headers: null));
    audio.icyCtl.add(null);
    await pumpEventQueue();
    expect(titles, ['Artist - Song', null, null]);
    await sub.cancel();
  });
}
