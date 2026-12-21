import 'package:blackholecast/ui/settings/settings_screen.dart'
    show SettingsSection;
import 'package:blackholecast/ui/settings/settings_section.dart'
    show SettingsSectionBody;
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';
import 'package:blackholecast/ui/home/home_screen.dart';
import 'package:blackholecast/ui/podcast/podcast_screen.dart';
import 'package:blackholecast/ui/widgets/readable_width.dart';
import 'package:blackholecast/ui/widgets/screen_header.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

Episode _episode(String guid) => Episode(
  guid: guid,
  title: guid,
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
  description: 'Notes of $guid ' * 40,
  duration: const Duration(hours: 1),
  publishedAt: DateTime.utc(2026, 11, 24),
);

final _alpha = podcastOf('Alpha', episodes: [_episode('Pilot')]);

Future<void> _pump(WidgetTester tester, double width) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 1000);
  addTearDown(tester.view.reset);
  await pumpApp(tester, FakePodcastRepository([_alpha]));
}

Future<void> _openPodcast(WidgetTester tester) async {
  await tester.tap(libraryPodcast('Alpha'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const ValueKey('tab-all')));
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('tab-all')));
  await tester.pumpAndSettle();
}

/// Opens the full detail of Pilot: a pushed screen on a phone, the "full
/// details" link of the unfolded row on wide windows.
Future<void> _openDetail(WidgetTester tester, {required bool wide}) async {
  await _openPodcast(tester);
  await tester.tap(find.widgetWithText(ListTile, 'Pilot'));
  await tester.pumpAndSettle();
  if (wide) {
    await tester.tap(find.text(l10n.episodeFullDetails));
    await tester.pumpAndSettle();
  }
}

/// The screen's own box (the Scaffold under [of]).
Rect _screen(WidgetTester tester, Type of) => tester.getRect(
  find.descendant(of: find.byType(of), matching: find.byType(Scaffold)).first,
);

void _expectCapped(WidgetTester tester, Finder f, Rect screen) {
  final r = tester.getRect(f.first);
  expect(r.width, lessThanOrEqualTo(readableMaxWidth), reason: '$r');
  expect(r.center.dx, closeTo(screen.center.dx, 1), reason: '$r in $screen');
}

void main() {
  group('readable width helpers', () {
    test('insets centre a 720 column and are zero below it', () {
      expect(readableInset(1000).left, 140);
      expect(readableInset(1000).right, 140);
      expect(readableInset(720), EdgeInsets.zero);
      expect(readableInset(390), EdgeInsets.zero);
    });

    testWidgets('ReadableWidth centres and caps its child', (tester) async {
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: ReadableWidth(
            child: SizedBox(key: Key('c'), width: double.infinity, height: 10),
          ),
        ),
      );
      final r = tester.getRect(find.byKey(const Key('c')));
      expect(r.width, 720);
      expect(r.center.dx, 400);
    });
  });

  group('wide window (1400)', () {
    testWidgets('the episode detail caps Play and the notes at 720', (
      tester,
    ) async {
      await _pump(tester, 1400);
      await _openDetail(tester, wide: true);
      final screen = _screen(tester, EpisodeDetailScreen);
      expect(screen.width, greaterThan(readableMaxWidth));
      _expectCapped(
        tester,
        find.byKey(const ValueKey('episode-detail-play')),
        screen,
      );
      _expectCapped(
        tester,
        find.byKey(const ValueKey('episode-notes-text')),
        screen,
      );
    });

    testWidgets('settings: the pane rows are capped and start the pane', (
      tester,
    ) async {
      await _pump(tester, 1400);
      await openSettingsSection(
        tester,
        l10n.settingsTitle,
        SettingsSection.playback,
      );
      final screen = tester.getRect(
        find
            .ancestor(
              of: find.byKey(const ValueKey('settings-title')),
              matching: find.byType(Scaffold),
            )
            .first,
      );
      expect(screen.width, greaterThan(readableMaxWidth));
      // The header spans the sidebar and the pane; the section list is a
      // sidebar, and the rows of the selected section are capped in the pane.
      expect(tester.getSize(find.byType(ScreenHeader)).width, screen.width);
      final pane = tester.getRect(find.byType(SettingsSectionBody));
      expect(pane.width, greaterThan(readableMaxWidth));
      // Capped, and at the start of the pane (not centred in it).
      final row = tester.getRect(
        find.widgetWithText(ListTile, l10n.settingsDefaultSpeed),
      );
      expect(row.width, lessThanOrEqualTo(readableMaxWidth));
      expect(row.left, pane.left);
    });

    testWidgets('Home keeps the full width', (tester) async {
      await _pump(tester, 1400);
      await openTab(tester, ShellTab.home);
      final screen = _screen(tester, HomeScreen);
      expect(
        tester.getSize(find.byType(ScreenHeader).first).width,
        screen.width,
      );
    });

    testWidgets('the podcast screen keeps the full width', (tester) async {
      await _pump(tester, 1400);
      await _openPodcast(tester);
      final screen = _screen(tester, PodcastScreen);
      expect(
        tester.getSize(find.widgetWithText(ListTile, 'Pilot')).width,
        greaterThan(readableMaxWidth),
      );
      expect(screen.width, greaterThan(readableMaxWidth));
    });
  });

  group('phone (390)', () {
    testWidgets('the episode detail keeps the full width', (tester) async {
      await _pump(tester, 390);
      await _openDetail(tester, wide: false);
      expect(
        tester.getSize(find.byKey(const ValueKey('episode-detail-play'))).width,
        greaterThan(300),
      );
    });

    testWidgets('settings rows keep the full width', (tester) async {
      await _pump(tester, 390);
      await openSettingsSection(
        tester,
        l10n.settingsTitle,
        SettingsSection.playback,
      );
      expect(tester.getSize(find.byType(ScreenHeader)).width, 390);
      expect(
        tester
            .getSize(find.widgetWithText(ListTile, l10n.settingsDefaultSpeed))
            .width,
        390,
      );
    });
  });
}
