import 'dart:async';

import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/player/player_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_playback_settings_repository.dart';
import '../support/fake_podcast_playback_settings_repository.dart';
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
  Rig(this.player, this.settings, this.podcastSettings);
  final FakeEpisodePlayer player;
  final FakePlaybackSettingsRepository settings;
  final FakePodcastPlaybackSettingsRepository podcastSettings;
}

/// The player screen over fakes; the sleep timer runs on the test clock.
Future<Rig> openPlayer(
  WidgetTester tester, {
  PlaybackSettings initial = const PlaybackSettings(),
  PodcastPlaybackSettings? podcastInitial,
  FakePodcastPlaybackSettingsRepository? podcastRepository,
  String locale = 'en',
}) async {
  final player = FakeEpisodePlayer();
  final settings = FakePlaybackSettingsRepository(initial);
  final podcastSettings =
      podcastRepository ?? FakePodcastPlaybackSettingsRepository();
  if (podcastInitial != null) {
    podcastSettings.seed(podcast.feedUrl, podcastInitial);
  }
  await pumpApp(
    tester,
    FakePodcastRepository([podcast]),
    player: player,
    settings: settings,
    podcastPlayback: podcastSettings,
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
  player.emit(playing(speed: podcastInitial?.speed ?? initial.speed));
  await tester.pumpAndSettle();
  await tester.tap(find.byType(MiniPlayer));
  await tester.pumpAndSettle();
  return Rig(player, settings, podcastSettings);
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
      // Skips go from the position now (the seek moved it): put it back.
      rig.player.emit(playing());
      await tester.pump();
      await tester.tap(find.byTooltip('Forward 30 seconds'));
      expect(rig.player.seekCalls, [
        const Duration(minutes: 9, seconds: 45),
        const Duration(minutes: 10, seconds: 30),
      ]);
    });

    testWidgets('show the seconds as a label beside a plain arrow', (
      tester,
    ) async {
      await openPlayer(tester);
      final labels = tester
          .widgetList<Text>(find.byKey(const ValueKey('skip-seconds')))
          .map((t) => t.data)
          .toList();
      expect(labels, ['15', '30']);
      for (final tip in ['Back 15 seconds', 'Forward 30 seconds']) {
        final button = find.byTooltip(tip);
        // The label is outside the arrow icon, not stacked on it.
        final icon = find.descendant(
          of: button,
          matching: find.byIcon(Icons.replay),
        );
        final label = find.descendant(
          of: button,
          matching: find.byKey(const ValueKey('skip-seconds')),
        );
        expect(
          tester.getTopLeft(label).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(icon).dy - 0.5),
        );
      }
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
      // Skips go from the position now (the seek moved it): put it back.
      rig.player.emit(playing());
      await tester.pump();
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

    testWidgets('without a podcast speed the sheet edits the global one and '
        'has no "Use default speed"', (tester) async {
      final rig = await openPlayer(tester);
      await tester.tap(find.byTooltip(l10n.playerSpeed));
      await tester.pumpAndSettle();
      expect(find.text(l10n.playerSpeedUseDefault), findsNothing);
      expect(find.text(l10n.playerSpeedPodcast), findsNothing);
      await tester.tap(find.widgetWithText(ChoiceChip, '2.0×'));
      await tester.pumpAndSettle();
      expect(rig.settings.speedCalls, [2.0]);
      expect(rig.podcastSettings.speedCalls, isEmpty);
    });

    group('when the playing podcast has its own speed', () {
      const own = PodcastPlaybackSettings(speed: 1.8);

      testWidgets('shows it, says so, and selects its preset', (tester) async {
        await openPlayer(
          tester,
          initial: const PlaybackSettings(speed: 1.2),
          podcastInitial: own,
        );
        await tester.tap(find.byTooltip(l10n.playerSpeed));
        await tester.pumpAndSettle();
        final sheet = find.byType(BottomSheet);
        expect(
          find.descendant(of: sheet, matching: find.text('1.8×')),
          findsWidgets,
        );
        expect(find.text(l10n.playerSpeedPodcast), findsOneWidget);
        expect(find.text(l10n.playerSpeedUseDefault), findsOneWidget);
        expect(
          tester
              .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '1.2×'))
              .selected,
          isFalse,
          reason: 'the global preset is not the one in use',
        );
      });

      testWidgets('a preset changes the podcast speed, not the global one', (
        tester,
      ) async {
        final rig = await openPlayer(tester, podcastInitial: own);
        await tester.tap(find.byTooltip(l10n.playerSpeed));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ChoiceChip, '1.5×'));
        await tester.pumpAndSettle();
        expect(rig.podcastSettings.speedCalls, [(podcast.feedUrl, 1.5)]);
        expect(rig.settings.speedCalls, isEmpty);
        expect(rig.settings.current.speed, 1.0);
      });

      testWidgets('the slider changes the podcast speed', (tester) async {
        final rig = await openPlayer(tester, podcastInitial: own);
        await tester.tap(find.byTooltip(l10n.playerSpeed));
        await tester.pumpAndSettle();
        final finder = find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(Slider),
        );
        await tester.drag(finder, const Offset(2000, 0));
        await tester.pumpAndSettle();
        expect(rig.podcastSettings.speedCalls, [(podcast.feedUrl, 3.0)]);
        expect(rig.settings.speedCalls, isEmpty);
      });

      testWidgets('"Use default speed" clears the podcast speed', (
        tester,
      ) async {
        final rig = await openPlayer(
          tester,
          initial: const PlaybackSettings(speed: 1.2),
          podcastInitial: own,
        );
        await tester.tap(find.byTooltip(l10n.playerSpeed));
        await tester.pumpAndSettle();
        await tester.tap(find.text(l10n.playerSpeedUseDefault));
        await tester.pumpAndSettle();
        expect(rig.podcastSettings.speedCalls, [(podcast.feedUrl, null)]);
        expect(rig.podcastSettings.of(podcast.feedUrl).speed, isNull);
        expect(rig.settings.speedCalls, isEmpty);
        // The sheet now edits the global speed.
        expect(find.text(l10n.playerSpeedUseDefault), findsNothing);
        expect(find.text('1.2×'), findsWidgets);
      });

      testWidgets('another podcast playing edits the global speed', (
        tester,
      ) async {
        final rig = await openPlayer(tester, podcastInitial: own);
        final other = podcastOf('Other', episodes: [episodeOf('Ep')]);
        rig.player.emit(
          PlaybackState(
            podcast: other,
            episode: other.episodes.single,
            playing: true,
            duration: const Duration(minutes: 5),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip(l10n.playerSpeed));
        await tester.pumpAndSettle();
        expect(find.text(l10n.playerSpeedUseDefault), findsNothing);
        await tester.tap(find.widgetWithText(ChoiceChip, '1.5×'));
        await tester.pumpAndSettle();
        expect(rig.settings.speedCalls, [1.5]);
        expect(rig.podcastSettings.speedCalls, isEmpty);
      });
    });

    group('while the podcast setting is still loading', () {
      testWidgets('the write controls are disabled and write nothing', (
        tester,
      ) async {
        final repo = _GatedPodcastSettings();
        final rig = await openPlayer(tester, podcastRepository: repo);
        await tester.tap(find.byTooltip(l10n.playerSpeed));
        await tester.pump();
        await tester.pump();
        final slider = tester.widget<Slider>(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Slider),
          ),
        );
        expect(slider.onChanged, isNull);
        expect(slider.onChangeEnd, isNull);
        for (final preset in ['0.8×', '1.0×', '1.2×', '1.5×', '2.0×']) {
          expect(
            tester
                .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, preset))
                .onSelected,
            isNull,
            reason: preset,
          );
        }
        await tester.tap(
          find.widgetWithText(ChoiceChip, '2.0×'),
          warnIfMissed: false,
        );
        await tester.pump();
        expect(rig.settings.speedCalls, isEmpty);
        expect(repo.speedCalls, isEmpty);

        repo.release();
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ChoiceChip, '2.0×'));
        await tester.pumpAndSettle();
        expect(rig.settings.speedCalls, [2.0], reason: 'loaded, no override');
      });
    });

    testWidgets('a slider edit stays bound to the scope it started with', (
      tester,
    ) async {
      final rig = await openPlayer(
        tester,
        podcastInitial: const PodcastPlaybackSettings(speed: 1.8),
      );
      await tester.tap(find.byTooltip(l10n.playerSpeed));
      await tester.pumpAndSettle();
      final finder = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Slider),
      );
      final gesture = await tester.startGesture(tester.getCenter(finder));
      await gesture.moveBy(const Offset(30, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(30, 0));
      await tester.pump();
      // The override is cleared (e.g. by a sync) in the middle of the drag.
      rig.podcastSettings.seed(
        podcast.feedUrl,
        const PodcastPlaybackSettings(),
      );
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(rig.settings.speedCalls, isEmpty, reason: 'not the global one');
      expect(rig.podcastSettings.speedCalls, hasLength(1));
      expect(rig.podcastSettings.speedCalls.single.$1, podcast.feedUrl);
    });

    testWidgets('a drag commits when the next podcast scope is loading', (
      tester,
    ) async {
      final repo = _OtherGatedPodcastSettings();
      final rig = await openPlayer(
        tester,
        podcastRepository: repo,
        podcastInitial: const PodcastPlaybackSettings(speed: 1.8),
      );
      await tester.tap(find.byTooltip(l10n.playerSpeed));
      await tester.pumpAndSettle();
      final slider = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Slider),
      );
      final drag = await tester.startGesture(tester.getCenter(slider));
      await drag.moveBy(const Offset(60, 0));
      await tester.pump();
      await drag.moveBy(const Offset(30, 0));
      await tester.pump();

      final other = podcastOf('Other', episodes: [episodeOf('Next')]);
      rig.player.emit(
        PlaybackState(
          podcast: other,
          episode: other.episodes.single,
          playing: true,
        ),
      );
      await tester.pump();
      await drag.up();
      await tester.pump();
      repo.release();
      await tester.pumpAndSettle();

      expect(repo.speedCalls.map((call) => call.$1), [podcast.feedUrl]);
      expect(rig.settings.speedCalls, isEmpty);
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

/// Its settings stream emits only after [release]: the podcast setting is
/// still loading until then.
class _GatedPodcastSettings extends FakePodcastPlaybackSettingsRepository {
  final _gate = Completer<void>();

  void release() => _gate.complete();

  @override
  Stream<PodcastPlaybackSettings> watch(Uri feedUrl) async* {
    await _gate.future;
    yield* super.watch(feedUrl);
  }
}

class _OtherGatedPodcastSettings extends _GatedPodcastSettings {
  @override
  Stream<PodcastPlaybackSettings> watch(Uri feedUrl) =>
      feedUrl == podcast.feedUrl
      ? Stream.value(const PodcastPlaybackSettings(speed: 1.8))
      : super.watch(feedUrl);
}
