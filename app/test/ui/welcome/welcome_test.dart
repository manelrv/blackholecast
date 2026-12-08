import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/domain/appearance_mode.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/first_run.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/account/sign_in_screen.dart';
import 'package:blackholecast/ui/settings/about_screen.dart';
import 'package:blackholecast/ui/welcome/welcome_flow.dart';
import 'package:blackholecast/ui/theme/bhc_colors.dart' show BhcMotion;
import 'package:blackholecast/ui/theme/bhc_theme.dart';
import 'package:blackholecast/ui/widgets/orbit_ring.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_account_repository.dart';
import '../../support/fake_appearance_repository.dart';
import '../../support/fake_opml_files.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

AppLocalizations l10nOf(String locale) =>
    lookupAppLocalizations(Locale(locale));

final l10n = l10nOf('en');

void size(WidgetTester tester, double width, [double height = 844]) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
}

/// Reduced motion for the whole test: no endless drift, so the app settles.
void reduceMotion(WidgetTester tester, {bool on = true}) {
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: on);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
}

class Opened {
  Opened(this.welcome, this.account, this.picker, this.podcasts);

  final InMemoryWelcomeRepository welcome;
  final FakeAccountRepository account;
  final FakeOpmlFilePicker picker;
  final FakePodcastRepository podcasts;
}

/// The app at a first launch (unless told otherwise) on a window [width] wide.
Future<Opened> open(
  WidgetTester tester, {
  bool seen = false,
  List<Podcast> subscriptions = const [],
  AccountState account = const SignedOut(),
  double width = 390,
  String locale = 'en',
  bool reduced = true,
  AppearanceMode appearance = AppearanceMode.dark,
}) async {
  size(tester, width);
  if (reduced) reduceMotion(tester);
  final welcome = InMemoryWelcomeRepository(seen: seen);
  final accounts = FakeAccountRepository(account);
  final picker = FakeOpmlFilePicker();
  final podcasts = FakePodcastRepository(subscriptions);
  await pumpApp(
    tester,
    podcasts,
    locale: locale,
    tab: ShellTab.home,
    appearance: FakeAppearanceRepository(appearance),
    overrides: [
      welcomeRepositoryProvider.overrideWithValue(welcome),
      accountRepositoryProvider.overrideWithValue(accounts),
      opmlFilePickerProvider.overrideWithValue(picker),
    ],
  );
  return Opened(welcome, accounts, picker, podcasts);
}

Finder key(String k) => find.byKey(ValueKey(k));

Future<void> tapKey(WidgetTester tester, String k) async {
  await tester.tap(key(k));
  await tester.pumpAndSettle();
}

Future<void> next(WidgetTester tester) => tapKey(tester, 'welcome-next');

/// Pages 1 to 3 as the listener walks them.
Future<void> toLastPage(WidgetTester tester) async {
  await next(tester);
  await next(tester);
}

Podcast followed(String title) => podcastOf(title);

