import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/widgets/screen_header.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _pump(WidgetTester tester, double width) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 600);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: ScreenHeader(
          title: 'Home',
          titleKey: const ValueKey('t'),
          date: DateTime(2026, 11, 27),
          dateKey: const ValueKey('d'),
        ),
      ),
    ),
  );
}

void main() {
  for (final width in [390.0, 920.0, 1400.0]) {
    testWidgets('the date line ends at the header edge ($width wide)', (
      tester,
    ) async {
      await _pump(tester, width);
      final header = tester.getRect(find.byType(ScreenHeader));
      final date = tester.getRect(find.byKey(const ValueKey('d')));
      final title = tester.getRect(find.byKey(const ValueKey('t')));
      // The text's own box, not a half-width slot: it hugs the right edge
      // (the edge padding apart), whatever the width.
      expect(header.right - date.right, lessThanOrEqualTo(24));
      expect(date.left, greaterThan(title.right));
    });
  }
}
