import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/player/player_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_playback_settings_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

final podcast = podcastOf(
  'Alpha',
  episodes: [episodeOf('Pilot', duration: const Duration(minutes: 40))],
);
final episode = podcast.episodes.single;

PlaybackState playing({
  Duration position = const Duration(minutes: 10),
  double speed = 1.0,
}) => PlaybackState(
  podcast: podcast,
  episode: episode,
  playing: true,
  position: position,
  duration: episode.duration,
  speed: speed,
);

class Rig {
  Rig(this.player, this.settings);
  final FakeEpisodePlayer player;
  final FakePlaybackSettingsRepository settings;
}

/// The player screen over fakes; the sleep timer runs on the test clock.
Future<Rig> openPlayer(
  WidgetTester tester, {
  PlaybackSettings initial = const PlaybackSettings(),
  String locale = 'en',
}) async {
  final player = FakeEpisodePlayer();
  final settings = FakePlaybackSettingsRepository(initial);
  await pumpApp(
    tester,
    FakePodcastRepository([podcast]),
    player: player,
    settings: settings,
    locale: locale,
    overrides: [
      sleepTimerProvider.overrideWith((ref) {
        final timer = SleepTimer(
          player,
          flush: () async {},
          now: () => tester.binding.clock.now(),
        );
        ref.onDispose(timer.dispose);
        return timer;
      }),
    ],
  );
  player.emit(playing(speed: initial.speed));
  await tester.pumpAndSettle();
  await tester.tap(find.byType(MiniPlayer));
  await tester.pumpAndSettle();
  return Rig(player, settings);
}

/// Unmounts the app so the sleep timer's timers are cancelled.
Future<void> unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
}

Finder inPlayer(Finder f) =>
    find.descendant(of: find.byType(PlayerScreen), matching: f);

