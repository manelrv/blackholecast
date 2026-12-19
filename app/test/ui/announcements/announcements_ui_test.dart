import 'package:blackholecast/app/app_info.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/announcements.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_announcements.dart';
import '../../support/fake_external_link_opener.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

final now = DateTime(2026, 5, 10, 12);

Future<void> pump(
  WidgetTester tester, {
  required FakeAnnouncementsApi api,
  MemoryAnnouncementsStore? store,
  FakeExternalLinkOpener? opener,
  String locale = 'en',
  ShellTab tab = ShellTab.home,
  Size? size,
}) async {
  if (size != null) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
  }
  await pumpApp(
    tester,
    FakePodcastRepository([podcastOf('Alpha')]),
    locale: locale,
    tab: tab,
    overrides: [
      homeClockProvider.overrideWithValue(() => now),
      announcementsApiProvider.overrideWithValue(api),
      if (store != null) announcementsStoreProvider.overrideWithValue(store),
      if (opener != null) externalLinkOpenerProvider.overrideWithValue(opener),
    ],
  );
}

void resume(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

Finder card(String id) => find.byKey(ValueKey('announcement-card-$id'));
Finder banner(String id) => find.byKey(ValueKey('announcement-banner-$id'));

List<String> texts(WidgetTester tester) => [
  for (final t in tester.widgetList<Text>(find.byType(Text)))
    if (t.data != null) t.data!,
];

void main() {
  group('card', () {
    testWidgets('shows title and body at the top of Home, above the rows, '
        'with its icon', (tester) async {
      await pump(
        tester,
        api: FakeAnnouncementsApi([
          announcementOf('m', kind: 'maintenance', title: 'Maintenance'),
        ]),
      );
      expect(card('m'), findsOneWidget);
      expect(find.text('Maintenance'), findsOneWidget);
      expect(find.text('Body text'), findsOneWidget);
      expect(find.byIcon(Icons.build_outlined), findsOneWidget);
      expect(find.byKey(const ValueKey('announcement-more-m')), findsNothing);
      expect(
        tester.getTopLeft(card('m')).dy,
        greaterThan(
          tester.getBottomLeft(find.byKey(const ValueKey('home-title'))).dy,
        ),
      );
      // Above the existing rows: nothing of Home starts above it but the
      // header.
      expect(
        tester.getTopLeft(find.text('Your activity')).dy,
        greaterThan(tester.getBottomLeft(card('m')).dy),
      );
    });

    testWidgets('one card per current announcement', (tester) async {
      await pump(
        tester,
        api: FakeAnnouncementsApi([
          announcementOf('a'),
          announcementOf('b'),
          announcementOf('gone', endsAt: DateTime.utc(2026, 5, 10, 10)),
        ]),
      );
      expect(card('a'), findsOneWidget);
      expect(card('b'), findsOneWidget);
      expect(card('gone'), findsNothing);
    });

    testWidgets('More info opens the link outside the app', (tester) async {
      final opener = FakeExternalLinkOpener();
      await pump(
        tester,
        opener: opener,
        api: FakeAnnouncementsApi([
          announcementOf('a', link: 'https://example.com/more?x=1'),
        ]),
      );
      await tester.tap(find.byKey(const ValueKey('announcement-more-a')));
      await tester.pump();
      expect(opener.opened, ['https://example.com/more?x=1']);
    });

    testWidgets('close removes it, stores the id, and it stays closed after '
        'a restart', (tester) async {
      final store = MemoryAnnouncementsStore();
      final api = FakeAnnouncementsApi([
        announcementOf('a'),
        announcementOf('b'),
      ]);
      await pump(tester, api: api, store: store);
      await tester.tap(find.byKey(const ValueKey('announcement-close-a')));
      await tester.pumpAndSettle();
      expect(card('a'), findsNothing);
      expect(card('b'), findsOneWidget);
      expect(store.dismissed, {'a': announcementOf('a').endsAt});

      // A new run: the server still returns it, the device remembers.
      await tester.pumpWidget(const SizedBox());
      await pump(tester, api: api, store: store);
      expect(card('a'), findsNothing);
      expect(card('b'), findsOneWidget);

      // The server leaves it out for a moment: still closed.
      api.list = [announcementOf('b')];
      resume(tester);
      await tester.pumpAndSettle();
      expect(store.dismissed.keys, ['a']);
    });

    testWidgets('an unknown kind shows as info', (tester) async {
      await pump(
        tester,
        api: FakeAnnouncementsApi([announcementOf('a', kind: 'party')]),
      );
      expect(card('a'), findsOneWidget);
      expect(find.byIcon(Icons.info_outline), findsOneWidget);
    });
  });

  group('critical banner', () {
    testWidgets('shows on every tab, cannot be closed and is not a card', (
      tester,
    ) async {
      await pump(
        tester,
        api: FakeAnnouncementsApi([
          announcementOf(
            'c',
            kind: 'update',
            critical: true,
            title: 'Update the app',
            link: 'https://example.com/u',
          ),
        ]),
      );
      for (final tab in ShellTab.values) {
        await openTab(tester, tab);
        expect(banner('c'), findsOneWidget, reason: '$tab');
        expect(find.text('Update the app'), findsOneWidget, reason: '$tab');
      }
      expect(card('c'), findsNothing);
      expect(find.byKey(const ValueKey('announcement-close-c')), findsNothing);
      expect(
        find.descendant(of: banner('c'), matching: find.byIcon(Icons.close)),
        findsNothing,
      );
      expect(find.byIcon(Icons.system_update), findsOneWidget);
    });

    testWidgets('its link opens outside the app', (tester) async {
      final opener = FakeExternalLinkOpener();
      await pump(
        tester,
        opener: opener,
        api: FakeAnnouncementsApi([
          announcementOf('c', critical: true, link: 'https://example.com/u'),
        ]),
      );
      await tester.tap(find.byKey(const ValueKey('announcement-more-c')));
      expect(opener.opened, ['https://example.com/u']);
    });

    testWidgets('is gone when the server stops returning it', (tester) async {
      final api = FakeAnnouncementsApi([announcementOf('c', critical: true)]);
      await pump(tester, api: api);
      expect(banner('c'), findsOneWidget);
      api.list = [];
      resume(tester);
      await tester.pumpAndSettle();
      expect(banner('c'), findsNothing);
    });

    testWidgets('a closed id never hides it', (tester) async {
      await pump(
        tester,
        store: MemoryAnnouncementsStore(
          dismissed: {'c': announcementOf('c').endsAt},
        ),
        api: FakeAnnouncementsApi([announcementOf('c', critical: true)]),
      );
      expect(banner('c'), findsOneWidget);
    });

    testWidgets('shows on the wide layout, with the card on Home', (
      tester,
    ) async {
      await pump(
        tester,
        size: const Size(1400, 900),
        api: FakeAnnouncementsApi([
          announcementOf('c', critical: true),
          announcementOf('i'),
        ]),
      );
      expect(find.byType(NavigationRail), findsNothing);
      expect(banner('c'), findsOneWidget);
      expect(card('i'), findsOneWidget);
      await openTab(tester, ShellTab.library);
      expect(banner('c'), findsOneWidget);
      // Medium: the rail.
      tester.view.physicalSize = const Size(800, 900);
      await tester.pumpAndSettle();
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(banner('c'), findsOneWidget);
    });
  });

  group('never blocks the app (S6)', () {
    Future<List<String>> baseline(WidgetTester tester) async {
      await pump(tester, api: FakeAnnouncementsApi());
      final base = texts(tester);
      await tester.pumpWidget(const SizedBox());
      return base;
    }

    for (final (name, setup) in <(String, void Function(FakeAnnouncementsApi))>[
      ('endpoint down', (api) => api.error = Exception('connection refused')),
      ('timeout', (api) => api.error = Exception('timed out')),
      ('500', (api) => api.error = Exception('HTTP 500')),
      ('invalid JSON', (api) => api.error = const FormatException('json')),
      ('never completes', (api) => api.hang = true),
    ]) {
      testWidgets('$name: Home renders exactly as without announcements, '
          'with no error, spinner or snackbar', (tester) async {
        final base = await baseline(tester);
        final api = FakeAnnouncementsApi();
        setup(api);
        await pump(tester, api: api);
        expect(api.queries, hasLength(1));
        expect(texts(tester), base);
        expect(find.byType(SnackBar), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        // A resume asks once more, never a loop.
        resume(tester);
        await tester.pumpAndSettle();
        expect(api.queries, hasLength(2));
        expect(texts(tester), base);
      });
    }

    testWidgets('startup does not wait for the request: the first frame '
        'is the app', (tester) async {
      final api = FakeAnnouncementsApi()..hang = true;
      await pump(tester, api: api);
      expect(find.byKey(const ValueKey('home-title')), findsOneWidget);
      expect(api.queries, hasLength(1));
    });

    testWidgets('offline, the cached list shows, filtered by date', (
      tester,
    ) async {
      final api = FakeAnnouncementsApi()..error = Exception('offline');
      await pump(
        tester,
        api: api,
        store: MemoryAnnouncementsStore(
          list: [
            announcementOf('live'),
            announcementOf('liveBanner', critical: true),
            announcementOf('ended', endsAt: DateTime.utc(2026, 5, 10, 10)),
            announcementOf(
              'endedBanner',
              critical: true,
              endsAt: DateTime.utc(2026, 5, 10, 10),
            ),
          ],
        ),
      );
      expect(card('live'), findsOneWidget);
      expect(banner('liveBanner'), findsOneWidget);
      expect(card('ended'), findsNothing);
      expect(banner('endedBanner'), findsNothing);
    });

    testWidgets('sends platform, build and the app language', (tester) async {
      final api = FakeAnnouncementsApi();
      await pump(tester, api: api, locale: 'es');
      expect(api.queries.single, (
        platform: 'android',
        build: appBuild,
        lang: 'es',
      ));
    });
  });

  group('strings', () {
    for (final locale in ['en', 'es', 'ca']) {
      testWidgets('$locale: close, more info and accessibility labels', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        final l10n = lookupAppLocalizations(Locale(locale));
        await pump(
          tester,
          locale: locale,
          api: FakeAnnouncementsApi([
            announcementOf('a', title: 'T-a', link: 'https://example.com/'),
            announcementOf(
              'c',
              title: 'T-c',
              critical: true,
              link: 'https://example.com/',
            ),
          ]),
        );
        expect(find.text(l10n.announcementMoreInfo), findsNWidgets(2));
        expect(find.byTooltip(l10n.announcementDismiss), findsOneWidget);
        // A labelled node adds its children's text after its own label.
        expect(
          find.bySemanticsLabel(
            RegExp('^${RegExp.escape(l10n.announcementSemantics('T-a'))}'),
          ),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel(
            RegExp(
              '^${RegExp.escape(l10n.announcementCriticalSemantics('T-c'))}',
            ),
          ),
          findsOneWidget,
        );
        semantics.dispose();
      });
    }

    test('the three languages say different things', () {
      final en = lookupAppLocalizations(const Locale('en'));
      final es = lookupAppLocalizations(const Locale('es'));
      final ca = lookupAppLocalizations(const Locale('ca'));
      expect(en.announcementMoreInfo, 'More info');
      expect(es.announcementMoreInfo, 'Más información');
      expect(ca.announcementMoreInfo, 'Més informació');
      expect(es.announcementDismiss, isNot(en.announcementDismiss));
      expect(ca.announcementDismiss, isNot(es.announcementDismiss));
    });
  });
}
