import 'package:blackholecast/app/startup_error.dart';
import 'package:material_ui/material_ui.dart' show Locale, Scrollable, Size;
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a long error scrolls instead of overflowing a small window', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      StartupErrorApp(error: StateError('object ' * 2000)),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(Scrollable), findsWidgets);
  });

  testWidgets('shows a readable error with the failure, not a blank window', (
    tester,
  ) async {
    await tester.pumpWidget(
      const StartupErrorApp(error: 'index transcript_lines_episode exists'),
    );
    await tester.pumpAndSettle();
    expect(find.text('BlackholeCast could not start'), findsOneWidget);
    expect(find.textContaining('could not open its data'), findsOneWidget);
    expect(find.text('index transcript_lines_episode exists'), findsOneWidget);
  });

  for (final (code, title) in [
    ('es', 'BlackholeCast no pudo iniciarse'),
    ('ca', 'BlackholeCast no s’ha pogut iniciar'),
  ]) {
    testWidgets('speaks $code', (tester) async {
      tester.platformDispatcher.localesTestValue = [Locale(code)];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      await tester.pumpWidget(const StartupErrorApp(error: 'x'));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
    });
  }
}
