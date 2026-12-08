import 'package:blackholecast/ui/theme/bhc_theme.dart';
import 'package:blackholecast/ui/theme/bhc_tokens.dart';
import 'package:blackholecast/ui/theme/bhc_typography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('the standard families are Space Grotesk and the platform sans', () {
    expect(BhcTypography.standard.display, BhcType.display);
    expect(BhcTypography.standard.body, isNull);
    expect(BhcTheme.dark().extension<BhcTypography>(), BhcTypography.standard);
  });

  for (final build in [BhcTheme.dark, BhcTheme.light]) {
    test('the text theme follows the families the theme is built with', () {
      const mono = BhcTypography(display: 'Mono', body: 'MonoBody');
      final theme = build(typography: mono);
      final t = theme.textTheme;
      expect(theme.extension<BhcTypography>(), mono);
      for (final s in [t.displayLarge, t.headlineSmall, t.titleLarge]) {
        expect(s!.fontFamily, 'Mono');
      }
      for (final s in [t.bodyLarge, t.labelLarge, t.titleMedium]) {
        expect(s!.fontFamily, 'MonoBody');
      }
    });
  }

  testWidgets('components read the family of the ambient theme', (
    tester,
  ) async {
    String? family;
    await tester.pumpWidget(
      MaterialApp(
        theme: BhcTheme.dark(typography: const BhcTypography(display: 'Mono')),
        home: Builder(
          builder: (context) {
            family = BhcTypography.of(context).display;
            return const SizedBox();
          },
        ),
      ),
    );
    expect(family, 'Mono');
  });
}