void main() {
  group('motion', () {
    Future<AnimatedSwitcher> pumpFlow(
      WidgetTester tester, {
      required BhcMotion motion,
      bool reduced = false,
    }) async {
      size(tester, 390);
      reduceMotion(tester, on: reduced);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: BhcTheme.dark(motion: motion),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const WelcomeFlow(dialog: false),
          ),
        ),
      );
      return tester.widget<AnimatedSwitcher>(find.byType(AnimatedSwitcher));
    }

    const custom = BhcMotion(
      enter: Duration(milliseconds: 900),
      enterCurve: Curves.linear,
    );

    testWidgets('the page change reads the theme enter motion', (tester) async {
      final switcher = await pumpFlow(tester, motion: custom);
      expect(switcher.duration, const Duration(milliseconds: 900));
      expect(switcher.switchInCurve, Curves.linear);
    });

    testWidgets('reduced motion still wins over the theme', (tester) async {
      final switcher = await pumpFlow(tester, motion: custom, reduced: true);
      expect(switcher.duration, Duration.zero);
    });
  });

  group('when it shows (S2)', () {
    testWidgets('a fresh install shows it, on page 1 of 3', (tester) async {
      await open(tester);
      expect(find.text(l10n.welcome1Title), findsOneWidget);
      expect(find.text(l10n.welcomeKicker(1).toUpperCase()), findsOneWidget);
      expect(find.text(l10n.welcome1Body), findsOneWidget);
    });

    testWidgets('existing subscriptions: not shown, the flag is set silently', (
      tester,
    ) async {
      final o = await open(tester, subscriptions: [followed('Alpha')]);
      expect(find.text(l10n.welcome1Title), findsNothing);
      expect(key('welcome-next'), findsNothing);
      expect(await o.welcome.isSeen(), isTrue);
    });

    testWidgets('a session on the device: not shown, the flag is set', (
      tester,
    ) async {
      final o = await open(
        tester,
        account: const SignedIn(email: 'ana@example.com'),
      );
      expect(find.text(l10n.welcome1Title), findsNothing);
      expect(await o.welcome.isSeen(), isTrue);
    });

    testWidgets('the flag set: not shown again', (tester) async {
      await open(tester, seen: true);
      expect(find.text(l10n.welcome1Title), findsNothing);
      expect(key('welcome-next'), findsNothing);
    });

    testWidgets('an unreadable keychain neither shows it nor sets the flag', (
      tester,
    ) async {
      final o = await open(tester, account: const AccountUnreadable());
      expect(find.text(l10n.welcome1Title), findsNothing);
      expect(await o.welcome.isSeen(), isFalse);
    });

    testWidgets('showing it does not set the flag until it is left', (
      tester,
    ) async {
      final o = await open(tester);
      expect(key('welcome-next'), findsOneWidget);
      expect(await o.welcome.isSeen(), isFalse);
    });
  });

  group('the three pages (S1)', () {
    testWidgets('page 1: what it is and the privacy promise', (tester) async {
      await open(tester);
      expect(find.text(l10n.welcomePromiseNoTrackers), findsOneWidget);
      expect(find.text(l10n.welcomePromiseNoAds), findsOneWidget);
      expect(find.text(l10n.welcomePromiseOpenSource), findsOneWidget);
      expect(key('welcome-back'), findsNothing);
      expect(key('welcome-skip'), findsOneWidget);
    });

    testWidgets('page 2: on-device transcription, silences, optional sync', (
      tester,
    ) async {
      await open(tester);
      await next(tester);
      expect(find.text(l10n.welcome2Title), findsOneWidget);
      expect(find.text(l10n.welcome2TranscribeTitle), findsOneWidget);
      expect(find.text(l10n.welcome2SilenceTitle), findsOneWidget);
      expect(find.text(l10n.welcome2SyncTitle), findsOneWidget);
      expect(key('welcome-back'), findsOneWidget);
      expect(key('welcome-skip'), findsOneWidget);
    });

    testWidgets('page 3: the three ways to start and Get started', (
      tester,
    ) async {
      await open(tester);
      await toLastPage(tester);
      expect(find.text(l10n.welcome3Title), findsOneWidget);
      expect(find.text(l10n.welcomeSearchTitle), findsOneWidget);
      expect(find.text(l10n.opmlImportAction), findsOneWidget);
      expect(find.text(l10n.accountSignIn), findsOneWidget);
      expect(find.text(l10n.welcomeStart), findsOneWidget);
      expect(key('welcome-skip'), findsOneWidget);
    });

    testWidgets('Back returns to the previous page', (tester) async {
      await open(tester);
      await next(tester);
      await tapKey(tester, 'welcome-back');
      expect(find.text(l10n.welcome1Title), findsOneWidget);
    });

    testWidgets('the orbit ring is the progress: 1/3, 2/3, then full', (
      tester,
    ) async {
      await open(tester);
      double progress() => tester
          .widgetList<OrbitRing>(find.byType(OrbitRing))
          .map((r) => r.value)
          .reduce((a, b) => a > b ? a : b);
      expect(progress(), closeTo(1 / 3, 1e-9));
      await next(tester);
      expect(progress(), closeTo(2 / 3, 1e-9));
      await next(tester);
      expect(progress(), 1);
    });

    testWidgets('the indicator reads "Screen N of 3" and is not a button', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      expect(find.bySemanticsLabel(l10n.welcomePageOf(1)), findsOneWidget);
      await next(tester);
      expect(find.bySemanticsLabel(l10n.welcomePageOf(2)), findsOneWidget);
      await next(tester);
      expect(find.bySemanticsLabel(l10n.welcomePageOf(3)), findsOneWidget);
      handle.dispose();
    });

    testWidgets('each illustration has one description for a screen reader', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      expect(find.bySemanticsLabel(l10n.welcome1Illustration), findsOneWidget);
      await next(tester);
      expect(find.bySemanticsLabel(l10n.welcome2Illustration), findsOneWidget);
      await next(tester);
      expect(find.bySemanticsLabel(l10n.welcome3Illustration), findsOneWidget);
      handle.dispose();
    });

    testWidgets('titles are headings and Back is named for a screen reader', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      await next(tester);
      final title = tester.getSemantics(find.text(l10n.welcome2Title));
      expect(title.flagsCollection.isHeader, isTrue);
      expect(find.bySemanticsLabel(l10n.welcomeBack), findsOneWidget);
      handle.dispose();
    });

    testWidgets('every control is a 44 px target or more', (tester) async {
      await open(tester);
      for (final k in ['welcome-skip', 'welcome-next']) {
        expect(
          tester.getSize(key(k)).height,
          greaterThanOrEqualTo(44),
          reason: k,
        );
        expect(
          tester.getSize(key(k)).width,
          greaterThanOrEqualTo(44),
          reason: k,
        );
      }
      await next(tester);
      expect(
        tester.getSize(key('welcome-back')).height,
        greaterThanOrEqualTo(44),
      );
      expect(
        tester.getSize(key('welcome-back')).width,
        greaterThanOrEqualTo(44),
      );
      await next(tester);
      for (final k in ['welcome-search', 'welcome-import', 'welcome-sign-in']) {
        expect(
          tester.getSize(key(k)).height,
          greaterThanOrEqualTo(44),
          reason: k,
        );
      }
      expect(
        tester.getSize(key('welcome-start')).height,
        greaterThanOrEqualTo(44),
      );
    });

    testWidgets('focus order follows the reading order of the page', (
      tester,
    ) async {
      await open(tester);
      await next(tester);
      await next(tester);
      // Page 3, top to bottom: the three ways, Get started, then Skip.
      final order = [
        for (final k in [
          'welcome-search',
          'welcome-import',
          'welcome-sign-in',
          'welcome-start',
          'welcome-skip',
        ])
          tester.getTopLeft(key(k)).dy,
      ];
      expect(order, [...order]..sort());
    });
  });

  group('leaving it (S2)', () {
    testWidgets('Skip on page 1 sets the flag and shows Home', (tester) async {
      final o = await open(tester);
      await tapKey(tester, 'welcome-skip');
      expect(key('welcome-next'), findsNothing);
      expect(await o.welcome.isSeen(), isTrue);
      expect(key('home-title'), findsOneWidget);
    });

    testWidgets('Skip on page 2 sets the flag', (tester) async {
      final o = await open(tester);
      await next(tester);
      await tapKey(tester, 'welcome-skip');
      expect(key('welcome-next'), findsNothing);
      expect(await o.welcome.isSeen(), isTrue);
    });

    testWidgets('Skip on page 3 sets the flag', (tester) async {
      final o = await open(tester);
      await toLastPage(tester);
      await tapKey(tester, 'welcome-skip');
      expect(key('welcome-start'), findsNothing);
      expect(await o.welcome.isSeen(), isTrue);
    });

    testWidgets('Get started sets the flag and lands on Home', (tester) async {
      final o = await open(tester);
      await toLastPage(tester);
      await tapKey(tester, 'welcome-start');
      expect(key('welcome-start'), findsNothing);
      expect(await o.welcome.isSeen(), isTrue);
      expect(key('home-title'), findsOneWidget);
    });

    testWidgets('system Back goes to the previous page, and leaves from the '
        'first (skip)', (tester) async {
      final o = await open(tester);
      await next(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(l10n.welcome1Title), findsOneWidget);
      expect(await o.welcome.isSeen(), isFalse);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(key('welcome-next'), findsNothing);
      expect(await o.welcome.isSeen(), isTrue);
    });

    testWidgets('once left, it does not come back', (tester) async {
      final o = await open(tester);
      await tapKey(tester, 'welcome-skip');
      await openTab(tester, ShellTab.library);
      await openTab(tester, ShellTab.home);
      expect(key('welcome-next'), findsNothing);
      expect(await o.welcome.isSeen(), isTrue);
    });
  });

  group('page 3 actions (S1)', () {
    testWidgets('Find a podcast leaves the welcome and shows the Search tab', (
      tester,
    ) async {
      final o = await open(tester);
      await toLastPage(tester);
      await tapKey(tester, 'welcome-search');
      expect(key('welcome-start'), findsNothing);
      expect(await o.welcome.isSeen(), isTrue);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        ShellTab.search.index,
      );
    });

    testWidgets('Import OPML leaves the welcome and runs the import flow', (
      tester,
    ) async {
      final o = await open(tester);
      await toLastPage(tester);
      await tapKey(tester, 'welcome-import');
      expect(key('welcome-start'), findsNothing);
      expect(await o.welcome.isSeen(), isTrue);
      expect(o.picker.calls, 1);
    });

    testWidgets('Sign in leaves the welcome and opens the sign-in screen', (
      tester,
    ) async {
      final o = await open(tester);
      await toLastPage(tester);
      await tapKey(tester, 'welcome-sign-in');
      expect(key('welcome-start'), findsNothing);
      expect(await o.welcome.isSeen(), isTrue);
      expect(find.byType(SignInScreen), findsOneWidget);
    });
  });

  group('wide layouts (S1)', () {
    testWidgets('a modal dialog 440 px wide over the shell, not a page', (
      tester,
    ) async {
      await open(tester, width: 1000);
      expect(find.byType(Dialog), findsOneWidget);
      expect(tester.getSize(key('welcome-dialog')).width, welcomeDialogWidth);
      expect(find.text(l10n.welcome1Title), findsOneWidget);
      // The shell is still there, behind the barrier.
      expect(key('home-title'), findsOneWidget);
    });

    testWidgets('a tablet (medium) window also gets the dialog', (
      tester,
    ) async {
      await open(tester, width: 700);
      expect(find.byType(Dialog), findsOneWidget);
    });

    testWidgets('a phone gets no dialog', (tester) async {
      await open(tester, width: 390);
      expect(find.byType(Dialog), findsNothing);
      expect(key('welcome-next'), findsOneWidget);
    });

    testWidgets('outside taps do not dismiss it', (tester) async {
      final o = await open(tester, width: 1000);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(await o.welcome.isSeen(), isFalse);
    });

    testWidgets('the dialog walks the three pages and finishes', (
      tester,
    ) async {
      final o = await open(tester, width: 1000);
      expect(find.text(l10n.welcomeKicker(1).toUpperCase()), findsOneWidget);
      await next(tester);
      expect(find.text(l10n.welcomeKicker(2).toUpperCase()), findsOneWidget);
      expect(find.text(l10n.welcome2Summary), findsOneWidget);
      await next(tester);
      expect(find.text(l10n.welcome3Title), findsOneWidget);
      expect(key('welcome-search'), findsOneWidget);
      await tapKey(tester, 'welcome-start');
      expect(find.byType(Dialog), findsNothing);
      expect(await o.welcome.isSeen(), isTrue);
    });

    testWidgets('Escape is Skip', (tester) async {
      final o = await open(tester, width: 1000);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(await o.welcome.isSeen(), isTrue);
    });

    testWidgets('arrow keys change page', (tester) async {
      await open(tester, width: 1000);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text(l10n.welcome2Title), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text(l10n.welcome1Title), findsOneWidget);
    });

    testWidgets('focus starts in the dialog and Tab never leaves it', (
      tester,
    ) async {
      await open(tester, width: 1000);
      bool inDialog() {
        final focus = FocusManager.instance.primaryFocus;
        final context = focus?.context;
        if (context == null) return false;
        var inside = false;
        context.visitAncestorElements((e) {
          if (e.widget is Dialog) inside = true;
          return !inside;
        });
        return inside;
      }

      expect(inDialog(), isTrue);
      for (var i = 0; i < 8; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(inDialog(), isTrue, reason: 'Tab $i');
      }
    });

    testWidgets('a dialog is a named modal region for a screen reader', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await open(tester, width: 1000);
      expect(find.bySemanticsLabel(l10n.welcomeKicker(1)), findsWidgets);
      handle.dispose();
    });
  });

  group('motion and themes (S3)', () {
    testWidgets('the satellite drifts when motion is allowed', (tester) async {
      // Not through the app: the app waits for the frames to settle, which an
      // endless drift never does.
      await tester.pumpWidget(
        MaterialApp(
          theme: BhcTheme.dark(),
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const WelcomeFlow(dialog: false),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(tester.hasRunningAnimations, isTrue);
    });

    testWidgets('reduced motion: nothing animates on any page', (tester) async {
      await open(tester);
      await tester.pumpAndSettle();
      expect(tester.hasRunningAnimations, isFalse);
      await next(tester);
      expect(tester.hasRunningAnimations, isFalse);
      await next(tester);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('reduced motion: a page change is immediate', (tester) async {
      await open(tester);
      await tester.tap(key('welcome-next'));
      await tester.pump();
      expect(find.text(l10n.welcome2Title), findsOneWidget);
      expect(find.text(l10n.welcome1Title), findsNothing);
    });

    for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
      for (final locale in ['en', 'es', 'ca']) {
        testWidgets('${mode.name} theme, $locale: three pages fit a small '
            'phone without overflow', (tester) async {
          size(tester, 320, 568);
          reduceMotion(tester);
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await open(tester, locale: locale, appearance: mode, width: 320);
          expect(tester.takeException(), isNull);
          await next(tester);
          expect(tester.takeException(), isNull);
          await next(tester);
          expect(tester.takeException(), isNull);
          expect(find.text(l10nOf(locale).welcome3Title), findsOneWidget);
        });
      }
    }
  });

  group('Show welcome again (About)', () {
    testWidgets('the About screen has a row that shows it again', (
      tester,
    ) async {
      await open(tester, seen: true);
      await openYouEntry(tester, l10n.settingsAbout);
      expect(find.byType(AboutScreen), findsOneWidget);
      await tester.tap(find.text(l10n.aboutShowWelcome));
      await tester.pumpAndSettle();
      expect(find.text(l10n.welcome1Title), findsOneWidget);
      await tapKey(tester, 'welcome-skip');
      expect(find.byType(AboutScreen), findsOneWidget);
    });
  });
}
