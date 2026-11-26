import 'package:blackholecast/domain/feed_submission.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/add_podcast/link_guide_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_podcast_repository.dart';
import '../../support/fake_search_repository.dart';
import '../../support/pump_app.dart';

final field = find.byKey(const ValueKey('search-field'));

class Calls {
  final urls = <Uri>[];
  final withCredentials = <bool>[];
  SubmitResult? answer = SubmitResult.submitted;
}

FeedSubmitter submitterFor(Calls calls) => _Recording(calls);

class _Recording extends FeedSubmitter {
  _Recording(this.calls)
    : super(
        accessToken: () async => null,
        hasStoredCredentials: (_) async => false,
        send: (_, _) async => SubmitResult.known,
      );
  final Calls calls;

  @override
  Future<SubmitResult?> submit(
    Uri feedUrl, {
    bool withCredentials = false,
  }) async {
    calls.urls.add(feedUrl);
    calls.withCredentials.add(withCredentials);
    return calls.answer;
  }
}

Future<Calls> open(
  WidgetTester tester, {
  List<SearchResult> results = const [],
  bool thanks = true,
}) async {
  final calls = Calls();
  await pumpApp(
    tester,
    FakePodcastRepository(),
    overrides: [
      searchRepositoryProvider.overrideWithValue(FakeSearchRepository(results)),
      feedSubmitterProvider.overrideWithValue(submitterFor(calls)),
      submitThanksEnabledProvider.overrideWithValue(thanks),
    ],
  );
  await openTab(tester, ShellTab.search);
  return calls;
}

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  testWidgets('add by link submits the feed once, with a thanks SnackBar', (
    tester,
  ) async {
    final calls = await open(tester);
    await tester.enterText(field, 'https://feeds.example/show.xml');
    await tester.pump();
    await tester.tap(find.text(l10n.searchAddButton));
    await tester.pumpAndSettle();

    expect(calls.urls.map((u) => u.toString()), [
      'https://feeds.example/show.xml',
    ]);
    expect(calls.withCredentials, [false]);
    expect(find.text(l10n.submitThanks), findsOneWidget);
  });

  testWidgets('no SnackBar when the thanks switch is off', (tester) async {
    final calls = await open(tester, thanks: false);
    await tester.enterText(field, 'https://feeds.example/show.xml');
    await tester.pump();
    await tester.tap(find.text(l10n.searchAddButton));
    await tester.pumpAndSettle();

    expect(calls.urls, hasLength(1));
    expect(find.text(l10n.submitThanks), findsNothing);
  });

  testWidgets('no SnackBar when the feed was already known', (tester) async {
    final calls = await open(tester);
    calls.answer = SubmitResult.known;
    await tester.enterText(field, 'https://feeds.example/show.xml');
    await tester.pump();
    await tester.tap(find.text(l10n.searchAddButton));
    await tester.pumpAndSettle();

    expect(find.text(l10n.submitThanks), findsNothing);
  });

  testWidgets('private feed with a login is reported as carrying credentials', (
    tester,
  ) async {
    final calls = await open(tester);
    await tester.enterText(field, 'https://feeds.example/private.xml');
    await tester.pump();
    await tester.tap(find.byType(SwitchListTile));
    await tester.pump();
    await tester.tap(find.text(l10n.searchAddButton));
    await tester.pumpAndSettle();

    expect(calls.withCredentials, [true]);
  });

  testWidgets('following a search result never submits', (tester) async {
    final calls = await open(tester, results: [resultOf('Alpha')]);
    await tester.enterText(field, 'alpha');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(OutlinedButton).first);
    await tester.pumpAndSettle();

    expect(calls.urls, isEmpty);
    expect(find.text(l10n.submitThanks), findsNothing);
  });
}
