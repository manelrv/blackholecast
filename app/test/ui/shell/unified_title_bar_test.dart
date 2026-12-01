import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/library/library_screen.dart';
import 'package:blackholecast/ui/podcast/podcast_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_account_repository.dart';
import '../../support/fake_desktop_window.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_recent_searches_repository.dart';
import '../../support/fake_search_repository.dart';
import '../../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));
final alpha = podcastOf('Alpha', episodes: [episodeOf('Pilot')]);

final bar = find.byKey(const ValueKey('top-bar'));
final barField = find.byKey(const ValueKey('top-bar-search'));
final back = find.byKey(const ValueKey('top-bar-back'));
final forward = find.byKey(const ValueKey('top-bar-forward'));
final account = find.byKey(const ValueKey('top-bar-account'));
final alphaRow = find
    .descendant(of: find.byType(LibraryScreen), matching: find.text('Alpha'))
    .first;
final inScreenField = find.byKey(const ValueKey('search-field'));

const withBar = PlatformServices(
  nativeAudioEngine: false,
  androidEffects: false,
  backgroundRefresh: false,
  quickActions: false,
  appIntents: false,
  windowControls: false,
  homeWidget: false,
  desktopWindow: true,
  menuBar: false,
  unifiedTitleBar: true,
  onDeviceTranscription: false,
);

Future<FakeDesktopWindow> pump(
  WidgetTester tester, {
  double width = 1300,
  bool enabled = true,
  FakeSearchRepository? search,
  FakeAccountRepository? accounts,
  ShellTab tab = ShellTab.library,
  List<String> recents = const [],
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 900);
  addTearDown(tester.view.reset);
  final window = FakeDesktopWindow();
  await pumpApp(
    tester,
    FakePodcastRepository([alpha]),
    tab: tab,
    recentSearches: FakeRecentSearchesRepository(recents),
    overrides: [
      if (enabled) platformServicesProvider.overrideWithValue(withBar),
      desktopWindowProvider.overrideWithValue(window),
      searchRepositoryProvider.overrideWithValue(
        search ?? FakeSearchRepository([resultOf('Zeta')]),
      ),
      if (accounts != null)
        accountRepositoryProvider.overrideWithValue(accounts),
    ],
  );
  return window;
}

