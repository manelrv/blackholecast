import 'package:blackholecast/ui/theme/bhc_colors.dart';
import 'package:blackholecast/ui/theme/bhc_theme.dart';
import 'package:blackholecast/ui/theme/bhc_tokens.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('tokens match the artboard values', () {
    expect(BhcTokens.dark.background, const Color(0xFF05060A));
    expect(BhcTokens.dark.surface, const Color(0xFF0C0E15));
    expect(BhcTokens.dark.raised, const Color(0xFF131724));
    expect(BhcTokens.dark.hairline, const Color(0xFF2A3043));
    expect(BhcTokens.dark.text, const Color(0xFFEEF0F6));
    expect(BhcTokens.dark.muted, const Color(0xFFA3ABC0));
    expect(BhcTokens.dark.corona, const Color(0xFFFFB454));
    expect(BhcTokens.light.background, const Color(0xFFF6F1E7));
    expect(BhcTokens.light.corona, const Color(0xFF985000));
    expect(BhcTokens.light.text, const Color(0xFF14120F));
  });

  test('the app follows the system, both themes defined', () {
    expect(bhcThemeMode, ThemeMode.system);
  });

  for (final dark in [true, false]) {
    final name = dark ? 'dark' : 'light';
    final palette = dark ? BhcTokens.dark : BhcTokens.light;
    final theme = dark ? BhcTheme.dark() : BhcTheme.light();

    group(name, () {
      test('builds with token colors', () {
        expect(theme.brightness, dark ? Brightness.dark : Brightness.light);
        expect(theme.colorScheme.surface, palette.background);
        expect(theme.scaffoldBackgroundColor, palette.background);
        expect(theme.colorScheme.primary, palette.corona);
        expect(theme.colorScheme.onSurface, palette.text);
        expect(theme.colorScheme.onSurfaceVariant, palette.muted);
        expect(theme.colorScheme.outline, palette.hairline);
      });

      test('Space Grotesk for display, headline and title large; sans for '
          'body', () {
        final t = theme.textTheme;
        for (final s in [
          t.displayLarge,
          t.displayMedium,
          t.headlineMedium,
          t.titleLarge,
        ]) {
          expect(s!.fontFamily, 'SpaceGrotesk');
          expect(s.fontFamily, BhcType.display);
          expect(s.fontStyle, isNot(FontStyle.italic));
        }
        expect(t.bodyLarge!.fontFamily, isNot(BhcType.display));
        expect(t.labelLarge!.fontFamily, isNot(BhcType.display));
      });

      test('section header (title large) is Medium, not italic, tight', () {
        final s = theme.textTheme.titleLarge!;
        expect(s.fontWeight, FontWeight.w500);
        expect(s.fontStyle, isNot(FontStyle.italic));
        expect(s.letterSpacing, lessThan(0));
      });

      test('ring track is more visible than a hairline', () {
        final c = dark ? BhcColors.dark : BhcColors.light;
        expect(c.ringTrack.a, lessThan(1));
        expect(c.ringTrack, isNot(palette.hairline));
        expect(c.ringTrack.a, closeTo(BhcTokens.ringTrackAlpha, 0.01));
      });

      test('AppBar is flat with the Space Grotesk title', () {
        final bar = theme.appBarTheme;
        expect(bar.elevation, 0);
        expect(bar.scrolledUnderElevation, 0);
        expect(bar.backgroundColor, palette.background);
        expect(bar.titleTextStyle!.fontFamily, BhcType.display);
      });

      test('Divider is a 1 px hairline', () {
        expect(theme.dividerTheme.color, palette.hairline);
        expect(theme.dividerTheme.thickness, BhcStroke.hairline);
      });

      test('amber only for the primary action and progress', () {
        final filled = theme.filledButtonTheme.style!.backgroundColor!.resolve(
          {},
        );
        expect(filled, palette.corona);
        expect(theme.progressIndicatorTheme.color, palette.corona);
        expect(theme.sliderTheme.activeTrackColor, palette.text);
      });

      test('extensions carry glow, ring and motion', () {
        final c = theme.extension<BhcColors>()!;
        expect(c.ring, palette.corona);
        expect(c.hairline, palette.hairline);
        expect(c.text, palette.text);
        expect(c.muted, palette.muted);
        expect(c.glow, palette.glow);
        expect(
          theme.extension<BhcMotion>()!.drift,
          const Duration(seconds: 60),
        );
      });
    });
  }

  testWidgets('themed Divider and AppBar render with the tokens', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: BhcTheme.dark(),
        home: Scaffold(
          appBar: AppBar(title: const Text('Title')),
          body: const Divider(),
        ),
      ),
    );
    final title = tester.widget<DefaultTextStyle>(
      find
          .ancestor(
            of: find.text('Title'),
            matching: find.byType(DefaultTextStyle),
          )
          .first,
    );
    expect(title.style.fontFamily, BhcType.display);
    expect(tester.getSize(find.byType(Divider)).height, BhcStroke.hairline);
    expect(
      tester
          .widget<Material>(
            find
                .descendant(
                  of: find.byType(AppBar),
                  matching: find.byType(Material),
                )
                .first,
          )
          .color,
      BhcTokens.dark.background,
    );
  });
}
