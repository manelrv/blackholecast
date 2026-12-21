import 'package:blackholecast/ui/settings/settings_screen.dart'
    show SettingsSection;
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast_download_settings.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_playback_settings_repository.dart';
import '../support/fake_podcast_download_settings_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

AppLocalizations l(String locale) => lookupAppLocalizations(Locale(locale));

final alpha = podcastOf('Alpha');

Future<FakePodcastDownloadSettingsRepository> openDownloadSettings(
  WidgetTester tester, {
  String locale = 'en',
  PodcastDownloadSettings? initial,
}) async {
  final repo = FakePodcastDownloadSettingsRepository();
  if (initial != null) repo.seed(alpha.feedUrl, initial);
  await pumpApp(
    tester,
    FakePodcastRepository([alpha]),
    locale: locale,
    downloadSettings: repo,
  );
  await tester.tap(libraryPodcast('Alpha'));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('podcast-settings')));
  await tester.pumpAndSettle();
  // The Downloads section follows Playback: bring it into view.
  await tester.scrollUntilVisible(
    find.text(l(locale).podcastAutoDownloadWifiNote),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  return repo;
}

void main() {
  final en = l('en');

  group('podcast download settings screen (S10)', () {
    testWidgets('opens from the podcast menu; auto-download is off by default '
        'with keep 3 and the notes', (tester) async {
      await openDownloadSettings(tester);
      final tile = find.widgetWithText(SwitchListTile, en.podcastAutoDownload);
      expect(tile, findsOneWidget);
      expect(tester.widget<SwitchListTile>(tile).value, isFalse);
      expect(find.text(en.podcastAutoDownloadHint), findsOneWidget);
      expect(find.text(en.podcastAutoDownloadWifiNote), findsOneWidget);
      expect(find.text(en.podcastKeepLimit(3)), findsOneWidget);
      expect(find.text(en.podcastKeepLimitHint), findsOneWidget);
      expect(en.podcastKeepLimitHint, endsWith('never deleted by this limit.'));
    });

    testWidgets('shows the stored values', (tester) async {
      await openDownloadSettings(
        tester,
        initial: const PodcastDownloadSettings(
          autoDownload: true,
          keepLimit: 10,
        ),
      );
      expect(
        tester
            .widget<SwitchListTile>(
              find.widgetWithText(SwitchListTile, en.podcastAutoDownload),
            )
            .value,
        isTrue,
      );
      expect(find.text(en.podcastKeepLimit(10)), findsOneWidget);
    });

    testWidgets('the switch stores the choice for this podcast', (
      tester,
    ) async {
      final repo = await openDownloadSettings(tester);
      await tester.tap(
        find.widgetWithText(SwitchListTile, en.podcastAutoDownload),
      );
      await tester.pumpAndSettle();
      expect(repo.autoDownloadCalls, [(alpha.feedUrl, true)]);
      expect(repo.of(alpha.feedUrl).autoDownload, isTrue);
      await tester.tap(
        find.widgetWithText(SwitchListTile, en.podcastAutoDownload),
      );
      await tester.pumpAndSettle();
      expect(repo.autoDownloadCalls.last, (alpha.feedUrl, false));
    });

    testWidgets('the keep limit dialog offers 1, 2, 3, 5 and 10 and stores '
        'the pick', (tester) async {
      final repo = await openDownloadSettings(tester);
      await tester.tap(find.text(en.podcastKeepLimit(3)));
      await tester.pumpAndSettle();
      for (final n in keepLimitOptions) {
        expect(
          find.descendant(
            of: find.byType(SimpleDialog),
            matching: find.text(en.episodeCount(n)),
          ),
          findsOneWidget,
          reason: '$n',
        );
      }
      await tester.tap(find.text(en.episodeCount(5)));
      await tester.pumpAndSettle();
      expect(repo.keepLimitCalls, [(alpha.feedUrl, 5)]);
      expect(find.text(en.podcastKeepLimit(5)), findsOneWidget);
    });

    testWidgets('dismissing the dialog stores nothing', (tester) async {
      final repo = await openDownloadSettings(tester);
      await tester.tap(find.text(en.podcastKeepLimit(3)));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(repo.keepLimitCalls, isEmpty);
    });

    testWidgets('the keep limit text is an ICU plural', (tester) async {
      expect(en.podcastKeepLimit(1), 'Keep up to 1 episode');
      expect(en.podcastKeepLimit(2), 'Keep up to 2 episodes');
    });

    testWidgets('regression: the menu still unsubscribes', (tester) async {
      final repository = FakePodcastRepository([alpha]);
      await pumpApp(tester, repository);
      await tester.tap(libraryPodcast('Alpha'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(en.moreOptions));
      await tester.pumpAndSettle();
      await tester.tap(find.text(en.unsubscribe));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(en.unsubscribe),
        ),
      );
      await tester.pumpAndSettle();
      expect(repository.unsubscribeCalls, hasLength(1));
    });

    for (final locale in ['es', 'ca']) {
      testWidgets('is translated in $locale', (tester) async {
        await openDownloadSettings(tester, locale: locale);
        final t = l(locale);
        expect(find.text(t.podcastAutoDownload), findsOneWidget);
        expect(t.podcastAutoDownload, isNot(en.podcastAutoDownload));
        expect(find.text(t.podcastAutoDownloadHint), findsOneWidget);
        expect(find.text(t.podcastAutoDownloadWifiNote), findsOneWidget);
        expect(find.text(t.podcastKeepLimit(3)), findsOneWidget);
        expect(find.text(t.podcastKeepLimitHint), findsOneWidget);
        expect(t.podcastKeepLimit(1), isNot(t.podcastKeepLimit(2)));
        expect(t.podcastKeepLimit(3), contains('3'));
      });
    }
  });

  group('Delete downloads after listening (S12)', () {
    Future<FakePlaybackSettingsRepository> openSettings(
      WidgetTester tester, {
      String locale = 'en',
      PlaybackSettings initial = const PlaybackSettings(),
    }) async {
      final settings = FakePlaybackSettingsRepository(initial);
      await pumpApp(
        tester,
        FakePodcastRepository(),
        settings: settings,
        locale: locale,
      );
      await openSettingsSection(
        tester,
        l(locale).settingsTitle,
        SettingsSection.downloads,
      );
      return settings;
    }

    Finder tile(AppLocalizations t) =>
        find.widgetWithText(SwitchListTile, t.settingsDeleteAfterListening);

    Future<void> reveal(WidgetTester tester, Finder f) => tester
        .scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);

    testWidgets('is on by default, in the Downloads section, with a hint', (
      tester,
    ) async {
      await openSettings(tester);
      await reveal(tester, tile(en));
      expect(tester.widget<SwitchListTile>(tile(en)).value, isTrue);
      expect(find.text(en.settingsDeleteAfterListeningHint), findsOneWidget);
    });

    testWidgets('turning it off stores it', (tester) async {
      final settings = await openSettings(tester);
      await reveal(tester, tile(en));
      await tester.tap(tile(en));
      await tester.pumpAndSettle();
      expect(settings.deleteAfterListeningCalls, [false]);
      expect(settings.current.deleteAfterListening, isFalse);
    });

    testWidgets('shows a stored off value', (tester) async {
      await openSettings(
        tester,
        initial: const PlaybackSettings(deleteAfterListening: false),
      );
      await reveal(tester, tile(en));
      expect(tester.widget<SwitchListTile>(tile(en)).value, isFalse);
    });

    testWidgets('regression: the mobile data switch is still there and '
        'independent', (tester) async {
      final settings = await openSettings(tester);
      final mobile = find.widgetWithText(
        SwitchListTile,
        en.settingsAllowMobileData,
      );
      await reveal(tester, mobile);
      await tester.tap(mobile);
      await tester.pumpAndSettle();
      expect(settings.allowMobileDataCalls, [true]);
      expect(settings.current.deleteAfterListening, isTrue);
    });

    for (final locale in ['es', 'ca']) {
      testWidgets('is translated in $locale', (tester) async {
        await openSettings(tester, locale: locale);
        final t = l(locale);
        await reveal(tester, tile(t));
        expect(tile(t), findsOneWidget);
        expect(
          t.settingsDeleteAfterListening,
          isNot(en.settingsDeleteAfterListening),
        );
        expect(find.text(t.settingsDeleteAfterListeningHint), findsOneWidget);
      });
    }
  });
}