void main() {
  testWidgets('the bar shows with the flag on, at wide and compact widths', (
    tester,
  ) async {
    await pump(tester);
    expect(bar, findsOneWidget);
    expect(tester.getSize(bar).height, 52);
    expect(tester.getSize(bar).width, 1300);
    expect(tester.getTopLeft(find.byKey(const ValueKey('sidebar'))).dy, 52);
    expect(tester.getSize(barField).width, lessThanOrEqualTo(520));
    expect(back, findsOneWidget);
    expect(forward, findsOneWidget);
    expect(account, findsOneWidget);

    await pump(tester, width: 420);
    expect(bar, findsOneWidget);
    expect(barField, findsOneWidget);
  });

  testWidgets('with the flag off there is no bar', (tester) async {
    await pump(tester, enabled: false);
    expect(bar, findsNothing);
    expect(barField, findsNothing);
  });

  testWidgets('back and forward walk the destination stack; a new push '
      'clears forward', (tester) async {
    await pump(tester);
    expect(tester.widget<IconButton>(back).onPressed, isNull);
    expect(tester.widget<IconButton>(forward).onPressed, isNull);

    await tester.tap(alphaRow);
    await tester.pumpAndSettle();
    expect(find.byType(PodcastScreen), findsOneWidget);
    expect(tester.widget<IconButton>(back).onPressed, isNotNull);

    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.byType(PodcastScreen), findsNothing);
    expect(tester.widget<IconButton>(forward).onPressed, isNotNull);

    await tester.tap(forward);
    await tester.pumpAndSettle();
    expect(find.byType(PodcastScreen), findsOneWidget);
    expect(tester.widget<IconButton>(forward).onPressed, isNull);

    // Back again, then a different push: forward is gone.
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(forward).onPressed, isNotNull);
    await tester.tap(alphaRow);
    await tester.pumpAndSettle();
    expect(find.byType(PodcastScreen), findsOneWidget);
    expect(tester.widget<IconButton>(forward).onPressed, isNull);
  });

  testWidgets('typing in the bar does not open the Search destination (the '
      'panel answers, see search_panel_test)', (tester) async {
    final search = FakeSearchRepository([resultOf('Zeta')]);
    await pump(tester, search: search, tab: ShellTab.home);
    await tester.enterText(barField, 'zeta');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-title')), findsNothing);
    expect(find.byKey(const ValueKey('search-panel')), findsOneWidget);
  });

  testWidgets('with the Search destination open, typing in the bar searches '
      'in place: no panel, no field of its own', (tester) async {
    final search = FakeSearchRepository([resultOf('Zeta')]);
    await pump(tester, search: search, tab: ShellTab.search);
    await tester.enterText(barField, 'zeta');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(search.queries, ['zeta']);
    expect(find.text('Zeta'), findsOneWidget);
    expect(inScreenField, findsNothing);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byKey(const ValueKey('search-title')), findsOneWidget);
    expect(find.byKey(const ValueKey('search-panel')), findsNothing);
  });

  testWidgets('Enter in the bar searches at once; a pasted link opens the '
      'add card; Escape clears', (tester) async {
    final search = FakeSearchRepository([resultOf('Zeta')]);
    await pump(tester, search: search);
    await tester.tap(barField);
    await tester.enterText(barField, 'zeta');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(search.queries, ['zeta']);

    await tester.enterText(barField, 'https://feeds.example/show.xml');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-url-card')), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(barField).controller!.text, '');
    expect(find.byKey(const ValueKey('search-url-card')), findsNothing);
  });

  testWidgets('a recent search fills the bar', (tester) async {
    final search = FakeSearchRepository([resultOf('Zeta')]);
    await pump(tester, search: search, tab: ShellTab.search, recents: ['zeta']);
    await tester.tap(find.byKey(const ValueKey('recent-zeta')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(barField).controller!.text, 'zeta');
    expect(search.queries, ['zeta']);
    expect(find.text('Zeta'), findsOneWidget);
  });

  testWidgets('the account button opens You', (tester) async {
    await pump(tester, tab: ShellTab.home);
    await tester.tap(account);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('you-title')), findsOneWidget);
  });

  testWidgets('the account button shows the initial when signed in, with the '
      'sync status beside it', (tester) async {
    await pump(
      tester,
      accounts: FakeAccountRepository(const SignedIn(email: 'ana@example.com')),
    );
    expect(
      find.descendant(of: account, matching: find.text('A')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('top-bar-sync')), findsOneWidget);
  });

  testWidgets('the empty area drags the window; double tap zooms; buttons and '
      'the field do not drag', (tester) async {
    final window = await pump(tester);
    final empty = tester.getTopLeft(bar) + const Offset(20, 26);
    await tester.dragFrom(empty, const Offset(40, 0));
    await tester.pump();
    expect(window.calls, ['startDrag']);

    window.calls.clear();
    await tester.tapAt(empty);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(empty);
    await tester.pumpAndSettle();
    expect(window.calls, ['zoom']);

    window.calls.clear();
    await tester.drag(back, const Offset(30, 0));
    await tester.drag(barField, const Offset(30, 0));
    await tester.drag(account, const Offset(-30, 0));
    await tester.pump();
    expect(window.calls, isNot(contains('startDrag')));
  });

  testWidgets('the search shortcut focuses the bar field', (tester) async {
    await pump(tester, tab: ShellTab.home);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
    container.read(searchFocusRequestProvider.notifier).request();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(barField).focusNode!.hasFocus, isTrue);
  });
}