void main() {
  group('skip buttons', () {
    testWidgets('default to 15 s back and 30 s forward', (tester) async {
      final rig = await openPlayer(tester);
      expect(find.byTooltip('Back 15 seconds'), findsOneWidget);
      expect(find.byTooltip('Forward 30 seconds'), findsOneWidget);
      await tester.tap(find.byTooltip('Back 15 seconds'));
      await tester.tap(find.byTooltip('Forward 30 seconds'));
      expect(rig.player.seekCalls, [
        const Duration(minutes: 9, seconds: 45),
        const Duration(minutes: 10, seconds: 30),
      ]);
    });

    testWidgets('use the configured intervals', (tester) async {
      final rig = await openPlayer(
        tester,
        initial: const PlaybackSettings(skipBack: 45, skipForward: 90),
      );
      expect(find.byTooltip('Back 45 seconds'), findsOneWidget);
      expect(find.byTooltip('Forward 90 seconds'), findsOneWidget);
      expect(find.byTooltip('Back 15 seconds'), findsNothing);
      await tester.tap(find.byTooltip('Back 45 seconds'));
      await tester.tap(find.byTooltip('Forward 90 seconds'));
      expect(rig.player.seekCalls, [
        const Duration(minutes: 9, seconds: 15),
        const Duration(minutes: 11, seconds: 30),
      ]);
    });

    testWidgets('semantics announce the seconds', (tester) async {
      final handle = tester.ensureSemantics();
      await openPlayer(
        tester,
        initial: const PlaybackSettings(skipBack: 5, skipForward: 10),
      );
      expect(
        tester.getSemantics(find.byTooltip('Back 5 seconds')).tooltip,
        'Back 5 seconds',
      );
      expect(
        tester.getSemantics(find.byTooltip('Forward 10 seconds')).tooltip,
        'Forward 10 seconds',
      );
      handle.dispose();
    });

    testWidgets('follow a change made while the screen is open', (
      tester,
    ) async {
      final rig = await openPlayer(tester);
      await rig.settings.setSkipBack(60);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Back 60 seconds'), findsOneWidget);
      await tester.tap(find.byTooltip('Back 60 seconds'));
      expect(rig.player.seekCalls, [const Duration(minutes: 9)]);
    });

    testWidgets('keep the 0..duration clamp', (tester) async {
      final rig = await openPlayer(
        tester,
        initial: const PlaybackSettings(skipBack: 60, skipForward: 90),
      );
      rig.player.emit(playing(position: const Duration(seconds: 20)));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back 60 seconds'));
      rig.player.emit(playing(position: const Duration(minutes: 39)));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Forward 90 seconds'));
      expect(rig.player.seekCalls, [
        Duration.zero,
        const Duration(minutes: 40),
      ]);
    });
  });

  group('speed', () {
    testWidgets('normal speed shows no badge, only the button', (tester) async {
      await openPlayer(tester);
      expect(find.byTooltip(l10n.playerSpeed), findsOneWidget);
      expect(find.text('1.0×'), findsNothing);
      expect(find.text('1.5×'), findsNothing);
    });

    testWidgets('a speed other than 1.0 is shown in mini and player screen', (
      tester,
    ) async {
      final rig = await openPlayer(tester);
      rig.player.emit(playing(speed: 1.5));
      await tester.pumpAndSettle();
      expect(inPlayer(find.text('1.5×')), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('1.5×'),
        ),
        findsOneWidget,
      );

      rig.player.emit(playing(speed: 1.0));
      await tester.pumpAndSettle();
      expect(find.text('1.5×'), findsNothing);
    });

    testWidgets('the sheet offers the presets and stores the chosen one', (
      tester,
    ) async {
      final rig = await openPlayer(tester);
      await tester.tap(find.byTooltip(l10n.playerSpeed));
      await tester.pumpAndSettle();
      for (final preset in ['0.8×', '1.0×', '1.2×', '1.5×', '2.0×']) {
        expect(find.widgetWithText(ChoiceChip, preset), findsOneWidget);
      }
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '1.0×'))
            .selected,
        isTrue,
      );

      await tester.tap(find.widgetWithText(ChoiceChip, '1.5×'));
      await tester.pumpAndSettle();
      expect(rig.settings.speedCalls, [1.5]);
      expect(rig.settings.current.speed, 1.5);
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '1.5×'))
            .selected,
        isTrue,
      );
    });

    testWidgets('the slider spans 0.5x to 3.0x in 0.1 steps', (tester) async {
      final rig = await openPlayer(tester);
      await tester.tap(find.byTooltip(l10n.playerSpeed));
      await tester.pumpAndSettle();
      final finder = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Slider),
      );
      final slider = tester.widget<Slider>(finder);
      expect(slider.min, 0.5);
      expect(slider.max, 3.0);
      expect(slider.divisions, 25);

      await tester.drag(finder, const Offset(2000, 0));
      await tester.pumpAndSettle();
      expect(rig.settings.current.speed, 3.0);
      await tester.drag(finder, const Offset(-4000, 0));
      await tester.pumpAndSettle();
      expect(rig.settings.current.speed, 0.5);
    });
  });

  group('sleep timer', () {
    Future<void> openSheet(WidgetTester tester) async {
      await tester.tap(find.byTooltip(l10n.playerSleepTimer));
      await tester.pumpAndSettle();
    }

    testWidgets('the sheet lists every option and no cancel while off', (
      tester,
    ) async {
      await openPlayer(tester);
      await openSheet(tester);
      for (final m in sleepTimerMinutes) {
        expect(find.text(l10n.durationMinutes(m)), findsOneWidget);
      }
      expect(
        find.text(l10n.sleepTimerEndOfEpisode, skipOffstage: false),
        findsOneWidget,
      );
      expect(find.text(l10n.sleepTimerCancel), findsNothing);
      expect(find.text('5 minutes'), findsOneWidget);
    });

    testWidgets('minutes: shows the time left, then pauses and clears', (
      tester,
    ) async {
      final rig = await openPlayer(tester);
      await openSheet(tester);
      await tester.tap(find.text('5 minutes'));
      await tester.pumpAndSettle();
      expect(inPlayer(find.text('Pauses in 5:00')), findsOneWidget);

      await tester.pump(const Duration(minutes: 1));
      expect(inPlayer(find.text('Pauses in 4:00')), findsOneWidget);

      await tester.pump(const Duration(minutes: 4));
      await tester.pump();
      expect(rig.player.pauseCalls, 1);
      expect(inPlayer(find.textContaining('Pauses')), findsNothing);
      await unmount(tester);
    });

    testWidgets('end of episode: indicator, then pauses when it completes', (
      tester,
    ) async {
      final rig = await openPlayer(tester);
      await openSheet(tester);
      await tester.ensureVisible(find.text(l10n.sleepTimerEndOfEpisode));
      await tester.tap(find.text(l10n.sleepTimerEndOfEpisode));
      await tester.pumpAndSettle();
      expect(
        inPlayer(find.text(l10n.sleepTimerEndOfEpisodeActive)),
        findsOneWidget,
      );

      rig.player.emit(playing().copyWith(playing: false, completed: true));
      await tester.pumpAndSettle();
      expect(rig.player.pauseCalls, 1);
      expect(
        inPlayer(find.text(l10n.sleepTimerEndOfEpisodeActive)),
        findsNothing,
      );
      await unmount(tester);
    });

    testWidgets('cancel clears the timer and nothing fires', (tester) async {
      final rig = await openPlayer(tester);
      await openSheet(tester);
      await tester.tap(find.text('10 minutes'));
      await tester.pumpAndSettle();
      expect(inPlayer(find.textContaining('Pauses in')), findsOneWidget);

      await openSheet(tester);
      await tester.tap(find.text(l10n.sleepTimerCancel));
      await tester.pumpAndSettle();
      expect(inPlayer(find.textContaining('Pauses in')), findsNothing);

      await tester.pump(const Duration(minutes: 30));
      expect(rig.player.pauseCalls, 0);
      await unmount(tester);
    });
  });

  test('new strings exist in es and ca with plurals', () {
    final es = lookupAppLocalizations(const Locale('es'));
    final ca = lookupAppLocalizations(const Locale('ca'));
    expect(es.playerBack(1), 'Retroceder 1 segundo');
    expect(es.playerForward(45), 'Avanzar 45 segundos');
    expect(ca.playerBack(1), 'Retrocedeix 1 segon');
    expect(ca.playerForward(45), 'Avança 45 segons');
    expect(es.durationMinutes(1), '1 minuto');
    expect(es.durationMinutes(15), '15 minutos');
    expect(ca.durationMinutes(1), '1 minut');
    expect(ca.durationMinutes(15), '15 minuts');
    expect(es.durationSeconds(30), '30 segundos');
    expect(ca.durationSeconds(30), '30 segons');
    expect(l10n.durationMinutes(1), '1 minute');
    expect(l10n.durationSeconds(1), '1 second');
    expect(es.playerSpeedValue(1.5), '1,5×');
    expect(ca.playerSpeedValue(1.5), '1,5×');
    expect(l10n.playerSpeedValue(1.5), '1.5×');
    for (final l in [es, ca]) {
      expect(l.settingsTitle, isNot(l10n.settingsTitle));
      expect(l.playerSleepTimer, isNot(l10n.playerSleepTimer));
      expect(l.sleepTimerRemaining('1:00'), contains('1:00'));
    }
  });
}
