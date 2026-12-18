import 'package:blackholecast/domain/whats_new.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/state/first_run.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/state/whats_new.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_account_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

AppLocalizations l10nOf(String locale) =>
    lookupAppLocalizations(Locale(locale));

final notes18 = WhatsNewNotes.parse(
  '{"en":["New thing"],"es":["Cosa nueva"],"ca":["Cosa nova"]}',
)!;

Future<void> open(
  WidgetTester tester, {
  required InMemoryWhatsNewRepository store,
  int build = 18,
  Map<int, WhatsNewNotes> notes = const {},
  InMemoryWelcomeRepository? welcome,
  String locale = 'en',
  double width = 390,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 844);
  addTearDown(tester.view.reset);
  // The welcome's orbit animation would never settle.
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  await pumpApp(
    tester,
    FakePodcastRepository(),
    locale: locale,
    tab: ShellTab.home,
    overrides: [
      whatsNewRepositoryProvider.overrideWithValue(store),
      appBuildProvider.overrideWithValue(build),
      whatsNewNotesLoaderProvider.overrideWithValue((b) async => notes[b]),
      if (welcome != null) welcomeRepositoryProvider.overrideWithValue(welcome),
      accountRepositoryProvider.overrideWithValue(
        FakeAccountRepository(const SignedOut()),
      ),
    ],
  );
  await tester.pumpAndSettle();
}

Finder get sheet => find.byKey(const ValueKey('whats-new'));

void main() {
  testWidgets('first install records the build and shows nothing', (
    tester,
  ) async {
    final store = InMemoryWhatsNewRepository();
    await open(
      tester,
      store: store,
      notes: {18: notes18},
      welcome: InMemoryWelcomeRepository(seen: false),
    );
    expect(sheet, findsNothing);
    expect(await store.lastBuild(), 18);
  });

  testWidgets('an existing user updating to the feature shows the notes once', (
    tester,
  ) async {
    // No recorded build, but the welcome flag is already set: not a first
    // install.
    final store = InMemoryWhatsNewRepository();
    await open(
      tester,
      store: store,
      notes: {18: notes18},
      welcome: InMemoryWelcomeRepository(seen: true),
    );
    expect(sheet, findsOneWidget);
    await tester.tap(find.text(l10nOf('en').whatsNewDone));
    await tester.pumpAndSettle();
    expect(await store.lastBuild(), 18);
  });

  testWidgets('a first install that sees the welcome records, no sheet later', (
    tester,
  ) async {
    final store = InMemoryWhatsNewRepository();
    final welcome = InMemoryWelcomeRepository(seen: false);
    await open(tester, store: store, notes: {18: notes18}, welcome: welcome);
    expect(find.byKey(const ValueKey('welcome-next')), findsOneWidget);
    expect(sheet, findsNothing);
    expect(await store.lastBuild(), 18);
    // The welcome is now seen; the next launch must not read as an update.
    await welcome.markSeen();
    await tester.pumpWidget(const SizedBox());
    await open(tester, store: store, notes: {18: notes18}, welcome: welcome);
    expect(sheet, findsNothing);
  });

  testWidgets('an update to a build with notes shows once, not after restart', (
    tester,
  ) async {
    final store = InMemoryWhatsNewRepository(last: 17);
    await open(tester, store: store, notes: {18: notes18});
    expect(sheet, findsOneWidget);
    expect(find.text('New thing'), findsOneWidget);
    expect(find.text(l10nOf('en').whatsNewTitle), findsOneWidget);
    await tester.tap(find.text(l10nOf('en').whatsNewDone));
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(await store.lastBuild(), 18);

    // Restart: a new app on the same store.
    await tester.pumpWidget(const SizedBox());
    await open(tester, store: store, notes: {18: notes18});
    expect(sheet, findsNothing);
  });

  testWidgets('an update to a build without notes records silently', (
    tester,
  ) async {
    final store = InMemoryWhatsNewRepository(last: 17);
    await open(tester, store: store, build: 19, notes: {18: notes18});
    expect(sheet, findsNothing);
    expect(await store.lastBuild(), 19);
  });

  testWidgets('the same build or a downgrade does nothing', (tester) async {
    final store = InMemoryWhatsNewRepository(last: 20);
    await open(tester, store: store, notes: {18: notes18});
    expect(sheet, findsNothing);
    expect(await store.lastBuild(), 20);
  });

  testWidgets('it does not show over the welcome (first run)', (tester) async {
    final store = InMemoryWhatsNewRepository(last: 17);
    await open(
      tester,
      store: store,
      notes: {18: notes18},
      welcome: InMemoryWelcomeRepository(seen: false),
    );
    expect(find.byKey(const ValueKey('welcome-next')), findsOneWidget);
    expect(sheet, findsNothing);
  });

  for (final locale in ['en', 'es', 'ca']) {
    testWidgets('the sheet follows the language ($locale)', (tester) async {
      final store = InMemoryWhatsNewRepository(last: 17);
      await open(tester, store: store, notes: {18: notes18}, locale: locale);
      final t = l10nOf(locale);
      expect(find.text(t.whatsNewTitle), findsOneWidget);
      expect(find.text(t.whatsNewDone), findsOneWidget);
      expect(find.text(notes18.linesFor(locale).single), findsOneWidget);
    });
  }

  testWidgets('a language without lines shows the English ones', (
    tester,
  ) async {
    final store = InMemoryWhatsNewRepository(last: 17);
    await open(
      tester,
      store: store,
      notes: {18: WhatsNewNotes.parse('{"en":["Only English"]}')!},
      locale: 'es',
    );
    expect(find.text('Only English'), findsOneWidget);
    expect(find.text(l10nOf('es').whatsNewTitle), findsOneWidget);
  });

  testWidgets('wide windows show a dialog, narrow ones a bottom sheet', (
    tester,
  ) async {
    await open(
      tester,
      store: InMemoryWhatsNewRepository(last: 17),
      notes: {18: notes18},
      width: 1100,
    );
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    await tester.tap(find.text(l10nOf('en').whatsNewDone));
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox());
    await open(
      tester,
      store: InMemoryWhatsNewRepository(last: 17),
      notes: {18: notes18},
    );
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
  });
}
