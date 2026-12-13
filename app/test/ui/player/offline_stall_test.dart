import 'dart:async';

import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/domain/network_status.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/theme/bhc_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/player/just_audio_episode_player_test.dart'
    show ControlledAudio, episode, podcast;
import '../../support/fake_local_episode_files.dart';

class _Network implements NetworkStatus {
  var current = NetworkType.wifi;
  final changes = StreamController<NetworkType>.broadcast();

  void set(NetworkType type) {
    current = type;
    changes.add(type);
  }

  @override
  Stream<NetworkType> watch() => Stream.multi((listener) {
    listener.add(current);
    final sub = changes.stream.listen(listener.add, onDone: listener.close);
    listener.onCancel = sub.cancel;
  });
}

void main() {
  final lost = find.text(
    'Connection lost. Playback can resume when you’re back online.',
  );
  for (final downloaded in [false, true]) {
    testWidgets(
      downloaded
          ? 'an offline downloaded episode does not show connection lost'
          : 'only a stalled offline stream shows connection lost',
      (tester) async {
        final audio = ControlledAudio()..dataOnLoad = true;
        final network = _Network();
        final first = episode('A');
        final player = JustAudioEpisodePlayer(
          audio: audio,
          network: network,
          localFiles: downloaded
              ? FakeLocalEpisodeFiles({(podcast.feedUrl, first.guid): '/a.mp3'})
              : null,
        );
        addTearDown(() async {
          await player.dispose();
          await network.changes.close();
        });
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              episodePlayerProvider.overrideWithValue(player),
              playbackStateProvider.overrideWith((ref) => player.states),
              networkStatusProvider.overrideWithValue(network),
            ],
            child: MaterialApp(
              theme: BhcTheme.dark(),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              home: const Scaffold(body: MiniPlayer()),
            ),
          ),
        );
        unawaited(player.play(podcast, first));
        await tester.pump();
        final load = downloaded
            ? audio.setFilePathCompleters.single
            : audio.setUrlCompleters.single;
        load.complete(const Duration(hours: 1));
        audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
        await tester.pump();
        final pauses = audio.pauseCalls;

        audio.stateCtl.add(PlayerState(true, ProcessingState.buffering));
        await tester.pump();
        await tester.pump();
        expect(lost, findsNothing);

        network.set(NetworkType.none);
        await tester.pump();
        await tester.pump();
        expect(lost, downloaded ? findsNothing : findsOneWidget);
        expect(player.state.playing, isTrue);
        expect(player.state.error, isNull);
        expect(player.state.waitingForNetwork, isFalse);
        expect(audio.pauseCalls, pauses);
        expect(audio.stopCalls, 0);

        network.set(NetworkType.wifi);
        await tester.pump();
        await tester.pump();
        expect(lost, findsNothing);
        network.set(NetworkType.none);
        await tester.pump();
        await tester.pump();
        expect(lost, downloaded ? findsNothing : findsOneWidget);

        audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
        await tester.pump();
        await tester.pump();
        expect(lost, downloaded ? findsNothing : findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
        expect(lost, findsNothing);
        expect(audio.playCalls, 1);
        if (!downloaded) {
          audio.errorCtl.add(
            PlayerException(
              0,
              'Source error',
              0,
              networkFailurePosition: const Duration(minutes: 30),
            ),
          );
          await tester.pump();
          await tester.pump();
          expect(lost, findsOneWidget);
          expect(player.state.playing, isFalse);
          expect(player.state.waitingForNetwork, isTrue);
          expect(audio.stopCalls, 1);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  // I30 (device trace): iOS reports loading=true then loading=false in the
  // same millisecond, about every 570 ms, while offline.
  for (final downloaded in [false, true]) {
    testWidgets(
      downloaded
          ? 'loading pulses of a downloaded episode show no notice'
          : 'the notice holds through loading pulses and clears 3 s after',
      (tester) async {
        final audio = ControlledAudio()..dataOnLoad = true;
        final network = _Network()..current = NetworkType.none;
        final first = episode('A');
        final player = JustAudioEpisodePlayer(
          audio: audio,
          network: network,
          localFiles: downloaded
              ? FakeLocalEpisodeFiles({(podcast.feedUrl, first.guid): '/a.mp3'})
              : null,
        );
        addTearDown(() async {
          await player.dispose();
          await network.changes.close();
        });
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              episodePlayerProvider.overrideWithValue(player),
              playbackStateProvider.overrideWith((ref) => player.states),
              networkStatusProvider.overrideWithValue(network),
            ],
            child: MaterialApp(
              theme: BhcTheme.dark(),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              home: const Scaffold(body: MiniPlayer()),
            ),
          ),
        );
        unawaited(player.play(podcast, first));
        await tester.pump();
        (downloaded
                ? audio.setFilePathCompleters.single
                : audio.setUrlCompleters.single)
            .complete(const Duration(hours: 1));
        audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
        await tester.pump();
        await tester.pump();
        expect(lost, findsNothing);

        Future<void> pulse() async {
          audio.stateCtl.add(PlayerState(true, ProcessingState.buffering));
          audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
          await tester.pump();
        }

        // The first pulse starts the stall and the notice's network watch.
        await pulse();
        await tester.pump();
        await tester.pump();
        for (var i = 0; i < 18; i++) {
          await pulse();
          await tester.pump();
          expect(lost, downloaded ? findsNothing : findsOneWidget);
          await tester.pump(const Duration(milliseconds: 570));
          expect(lost, downloaded ? findsNothing : findsOneWidget);
        }
        if (downloaded) return;

        await tester.pump(const Duration(milliseconds: 2400));
        expect(lost, findsOneWidget);
        await tester.pump(const Duration(milliseconds: 200));
        expect(lost, findsNothing);

        await pulse();
        await tester.pump();
        expect(lost, findsOneWidget);
        network.set(NetworkType.wifi);
        await tester.pump();
        await tester.pump();
        expect(lost, findsNothing);
        await pulse();
        await tester.pump();
        expect(lost, findsNothing);
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
