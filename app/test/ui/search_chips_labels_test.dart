import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';
import 'search_groups_test.dart' as phone;

void main() {
  for (final (locale, labels) in [
    ('en', ['All', 'Podcasts', 'Episodes', 'Radio']),
    ('es', ['Todo', 'Podcasts', 'Episodios', 'Radio']),
    ('ca', ['Tot', 'Pòdcasts', 'Episodis', 'Ràdio']),
  ]) {
    testWidgets('$locale: the Search screen has four ordered filter chips', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      await pumpApp(
        tester,
        FakePodcastRepository([phone.alpha]),
        tab: ShellTab.search,
        locale: locale,
        searchService: phone.serviceOf(),
      );
      await phone.typeAndSearch(tester, 'alpha');
      final chips = tester.widgetList<ChoiceChip>(find.byType(ChoiceChip));
      expect([for (final c in chips) (c.label as Text).data], labels);
    });
  }
}
