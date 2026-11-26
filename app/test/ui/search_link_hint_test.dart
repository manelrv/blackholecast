import 'package:blackholecast/ui/add_podcast/link_guide_sheet.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_podcast_repository.dart';
import '../support/fake_search_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));
final field = find.byKey(const ValueKey('search-field'));
final hint = find.byKey(const ValueKey('search-link-hint'));
final how = find.byKey(const ValueKey('search-link-hint-how'));
final paste = find.byKey(const ValueKey('search-link-hint-paste'));
final guide = find.byKey(const ValueKey('link-guide'));

Future<FakePodcastRepository> open(
  WidgetTester tester, {
  List<SearchResult> results = const [],
}) async {
  final repo = FakePodcastRepository();
  await pumpApp(
    tester,
    repo,
    overrides: [
      searchRepositoryProvider.overrideWithValue(FakeSearchRepository(results)),
    ],
  );
  await openTab(tester, ShellTab.search);
  return repo;
}

Future<void> search(WidgetTester tester, String text) async {
  await tester.enterText(field, text);
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}

/// Fakes the system clipboard with [text] (null = empty).
void fakeClipboard(WidgetTester tester, String? text) {
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async => call.method == 'Clipboard.getData'
        ? (text == null ? null : <String, dynamic>{'text': text})
        : null,
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
}

void main() {
  testWidgets('empty results show the hint card with How? and Paste link', (
    tester,
  ) async {
    await open(tester);
    await search(tester, 'zzz');

    expect(find.text(l10n.searchNoResultsFor('zzz')), findsOneWidget);
    expect(
      find.descendant(of: hint, matching: find.text(l10n.searchLinkHint)),
      findsOneWidget,
    );
    expect(find.text(l10n.searchLinkHintHow), findsOneWidget);
    expect(find.text(l10n.searchLinkHintPaste), findsOneWidget);
  });

  testWidgets('non-empty results end with a quiet hint row, no buttons', (
    tester,
  ) async {
    await open(tester, results: [resultOf('Alpha')]);
    await search(tester, 'alpha');

    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text(l10n.searchLinkHint), findsOneWidget);
    expect(find.text(l10n.searchLinkHintHow), findsOneWidget);
    expect(find.text(l10n.searchLinkHintPaste), findsNothing);
    expect(
      tester.getTopLeft(find.text(l10n.searchLinkHint)).dy,
      greaterThan(tester.getTopLeft(find.text('Alpha')).dy),
    );
  });

  testWidgets('no hint before typing', (tester) async {
    await open(tester);
    expect(hint, findsNothing);
  });

  testWidgets('How? opens the guide without the index line', (tester) async {
    await open(tester);
    await search(tester, 'zzz');
    await tester.tap(how);
    await tester.pumpAndSettle();

    expect(guide, findsOneWidget);
    expect(find.text(l10n.linkGuideTitle), findsOneWidget);
    expect(
      find.text(
        'On iVoox: open the podcast → Share → Copy link → paste it in Search.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        "On other websites: copy the address of the podcast's page from your "
        'browser and paste it in Search.',
      ),
      findsOneWidget,
    );
    expect(
      find.text("You can also paste the podcast's RSS feed address."),
      findsOneWidget,
    );
    expect(submitsToIndex, isFalse);
    expect(find.text(l10n.linkGuideSubmitToIndex), findsNothing);
  });

  testWidgets('the guide shows the index line when enabled', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: LinkGuide(showIndexLine: true)),
      ),
    );
    expect(find.text(l10n.linkGuideSubmitToIndex), findsOneWidget);
    expect(
      l10n.linkGuideSubmitToIndex,
      "When you add a podcast that isn't in the open podcast index yet, "
      'BlackholeCast can add it there so others can find it too.',
    );
  });

  testWidgets('Paste link with a URL on the clipboard adds it', (tester) async {
    final repo = await open(tester);
    await search(tester, 'zzz');
    fakeClipboard(tester, 'https://example.com/feed.xml');
    await tester.tap(paste);
    await tester.pumpAndSettle();

    expect(repo.subscribeCalls, hasLength(1));
    expect(
      repo.subscribeCalls.single.feedUrl.toString(),
      'https://example.com/feed.xml',
    );
    expect(find.text(l10n.searchPasteLinkFirst), findsNothing);
  });

  for (final text in <String?>[null, 'hello there', 'ftp://example.com/a']) {
    testWidgets('Paste link with "$text" on the clipboard only warns', (
      tester,
    ) async {
      final repo = await open(tester);
      await search(tester, 'zzz');
      fakeClipboard(tester, text);
      await tester.tap(paste);
      await tester.pumpAndSettle();

      expect(repo.subscribeCalls, isEmpty);
      expect(find.text(l10n.searchPasteLinkFirst), findsOneWidget);
      expect(tester.widget<TextField>(field).controller?.text, 'zzz');
    });
  }
}
