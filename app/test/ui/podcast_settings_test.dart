import 'package:blackholecast/domain/playback_effects.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_playback_settings_repository.dart';
import '../support/fake_podcast_playback_settings_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

AppLocalizations l(String locale) => lookupAppLocalizations(Locale(locale));

final alpha = podcastOf('Alpha');

/// The Playback section of the podcast settings screen (S10, S6).
void main() {
  final en = l('en');

  Future<FakePodcastPlaybackSettingsRepository> open(
    WidgetTester tester, {
    String locale = 'en',
    PodcastPlaybackSettings? initial,
    PlaybackSettings global = const PlaybackSettings(),
  }) async {
    final repo = FakePodcastPlaybackSettingsRepository();
    if (initial != null) repo.seed(alpha.feedUrl, initial);
    await pumpApp(
      tester,
      FakePodcastRepository([alpha]),
      locale: locale,
      podcastPlayback: repo,
      settings: FakePlaybackSettingsRepository(global),
    );
    await tester.tap(libraryPodcast('Alpha'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l(locale).moreOptions));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l(locale).podcastMenuSettings));
    await tester.pumpAndSettle();
    return repo;
  }

  Finder customSpeed(AppLocalizations t) =>
      find.widgetWithText(SwitchListTile, t.podcastCustomSpeed);
  Finder slider() => find.byType(Slider);

  Future<void> reveal(WidgetTester tester, Finder f) => tester
      .scrollUntilVisible(f, 100, scrollable: find.byType(Scrollable).first);

  group('the screen', () {
    testWidgets('the menu entry is "Podcast settings" and opens Playback '
        'then Downloads', (tester) async {
      await pumpApp(tester, FakePodcastRepository([alpha]));
      await tester.tap(libraryPodcast('Alpha'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(en.moreOptions));
      await tester.pumpAndSettle();
      expect(en.podcastMenuSettings, 'Podcast settings');
      expect(find.text('Download settings'), findsNothing);
      await tester.tap(find.text('Podcast settings'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Podcast settings'), findsOneWidget);
      final playback = tester.getTopLeft(find.text(en.podcastSettingsPlayback));
      final speed = tester.getTopLeft(customSpeed(en));
      final downloads = tester.getTopLeft(
        find.text(en.podcastSettingsDownloads),
      );
      expect(playback.dy, lessThan(speed.dy));
      expect(speed.dy, lessThan(downloads.dy));
      await reveal(tester, find.text(en.podcastAutoDownload));
      expect(find.text(en.podcastAutoDownload), findsOneWidget);
    });

    testWidgets('defaults: custom speed off, skips Off', (tester) async {
      await open(tester);
      expect(tester.widget<SwitchListTile>(customSpeed(en)).value, isFalse);
      expect(tester.widget<Slider>(slider()).onChanged, isNull);
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, en.podcastSkipIntro),
          matching: find.text('Off'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, en.podcastSkipOutro),
          matching: find.text('Off'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('shows the stored values', (tester) async {
      await open(
        tester,
        initial: const PodcastPlaybackSettings(
          speed: 1.7,
          skipIntroSeconds: 30,
          skipOutroSeconds: 1 * 5,
        ),
      );
      expect(tester.widget<SwitchListTile>(customSpeed(en)).value, isTrue);
      expect(find.text('1.7×'), findsOneWidget);
      expect(tester.widget<Slider>(slider()).value, 1.7);
      expect(find.text('30 seconds'), findsOneWidget);
      expect(find.text('5 seconds'), findsOneWidget);
    });
  });

  group('custom speed', () {
    testWidgets('turning it on starts from the global speed', (tester) async {
      final repo = await open(
        tester,
        global: const PlaybackSettings(speed: 1.5),
      );
      await tester.tap(customSpeed(en));
      await tester.pumpAndSettle();
      expect(repo.speedCalls, [(alpha.feedUrl, 1.5)]);
      expect(tester.widget<SwitchListTile>(customSpeed(en)).value, isTrue);
    });

    testWidgets('turning it off clears the podcast speed', (tester) async {
      final repo = await open(
        tester,
        initial: const PodcastPlaybackSettings(speed: 2.0),
      );
      await tester.tap(customSpeed(en));
      await tester.pumpAndSettle();
      expect(repo.speedCalls, [(alpha.feedUrl, null)]);
      expect(tester.widget<SwitchListTile>(customSpeed(en)).value, isFalse);
    });

    testWidgets('the selector spans 0.5x to 3.0x in 0.1 steps and stores '
        'when the drag ends', (tester) async {
      final repo = await open(
        tester,
        initial: const PodcastPlaybackSettings(speed: 1.0),
      );
      final s = tester.widget<Slider>(slider());
      expect((s.min, s.max, s.divisions), (0.5, 3.0, 25));
      await tester.drag(slider(), const Offset(2000, 0));
      await tester.pumpAndSettle();
      expect(repo.speedCalls, [(alpha.feedUrl, 3.0)]);
      expect(find.text('3.0×'), findsOneWidget);
      await tester.drag(slider(), const Offset(-4000, 0));
      await tester.pumpAndSettle();
      expect(repo.speedCalls.last, (alpha.feedUrl, 0.5));
    });

    testWidgets('does not touch the global speed', (tester) async {
      final global = FakePlaybackSettingsRepository();
      final repo = FakePodcastPlaybackSettingsRepository();
      await pumpApp(
        tester,
        FakePodcastRepository([alpha]),
        podcastPlayback: repo,
        settings: global,
      );
      await tester.tap(libraryPodcast('Alpha'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(en.moreOptions));
      await tester.pumpAndSettle();
      await tester.tap(find.text(en.podcastMenuSettings));
      await tester.pumpAndSettle();
      await tester.tap(customSpeed(en));
      await tester.pumpAndSettle();
      expect(global.speedCalls, isEmpty);
    });
  });

  group('skip intro and outro', () {
    for (final (name, title) in [
      ('intro', en.podcastSkipIntro),
      ('outro', en.podcastSkipOutro),
    ]) {
      testWidgets('the $name dialog offers Off and 5 to 180 in steps of 5', (
        tester,
      ) async {
        await open(tester);
        await tester.tap(find.widgetWithText(ListTile, title));
        await tester.pumpAndSettle();
        final options = find.descendant(
          of: find.byType(SimpleDialog),
          matching: find.byType(SimpleDialogOption),
        );
        // The list is lazy: count by scrolling to the last option.
        expect(
          find.descendant(of: options.first, matching: find.text('Off')),
          findsOneWidget,
        );
        await tester.dragUntilVisible(
          find.text('180 seconds'),
          find.byType(SimpleDialog),
          const Offset(0, -300),
        );
        expect(find.text('180 seconds'), findsOneWidget);
        expect(skipSecondsOptions, [for (var s = 0; s <= 180; s += 5) s]);
      });
    }

    testWidgets('picking an intro stores it', (tester) async {
      final repo = await open(tester);
      await tester.tap(find.widgetWithText(ListTile, en.podcastSkipIntro));
      await tester.pumpAndSettle();
      await tester.tap(find.text('30 seconds'));
      await tester.pumpAndSettle();
      expect(repo.skipIntroCalls, [(alpha.feedUrl, 30)]);
      expect(find.text('30 seconds'), findsOneWidget);
    });

    testWidgets('picking an outro stores it', (tester) async {
      final repo = await open(tester);
      await tester.tap(find.widgetWithText(ListTile, en.podcastSkipOutro));
      await tester.pumpAndSettle();
      await tester.tap(find.text('10 seconds'));
      await tester.pumpAndSettle();
      expect(repo.skipOutroCalls, [(alpha.feedUrl, 10)]);
    });

    testWidgets('Off stores 0', (tester) async {
      final repo = await open(
        tester,
        initial: const PodcastPlaybackSettings(skipIntroSeconds: 45),
      );
      await tester.tap(find.widgetWithText(ListTile, en.podcastSkipIntro));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(SimpleDialog),
          matching: find.text('Off'),
        ),
      );
      await tester.pumpAndSettle();
      expect(repo.skipIntroCalls, [(alpha.feedUrl, 0)]);
    });

    testWidgets('dismissing the dialog stores nothing', (tester) async {
      final repo = await open(tester);
      await tester.tap(find.widgetWithText(ListTile, en.podcastSkipIntro));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(repo.skipIntroCalls, isEmpty);
    });

    testWidgets('explains that the intro is skipped only at the start', (
      tester,
    ) async {
      await open(tester);
      await reveal(tester, find.text(en.podcastSkipNote));
      expect(find.text(en.podcastSkipNote), findsOneWidget);
    });
  });

  group('audio effects (S2, S3)', () {
    Finder trimTile() => find.widgetWithText(ListTile, en.settingsTrimSilences);
    Finder boostTile() => find.widgetWithText(ListTile, en.settingsVoiceBoost);
    Finder option(String label) => find.descendant(
      of: find.byType(SimpleDialog),
      matching: find.text(label),
    );

    testWidgets('trim and boost follow the general settings by default', (
      tester,
    ) async {
      await open(tester);
      await reveal(tester, trimTile());
      expect(
        find.descendant(
          of: trimTile(),
          matching: find.text('Follow general settings'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: boostTile(),
          matching: find.text('Follow general settings'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the tiles show the podcast choice', (tester) async {
      await open(
        tester,
        initial: const PodcastPlaybackSettings(
          trimLevel: TrimLevel.medium,
          voiceBoost: false,
        ),
      );
      await reveal(tester, trimTile());
      expect(
        find.descendant(of: trimTile(), matching: find.text('Medium')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: boostTile(), matching: find.text('Off')),
        findsOneWidget,
      );
    });

    testWidgets('the trim dialog offers five choices and stores the pick', (
      tester,
    ) async {
      final repo = await open(tester);
      await reveal(tester, trimTile());
      await tester.tap(trimTile());
      await tester.pumpAndSettle();
      for (final label in [
        'Follow general settings',
        'Off',
        'Light',
        'Medium',
        'Strong',
      ]) {
        expect(option(label), findsOneWidget, reason: label);
      }
      await tester.tap(option('Strong'));
      await tester.pumpAndSettle();
      expect(repo.trimCalls, [(alpha.feedUrl, TrimLevel.strong)]);
      expect(repo.of(alpha.feedUrl).trimLevel, TrimLevel.strong);
    });

    testWidgets('Follow general stores null and off stores off', (
      tester,
    ) async {
      final repo = await open(
        tester,
        initial: const PodcastPlaybackSettings(trimLevel: TrimLevel.light),
      );
      await reveal(tester, trimTile());
      await tester.tap(trimTile());
      await tester.pumpAndSettle();
      await tester.tap(option('Follow general settings'));
      await tester.pumpAndSettle();
      await tester.tap(trimTile());
      await tester.pumpAndSettle();
      await tester.tap(option('Off'));
      await tester.pumpAndSettle();
      expect(repo.trimCalls, [
        (alpha.feedUrl, null),
        (alpha.feedUrl, TrimLevel.off),
      ]);
    });

    testWidgets('the boost dialog offers three choices and stores the pick', (
      tester,
    ) async {
      final repo = await open(tester);
      await reveal(tester, boostTile());
      await tester.tap(boostTile());
      await tester.pumpAndSettle();
      for (final label in ['Follow general settings', 'On', 'Off']) {
        expect(option(label), findsOneWidget, reason: label);
      }
      await tester.tap(option('On'));
      await tester.pumpAndSettle();
      await tester.tap(boostTile());
      await tester.pumpAndSettle();
      await tester.tap(option('Follow general settings'));
      await tester.pumpAndSettle();
      expect(repo.boostCalls, [(alpha.feedUrl, true), (alpha.feedUrl, null)]);
    });

    testWidgets('dismissing a dialog stores nothing', (tester) async {
      final repo = await open(tester);
      await reveal(tester, trimTile());
      await tester.tap(trimTile());
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(repo.trimCalls, isEmpty);
      expect(repo.boostCalls, isEmpty);
    });

    testWidgets('speed and skips are not touched', (tester) async {
      final repo = await open(
        tester,
        initial: const PodcastPlaybackSettings(
          speed: 1.5,
          skipIntroSeconds: 30,
        ),
      );
      await reveal(tester, trimTile());
      await tester.tap(trimTile());
      await tester.pumpAndSettle();
      await tester.tap(option('Light'));
      await tester.pumpAndSettle();
      final now = repo.of(alpha.feedUrl);
      expect([now.speed, now.skipIntroSeconds], [1.5, 30]);
      expect(repo.speedCalls, isEmpty);
    });

    for (final locale in ['es', 'ca']) {
      testWidgets('$locale: the choices are translated', (tester) async {
        await open(tester, locale: locale);
        final t = l(locale);
        await reveal(tester, find.text(t.settingsTrimSilences));
        expect(find.text(t.podcastEffectFollowGeneral), findsWidgets);
        expect(
          t.podcastEffectFollowGeneral,
          isNot(en.podcastEffectFollowGeneral),
        );
        expect(t.podcastEffectOn, isNot(en.podcastEffectOn));
        expect(t.podcastEffectsNote, isNot(en.podcastEffectsNote));
      });
    }
  });

  group('strings', () {
    test('seconds are ICU plurals with Off for 0', () {
      expect(en.podcastSkipSeconds(0), 'Off');
      expect(en.podcastSkipSeconds(1), '1 second');
      expect(en.podcastSkipSeconds(5), '5 seconds');
      for (final locale in ['es', 'ca']) {
        final t = l(locale);
        expect(t.podcastSkipSeconds(0), isNot(en.podcastSkipSeconds(0)));
        expect(t.podcastSkipSeconds(1), isNot(t.podcastSkipSeconds(5)));
        expect(t.podcastSkipSeconds(5), contains('5'));
      }
    });

    for (final locale in ['es', 'ca']) {
      testWidgets('$locale: the screen is translated', (tester) async {
        await open(tester, locale: locale);
        final t = l(locale);
        expect(find.text(t.podcastSettingsPlayback), findsOneWidget);
        expect(find.text(t.podcastSettingsDownloads), findsOneWidget);
        expect(customSpeed(t), findsOneWidget);
        expect(t.podcastCustomSpeed, isNot(en.podcastCustomSpeed));
        expect(t.podcastMenuSettings, isNot(en.podcastMenuSettings));
        expect(find.text(t.podcastSkipIntro), findsOneWidget);
        expect(find.text(t.podcastSkipOutro), findsOneWidget);
        expect(t.playerSpeedUseDefault, isNot(en.playerSpeedUseDefault));
        expect(t.playerSpeedPodcast, isNot(en.playerSpeedPodcast));
      });
    }
  });

  group('layout', () {
    for (final locale in ['en', 'es', 'ca']) {
      testWidgets('$locale: fits a 320-point-wide screen', (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await open(
          tester,
          locale: locale,
          initial: const PodcastPlaybackSettings(
            speed: 1.5,
            skipIntroSeconds: 180,
            skipOutroSeconds: 180,
          ),
        );
        expect(tester.takeException(), isNull);
        await tester.tap(
          find.widgetWithText(ListTile, l(locale).podcastSkipIntro),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  });
}
