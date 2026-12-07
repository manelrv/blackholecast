import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/playback_effects.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_playback_settings_repository.dart';
import '../support/fake_podcast_playback_settings_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

AppLocalizations l(String locale) => lookupAppLocalizations(Locale(locale));

/// Skip sponsor chapters in the UI (D23, S2): the podcast settings switch,
/// the player's effects sheet and chip, and the "Sponsor skipped" SnackBar.
void main() {
  final en = l('en');
  final podcast = podcastOf(
    'Alpha',
    episodes: [episodeOf('Pilot', duration: const Duration(minutes: 10))],
  );
  final episode = podcast.episodes.single;
  final chip = find.byKey(const ValueKey('player-effects-chip'));

  late FakePodcastPlaybackSettingsRepository settings;
  late FakeEpisodePlayer player;

  Future<void> openSettings(
    WidgetTester tester, {
    String locale = 'en',
    PodcastPlaybackSettings? initial,
  }) async {
    settings = FakePodcastPlaybackSettingsRepository();
    if (initial != null) settings.seed(podcast.feedUrl, initial);
    await pumpApp(
      tester,
      FakePodcastRepository([podcast]),
      locale: locale,
      podcastPlayback: settings,
      settings: FakePlaybackSettingsRepository(),
    );
    await tester.tap(libraryPodcast('Alpha'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('podcast-settings')));
    await tester.pumpAndSettle();
  }

  Future<void> openPlayer(
    WidgetTester tester, {
    PodcastPlaybackSettings? own,
    PlaybackEffects global = PlaybackEffects.none,
    bool applied = true,
    String locale = 'en',
  }) async {
    settings = FakePodcastPlaybackSettingsRepository();
    if (own != null) settings.seed(podcast.feedUrl, own);
    player = FakeEpisodePlayer();
    await pumpApp(
      tester,
      FakePodcastRepository([podcast]),
      locale: locale,
      player: player,
      podcastPlayback: settings,
      overrides: [
        playbackEffectsStoreProvider.overrideWithValue(
          InMemoryPlaybackEffects(global),
        ),
      ],
    );
    await tester.tap(libraryPodcast('Alpha'));
    await tester.pumpAndSettle();
    player.emit(
      PlaybackState(
        podcast: podcast,
        episode: episode,
        playing: true,
        duration: episode.duration,
        effectsApplied: applied,
        loadId: 1,
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Lets a SnackBar slide in (it needs several frames).
  Future<void> showFrames(WidgetTester tester) async {
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Finder sponsorSwitch(AppLocalizations t) =>
      find.widgetWithText(SwitchListTile, t.skipSponsorChaptersTitle);

  group('podcast settings', () {
    testWidgets('the switch is off by default and saves the choice', (
      tester,
    ) async {
      await openSettings(tester);
      await tester.scrollUntilVisible(
        sponsorSwitch(en),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.widget<SwitchListTile>(sponsorSwitch(en)).value, isFalse);
      await tester.tap(sponsorSwitch(en));
      await tester.pumpAndSettle();
      expect(settings.sponsorCalls, [(podcast.feedUrl, true)]);
      expect(tester.widget<SwitchListTile>(sponsorSwitch(en)).value, isTrue);
      await tester.tap(sponsorSwitch(en));
      await tester.pumpAndSettle();
      expect(settings.sponsorCalls.last, (podcast.feedUrl, false));
    });

    testWidgets('a synced on shows on', (tester) async {
      await openSettings(
        tester,
        initial: const PodcastPlaybackSettings(skipSponsorChapters: true),
      );
      await tester.scrollUntilVisible(
        sponsorSwitch(en),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.widget<SwitchListTile>(sponsorSwitch(en)).value, isTrue);
    });

    for (final locale in ['es', 'ca']) {
      testWidgets('the label is translated ($locale)', (tester) async {
        await openSettings(tester, locale: locale);
        final t = l(locale);
        expect(t.skipSponsorChaptersTitle, isNot(en.skipSponsorChaptersTitle));
        await tester.scrollUntilVisible(
          sponsorSwitch(t),
          100,
          scrollable: find.byType(Scrollable).first,
        );
        expect(sponsorSwitch(t), findsOneWidget);
      });
    }
  });

  group('player effects chip and sheet', () {
    testWidgets('no effects and no sponsor skipping: the plain label', (
      tester,
    ) async {
      await openPlayer(tester);
      await tester.tap(find.byType(MiniPlayer));
      await tester.pumpAndSettle();
      final en = lookupAppLocalizations(const Locale('en'));
      expect(
        find.descendant(of: chip, matching: find.text(en.playerEffectsTitle)),
        findsOneWidget,
      );
    });

    testWidgets('sponsor skipping on shows in the chip, alone or with the '
        'effects', (tester) async {
      await openPlayer(
        tester,
        own: const PodcastPlaybackSettings(skipSponsorChapters: true),
        applied: false,
      );
      await tester.tap(find.byType(MiniPlayer));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: chip, matching: find.text('Skipping sponsors')),
        findsOneWidget,
      );
      player.emit(player.state.copyWith(effectsApplied: true));
      await settings.setVoiceBoost(podcast.feedUrl, true);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: chip,
          matching: find.text('Voice boost · Skipping sponsors'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the sheet has the same switch for the playing podcast', (
      tester,
    ) async {
      await openPlayer(
        tester,
        own: const PodcastPlaybackSettings(skipSponsorChapters: true),
      );
      await tester.tap(find.byType(MiniPlayer));
      await tester.pumpAndSettle();
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(sponsorSwitch(en)).value, isTrue);
      await tester.tap(sponsorSwitch(en));
      await tester.pumpAndSettle();
      expect(settings.sponsorCalls, [(podcast.feedUrl, false)]);
      expect(settings.of(podcast.feedUrl).skipsSponsors, isFalse);
    });
  });

  group('the "Sponsor skipped" SnackBar', () {
    SponsorSkip skip(int serial) => SponsorSkip(
      start: const Duration(seconds: 60),
      end: const Duration(seconds: 120),
      serial: serial,
    );

    testWidgets('shows on a jump with Undo, which seeks back to the chapter '
        'start', (tester) async {
      await openPlayer(tester);
      expect(find.text('Sponsor skipped'), findsNothing);
      player.emit(
        player.state.copyWith(
          position: const Duration(seconds: 120),
          sponsorSkip: skip(1),
        ),
      );
      await showFrames(tester);
      expect(find.text('Sponsor skipped'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(player.seekCalls, [const Duration(seconds: 60)]);
      expect(find.text('Sponsor skipped'), findsNothing);
    });

    testWidgets('each jump shows once; the same one again does not', (
      tester,
    ) async {
      await openPlayer(tester);
      player.emit(player.state.copyWith(sponsorSkip: skip(1)));
      await showFrames(tester);
      expect(find.text('Sponsor skipped'), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      expect(find.text('Sponsor skipped'), findsNothing, reason: 'timed out');
      player.emit(player.state.copyWith(position: const Duration(minutes: 3)));
      await tester.pump();
      expect(find.text('Sponsor skipped'), findsNothing);
      player.emit(player.state.copyWith(sponsorSkip: skip(2)));
      await showFrames(tester);
      expect(find.text('Sponsor skipped'), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
    });

    testWidgets('a jump that ended the episode shows the notice without Undo', (
      tester,
    ) async {
      await openPlayer(tester);
      player.emit(
        player.state.copyWith(
          completed: true,
          playing: false,
          sponsorSkip: const SponsorSkip(
            start: Duration(seconds: 60),
            end: Duration(seconds: 120),
            serial: 1,
            undoable: false,
          ),
        ),
      );
      await showFrames(tester);
      expect(find.text('Sponsor skipped'), findsOneWidget);
      expect(find.text('Undo'), findsNothing);
      expect(player.seekCalls, isEmpty);
    });

    testWidgets('Undo does nothing once another episode is loaded', (
      tester,
    ) async {
      await openPlayer(tester);
      player.emit(player.state.copyWith(sponsorSkip: skip(1)));
      await showFrames(tester);
      player.emit(
        PlaybackState(
          podcast: podcast,
          episode: episode,
          playing: true,
          loadId: 2,
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(player.seekCalls, isEmpty);
    });

    for (final locale in ['es', 'ca']) {
      testWidgets('is translated ($locale)', (tester) async {
        await openPlayer(tester, locale: locale);
        player.emit(player.state.copyWith(sponsorSkip: skip(1)));
        await showFrames(tester);
        final t = l(locale);
        expect(find.text(t.playerSponsorSkipped), findsOneWidget);
        expect(find.text(t.playerSponsorUndo), findsOneWidget);
        expect(t.playerSponsorSkipped, isNot('Sponsor skipped'));
        await tester.pump(const Duration(seconds: 7));
        await tester.pumpAndSettle();
      });
    }
  });
}
