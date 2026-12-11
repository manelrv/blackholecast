import 'dart:async';

import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/player/player_screen.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../data/player/just_audio_episode_player_test.dart'
    show ControlledAudio;
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';
import 'shell/now_playing_column_test.dart' show alpha, column, l10n;

void main() {
  for (final surface in ['mini', 'screen', 'column']) {
    testWidgets('$surface retries with a fresh 30s deadline', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(surface == 'column' ? 1300 : 599, 900);
      addTearDown(t.view.reset);
      final a = ControlledAudio();
      final p = JustAudioEpisodePlayer(audio: a);
      addTearDown(p.dispose);
      await pumpApp(t, FakePodcastRepository([alpha]), player: p);
      unawaited(p.play(alpha, alpha.episodes.single));
      await t.pump();
      await t.pump(const Duration(seconds: 30));
      await t.pumpAndSettle();
      expect(p.state.error, isA<AudioStartTimeout>());
      if (surface == 'screen') {
        final context = t.element(find.byType(MiniPlayer));
        unawaited(
          Navigator.of(context).push<void>(
            PageRouteBuilder<void>(
              pageBuilder: (_, _, _) => const PlayerScreen(),
            ),
          ),
        );
        await t.pumpAndSettle();
      }
      final within = switch (surface) {
        'screen' => find.byType(PlayerScreen),
        'column' => column,
        _ => find.byType(MiniPlayer),
      };
      await t.tap(
        find.descendant(of: within, matching: find.byTooltip(l10n.playerPlay)),
      );
      await t.pump();
      expect(a.setUrlCalls, hasLength(2));
      await t.pump(const Duration(seconds: 29));
      expect(p.state.error, isNull);
      await t.pump(const Duration(seconds: 1));
      expect(p.state.error, isA<AudioStartTimeout>());
      expect(a.stopCalls, 2);
    });
  }
}
