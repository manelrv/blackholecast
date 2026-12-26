import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/you/you_screen.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_external_link_opener.dart';
import '../../support/fake_history_repository.dart';
import '../../support/fake_listening_stats_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

void main() {
  const kofi = 'https://ko-fi.com/blackholecast';
  const cardKey = ValueKey('you-support-card');

  Future<FakeExternalLinkOpener> pump(
    WidgetTester tester,
    TargetPlatform platform, {
    String locale = 'en',
  }) async {
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final opener = FakeExternalLinkOpener();
    final List<Override> overrides = [
      externalLinkOpenerProvider.overrideWithValue(opener),
    ];
    await pumpApp(
      tester,
      FakePodcastRepository(),
      history: FakeHistoryRepository(),
      stats: FakeListeningStatsRepository(),
      locale: locale,
      overrides: overrides,
    );
    await openTab(tester, ShellTab.you);
    return opener;
  }

  for (final p in [TargetPlatform.windows, TargetPlatform.linux]) {
    testWidgets('$p: the card shows its text and opens Ko-fi', (tester) async {
      final opener = await pump(tester, p);
      expect(find.byKey(cardKey), findsOneWidget);
      for (final text in [
        'BlackholeCast is free and ad-free',
        'It is kept going by the people who use it. If it is useful to you, '
            'you can support it; it unlocks nothing.',
        'Support on Ko-fi',
      ]) {
        expect(
          find.descendant(of: find.byKey(cardKey), matching: find.text(text)),
          findsOneWidget,
        );
      }
      expect(find.byIcon(Icons.favorite_border), findsOneWidget);
      expect(find.byIcon(Icons.open_in_new), findsOneWidget);
      // Above the App group.
      expect(
        tester.getTopLeft(find.byKey(cardKey)).dy,
        lessThan(tester.getTopLeft(find.text('App')).dy),
      );
      expect(opener.opened, isEmpty);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Support on Ko-fi'));
      await tester.pump();
      expect(opener.opened, [kofi]);
    });
  }

  for (final p in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
  ]) {
    testWidgets('$p: no support card', (tester) async {
      await pump(tester, p);
      expect(find.byKey(cardKey), findsNothing);
      expect(find.text('BlackholeCast is free and ad-free'), findsNothing);
      expect(find.byType(YouScreen), findsOneWidget);
    });
  }

  for (final (lang, title, button) in [
    ('es', 'BlackholeCast es gratis y sin anuncios', 'Apoyar en Ko-fi'),
    ('ca', 'BlackholeCast és gratuït i sense anuncis', 'Donar suport a Ko-fi'),
  ]) {
    testWidgets('$lang: the card is translated', (tester) async {
      await pump(tester, TargetPlatform.linux, locale: lang);
      expect(find.text(title), findsOneWidget);
      expect(find.text(button), findsOneWidget);
    });
  }

  testWidgets('a narrow width keeps the title and body fully visible', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(tester, TargetPlatform.windows);
    expect(tester.takeException(), isNull);
    final title = find.text('BlackholeCast is free and ad-free');
    expect(title, findsOneWidget);
    final card = tester.getRect(find.byKey(cardKey));
    expect(card.right, lessThanOrEqualTo(320));
    expect(tester.getRect(title).right, lessThanOrEqualTo(card.right));
  });
}
