import 'package:blackholecast/app/app_info.dart';
import 'package:blackholecast/domain/episode_list.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/settings/account_screen.dart';
import 'package:blackholecast/ui/settings/settings_screen.dart'
    show SettingsSection;
import 'package:blackholecast/ui/theme/bhc_colors.dart';
import 'package:blackholecast/ui/widgets/group_label.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_playback_settings_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

Future<FakePlaybackSettingsRepository> openSettings(
  WidgetTester tester, {
  PlaybackSettings initial = const PlaybackSettings(),
  String locale = 'en',
  // The section to open from the list; null stays on the list.
  SettingsSection? section = SettingsSection.playback,
}) async {
  final settings = FakePlaybackSettingsRepository(initial);
  await pumpApp(
    tester,
    FakePodcastRepository(),
    settings: settings,
    locale: locale,
  );
  final title = lookupAppLocalizations(Locale(locale)).settingsTitle;
  if (section == null) {
    await openYouEntry(tester, title);
  } else {
    await openSettingsSection(tester, title, section);
  }
  return settings;
}

void main() {
  testWidgets('the You tab has a settings entry that opens the settings', (
    tester,
  ) async {
    await pumpApp(tester, FakePodcastRepository());
    await openTab(tester, ShellTab.you);
    expect(find.byIcon(Icons.settings), findsOneWidget);
    await openYouEntry(tester, l10n.settingsTitle);
    expect(find.byKey(const ValueKey('settings-title')), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('you-title')), findsOneWidget);
  });

  testWidgets('shows the Playback section with the defaults', (tester) async {
    await openSettings(tester);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('settings-section-title')))
          .data,
      l10n.settingsSectionPlayback,
    );
    expect(
      find.widgetWithText(ListTile, l10n.settingsDefaultSpeed),
      findsOneWidget,
    );
    expect(find.text('1.0×'), findsOneWidget);
    expect(find.text('15 seconds'), findsOneWidget);
    // Skip forward and the sleep timer fade both default to 30.
    expect(find.text('30 seconds'), findsNWidgets(2));
  });

  testWidgets('shows the stored values', (tester) async {
    await openSettings(
      tester,
      initial: const PlaybackSettings(speed: 1.5, skipBack: 5, skipForward: 90),
    );
    expect(find.text('1.5×'), findsOneWidget);
    expect(find.text('5 seconds'), findsOneWidget);
    expect(find.text('90 seconds'), findsOneWidget);
  });

  testWidgets('skip back offers 5/10/15/30/45/60 and stores the choice', (
    tester,
  ) async {
    final settings = await openSettings(tester);
    await tester.tap(find.widgetWithText(ListTile, l10n.settingsSkipBack));
    await tester.pumpAndSettle();
    for (final s in skipBackOptions) {
      expect(find.text(l10n.durationSeconds(s)), findsWidgets);
    }
    expect(find.text('90 seconds'), findsNothing);

    await tester.tap(find.text('45 seconds'));
    await tester.pumpAndSettle();
    expect(settings.skipBackCalls, [45]);
    expect(settings.current.skipBack, 45);
    expect(find.text('45 seconds'), findsOneWidget);
  });

  testWidgets('skip forward offers 10/15/30/45/60/90 and stores the choice', (
    tester,
  ) async {
    final settings = await openSettings(tester);
    await tester.tap(find.widgetWithText(ListTile, l10n.settingsSkipForward));
    await tester.pumpAndSettle();
    for (final s in skipForwardOptions) {
      expect(find.text(l10n.durationSeconds(s)), findsWidgets);
    }
    expect(find.text('5 seconds'), findsNothing);

    await tester.tap(find.text('90 seconds'));
    await tester.pumpAndSettle();
    expect(settings.skipForwardCalls, [90]);
    expect(find.text('90 seconds'), findsOneWidget);
  });

  testWidgets('default speed opens the speed sheet and stores the choice', (
    tester,
  ) async {
    final settings = await openSettings(tester);
    await tester.tap(find.widgetWithText(ListTile, l10n.settingsDefaultSpeed));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '2.0×'));
    await tester.pumpAndSettle();
    expect(settings.speedCalls, [2.0]);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('2.0×'), findsOneWidget);
  });

  testWidgets('is localized (es)', (tester) async {
    await openSettings(tester, locale: 'es');
    final es = lookupAppLocalizations(const Locale('es'));
    expect(find.text(es.settingsSectionPlayback), findsOneWidget);
    expect(find.text(es.settingsSkipBack), findsOneWidget);
    expect(find.text('15 segundos'), findsOneWidget);
    expect(find.text('1,0×'), findsOneWidget);
  });

  group('queue settings', () {
    testWidgets('autoplay is a switch, on by default', (tester) async {
      await openSettings(tester);
      final tile = find.widgetWithText(
        SwitchListTile,
        l10n.settingsAutoplayQueue,
      );
      expect(tile, findsOneWidget);
      expect(tester.widget<SwitchListTile>(tile).value, isTrue);
      expect(find.text(l10n.settingsAutoplayQueueHint), findsOneWidget);
    });

    testWidgets('toggling autoplay stores the choice', (tester) async {
      final settings = await openSettings(tester);
      await tester.tap(
        find.widgetWithText(SwitchListTile, l10n.settingsAutoplayQueue),
      );
      await tester.pumpAndSettle();
      expect(settings.autoplayCalls, [false]);
      expect(settings.current.autoplayQueue, isFalse);
      expect(
        tester
            .widget<SwitchListTile>(
              find.widgetWithText(SwitchListTile, l10n.settingsAutoplayQueue),
            )
            .value,
        isFalse,
      );
      await tester.tap(
        find.widgetWithText(SwitchListTile, l10n.settingsAutoplayQueue),
      );
      await tester.pumpAndSettle();
      expect(settings.autoplayCalls, [false, true]);
    });

    testWidgets('shows a stored autoplay off', (tester) async {
      await openSettings(
        tester,
        initial: const PlaybackSettings(autoplayQueue: false),
      );
      expect(
        tester
            .widget<SwitchListTile>(
              find.widgetWithText(SwitchListTile, l10n.settingsAutoplayQueue),
            )
            .value,
        isFalse,
      );
    });

    testWidgets('continue with the podcast is a switch, on by default', (
      tester,
    ) async {
      await openSettings(tester);
      final tile = find.widgetWithText(
        SwitchListTile,
        l10n.settingsContinueWithPodcast,
      );
      expect(tile, findsOneWidget);
      expect(tester.widget<SwitchListTile>(tile).value, isTrue);
      expect(find.text(l10n.settingsContinueWithPodcastHint), findsOneWidget);
    });

    testWidgets('toggling continue with the podcast stores the choice', (
      tester,
    ) async {
      final settings = await openSettings(tester);
      final tile = find.widgetWithText(
        SwitchListTile,
        l10n.settingsContinueWithPodcast,
      );
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(settings.continueWithPodcastCalls, [false]);
      expect(settings.current.continueWithPodcast, isFalse);
      expect(tester.widget<SwitchListTile>(tile).value, isFalse);
      expect(settings.current.autoplayQueue, isTrue);
    });

    testWidgets('shows a stored continue with the podcast off', (tester) async {
      await openSettings(
        tester,
        initial: const PlaybackSettings(continueWithPodcast: false),
      );
      expect(
        tester
            .widget<SwitchListTile>(
              find.widgetWithText(
                SwitchListTile,
                l10n.settingsContinueWithPodcast,
              ),
            )
            .value,
        isFalse,
      );
    });

    testWidgets('headset buttons show Skip seconds by default', (tester) async {
      await openSettings(tester);
      expect(
        find.widgetWithText(ListTile, l10n.settingsHeadsetButtons),
        findsOneWidget,
      );
      expect(find.text(l10n.headsetButtonsSkip), findsOneWidget);
    });

    testWidgets('headset buttons offer both modes and store the choice', (
      tester,
    ) async {
      final settings = await openSettings(tester);
      await tester.ensureVisible(find.text(l10n.settingsHeadsetButtons));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.settingsHeadsetButtons));
      await tester.pumpAndSettle();
      expect(find.text(l10n.headsetButtonsSkip), findsNWidgets(2));
      expect(find.text(l10n.headsetButtonsEpisode), findsOneWidget);
      expect(find.byIcon(Icons.check), findsOneWidget);
      await tester.tap(find.text(l10n.headsetButtonsEpisode));
      await tester.pumpAndSettle();
      expect(settings.headsetButtonsCalls, [HeadsetButtonsMode.episode]);
      expect(find.text(l10n.headsetButtonsEpisode), findsOneWidget);
      expect(find.text(l10n.headsetButtonsSkip), findsNothing);
    });

    testWidgets('the sleep timer fade row shows 30 seconds by default', (
      tester,
    ) async {
      await openSettings(tester);
      await tester.ensureVisible(find.text(l10n.settingsSleepFade));
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, l10n.settingsSleepFade),
          matching: find.text(l10n.durationSeconds(30)),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the sleep timer fade offers Off, 10, 30 and 60 s and stores '
        'the choice', (tester) async {
      final settings = await openSettings(tester);
      await tester.ensureVisible(find.text(l10n.settingsSleepFade));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.settingsSleepFade));
      await tester.pumpAndSettle();
      Finder inDialog(String text) => find.descendant(
        of: find.byType(SimpleDialog),
        matching: find.text(text),
      );
      expect(inDialog(l10n.sleepFadeOff), findsOneWidget);
      expect(inDialog(l10n.durationSeconds(10)), findsOneWidget);
      expect(inDialog(l10n.durationSeconds(30)), findsOneWidget);
      expect(inDialog(l10n.durationSeconds(60)), findsOneWidget);
      expect(find.byIcon(Icons.check), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(SimpleDialog),
          matching: find.text(l10n.sleepFadeOff),
        ),
      );
      await tester.pumpAndSettle();
      expect(settings.sleepFadeCalls, [0]);
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, l10n.settingsSleepFade),
          matching: find.text(l10n.sleepFadeOff),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the default episode order row shows Newest first by default '
        'and offers the four orders (S4)', (tester) async {
      final settings = await openSettings(
        tester,
        section: SettingsSection.general,
      );
      await tester.ensureVisible(find.text(l10n.settingsDefaultEpisodeSort));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, l10n.settingsDefaultEpisodeSort),
          matching: find.text(l10n.sortNewestFirst),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text(l10n.settingsDefaultEpisodeSort));
      await tester.pumpAndSettle();
      for (final label in [
        l10n.sortOldestFirst,
        l10n.smartListSortLongest,
        l10n.smartListSortShortest,
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.text(l10n.sortNewestFirst), findsNWidgets(2));
      expect(find.byIcon(Icons.check), findsOneWidget);
      await tester.tap(find.text(l10n.smartListSortLongest));
      await tester.pumpAndSettle();
      expect(settings.defaultEpisodeSortCalls, [EpisodeSort.longest]);
      expect(settings.current.defaultEpisodeSort, EpisodeSort.longest);
      expect(find.text(l10n.smartListSortLongest), findsOneWidget);
    });

    testWidgets('dismissing the default episode order dialog stores nothing', (
      tester,
    ) async {
      final settings = await openSettings(
        tester,
        section: SettingsSection.general,
      );
      await tester.ensureVisible(find.text(l10n.settingsDefaultEpisodeSort));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.settingsDefaultEpisodeSort));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(settings.defaultEpisodeSortCalls, isEmpty);
    });

    test('the default episode order row is translated (es, ca)', () {
      for (final code in ['es', 'ca']) {
        final loc = lookupAppLocalizations(Locale(code));
        expect(
          loc.settingsDefaultEpisodeSort,
          isNot(l10n.settingsDefaultEpisodeSort),
          reason: code,
        );
      }
      expect(
        lookupAppLocalizations(const Locale('es')).settingsDefaultEpisodeSort,
        'Orden de episodios por defecto',
      );
    });

    testWidgets('dismissing the headset dialog stores nothing', (tester) async {
      final settings = await openSettings(tester);
      await tester.ensureVisible(find.text(l10n.settingsHeadsetButtons));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.settingsHeadsetButtons));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(settings.headsetButtonsCalls, isEmpty);
    });

    for (final locale in ['es', 'ca']) {
      testWidgets('$locale: texts are translated', (tester) async {
        final t = lookupAppLocalizations(Locale(locale));
        await openSettings(tester, locale: locale);
        expect(find.text(t.settingsAutoplayQueue), findsOneWidget);
        expect(find.text(t.settingsHeadsetButtons), findsOneWidget);
        expect(find.text(t.settingsContinueWithPodcast), findsOneWidget);
        expect(
          t.settingsContinueWithPodcast,
          isNot(l10n.settingsContinueWithPodcast),
        );
        expect(find.text(t.headsetButtonsSkip), findsOneWidget);
        expect(t.settingsAutoplayQueue, isNot(l10n.settingsAutoplayQueue));
      });
    }
  });

  group('download settings', () {
    Finder tile(String title) => find.widgetWithText(SwitchListTile, title);

    /// The settings list builds its rows lazily: scroll to the row.
    Future<void> reveal(WidgetTester tester, Finder finder) async {
      await tester.scrollUntilVisible(
        finder,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
    }

    testWidgets('mobile data is off by default, with its hint', (tester) async {
      await openSettings(tester, section: SettingsSection.downloads);
      await reveal(tester, tile(l10n.settingsAllowMobileData));
      expect(find.text(l10n.settingsDownloads), findsOneWidget);
      expect(
        tester.widget<SwitchListTile>(tile(l10n.settingsAllowMobileData)).value,
        isFalse,
      );
      expect(find.text(l10n.settingsAllowMobileDataHint), findsOneWidget);
    });

    testWidgets('the Downloads section has the mobile data and the '
        'delete-after-listening switches (the latter on by default, S12)', (
      tester,
    ) async {
      await openSettings(tester, section: SettingsSection.downloads);
      await reveal(tester, tile(l10n.settingsAllowMobileData));
      expect(find.byType(SwitchListTile), findsNWidgets(2));
      expect(
        tester
            .widget<SwitchListTile>(tile(l10n.settingsDeleteAfterListening))
            .value,
        isTrue,
      );
    });

    testWidgets('toggling mobile data stores the choice', (tester) async {
      final settings = await openSettings(
        tester,
        section: SettingsSection.downloads,
      );
      await reveal(tester, tile(l10n.settingsAllowMobileData));
      await tester.tap(tile(l10n.settingsAllowMobileData));
      await tester.pumpAndSettle();
      expect(settings.allowMobileDataCalls, [true]);
      expect(settings.current.allowMobileData, isTrue);
      expect(
        tester.widget<SwitchListTile>(tile(l10n.settingsAllowMobileData)).value,
        isTrue,
      );
    });

    testWidgets('the stored value shows', (tester) async {
      await openSettings(
        tester,
        initial: const PlaybackSettings(allowMobileData: true),
        section: SettingsSection.downloads,
      );
      await reveal(tester, tile(l10n.settingsAllowMobileData));
      expect(
        tester.widget<SwitchListTile>(tile(l10n.settingsAllowMobileData)).value,
        isTrue,
      );
    });

    for (final locale in ['es', 'ca']) {
      testWidgets('$locale: texts are translated', (tester) async {
        final t = lookupAppLocalizations(Locale(locale));
        await openSettings(
          tester,
          locale: locale,
          section: SettingsSection.downloads,
        );
        await reveal(tester, tile(t.settingsAllowMobileData));
        expect(find.text(t.settingsDownloads), findsOneWidget);
        expect(find.text(t.settingsAllowMobileDataHint), findsOneWidget);
        expect(t.settingsAllowMobileData, isNot(l10n.settingsAllowMobileData));
        expect(
          t.settingsAllowMobileDataHint,
          isNot(l10n.settingsAllowMobileDataHint),
        );
      });
    }

    testWidgets('fits a 320-point-wide screen', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await openSettings(tester, section: SettingsSection.downloads);
      await reveal(tester, tile(l10n.settingsAllowMobileData));
      expect(tester.takeException(), isNull);
    });
  });

  group('groups (S10)', () {
    Future<void> reveal(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
    }

    testWidgets('Settings has a display title and lists the sections in '
        'order, Subscriptions and data holding the OPML rows', (tester) async {
      await openSettings(tester, section: null);
      expect(find.byKey(const ValueKey('settings-title')), findsOneWidget);
      final titles = [
        l10n.settingsSectionGeneral,
        l10n.settingsSectionPlayback,
        l10n.settingsSectionDownloads,
        l10n.settingsSectionTranscription,
        l10n.settingsSectionNotifications,
        l10n.settingsSectionData,
        l10n.settingsSectionAccountAbout,
      ];
      final ys = [
        for (final title in titles)
          tester.getTopLeft(find.widgetWithText(ListTile, title)).dy,
      ];
      expect(ys, [...ys]..sort());
      expect(find.byKey(const ValueKey('settings-opml-import')), findsNothing);
      await tester.tap(find.widgetWithText(ListTile, l10n.settingsSectionData));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings-opml-import')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('settings-opml-export')),
        findsOneWidget,
      );
      double y(String t) => tester.getTopLeft(find.text(t).first).dy;
      expect(y(l10n.opmlImportAction), lessThan(y(l10n.settingsExportOpml)));
    });

    for (final locale in ['es', 'ca']) {
      testWidgets('$locale: section titles and About are translated', (
        tester,
      ) async {
        final t = lookupAppLocalizations(Locale(locale));
        await openSettings(tester, locale: locale, section: null);
        for (final title in [
          t.settingsSectionGeneral,
          t.settingsSectionPlayback,
          t.settingsSectionDownloads,
          t.settingsSectionTranscription,
          t.settingsSectionNotifications,
          t.settingsSectionData,
          t.settingsSectionAccountAbout,
        ]) {
          expect(find.widgetWithText(ListTile, title), findsOneWidget);
        }
        await tester.tap(
          find.widgetWithText(ListTile, t.settingsSectionAccountAbout),
        );
        await tester.pumpAndSettle();
        await reveal(tester, find.widgetWithText(GroupLabel, t.settingsAbout));
        expect(find.text(t.aboutVersion(appVersion, appBuild)), findsOneWidget);
        expect(
          t.aboutVersion(appVersion, appBuild),
          endsWith('$appVersion ($appBuild)'),
        );
        expect(find.text(t.aboutLicenses), findsOneWidget);
        expect(find.text(t.aboutPrivacy), findsOneWidget);
        expect(t.settingsAbout, isNot(l10n.settingsAbout));
        expect(t.aboutPrivacy, isNot(l10n.aboutPrivacy));
      });
    }

    testWidgets('About shows the version, the privacy line and opens the '
        'licenses page', (tester) async {
      await openSettings(tester, section: SettingsSection.accountAbout);
      await reveal(tester, find.text(l10n.aboutLicenses));
      expect(
        find.text(l10n.aboutVersion(appVersion, appBuild)),
        findsOneWidget,
      );
      expect(find.text(l10n.aboutPrivacy), findsOneWidget);
      await tester.tap(find.text(l10n.aboutLicenses));
      await tester.pumpAndSettle();
      expect(find.byType(LicensePage), findsOneWidget);
    });

    testWidgets('the Account row opens the account details', (tester) async {
      await openSettings(tester, section: SettingsSection.accountAbout);
      final row = find.widgetWithText(ListTile, l10n.settingsAccount);
      await reveal(tester, row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.byType(AccountScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings-section-title')),
        findsOneWidget,
      );
    });

    testWidgets('switches are in the text colour, never amber', (tester) async {
      await openSettings(tester);
      final context = tester.element(find.byType(SwitchListTile).first);
      final theme = Theme.of(context);
      final text = BhcColors.of(context).text;
      final on = theme.switchTheme.trackColor!.resolve({WidgetState.selected});
      expect(on, text);
      expect(on, isNot(theme.colorScheme.primary));
      final switches = tester.widgetList<Switch>(find.byType(Switch));
      for (final s in switches) {
        expect(s.activeThumbColor, isNull);
        expect(s.activeTrackColor, isNull);
      }
    });

    for (final locale in ['en', 'es', 'ca']) {
      testWidgets('$locale: fits a 320-point-wide screen', (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await openSettings(
          tester,
          locale: locale,
          section: SettingsSection.accountAbout,
        );
        await reveal(
          tester,
          find.text(lookupAppLocalizations(Locale(locale)).aboutPrivacy),
        );
        expect(tester.takeException(), isNull);
      });
    }
  });
}
