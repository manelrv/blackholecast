import 'package:material_ui/material_ui.dart';

import 'bhc_colors.dart';
import 'bhc_effects.dart';
import 'bhc_shapes.dart';
import 'bhc_theme_file.dart';
import 'bhc_tokens.dart';
import 'bhc_typography.dart';

/// Theme mode of the app. Both themes are defined; dark is the designed
/// default, and the app follows the system setting so a user on light gets
/// the light variant.
const ThemeMode bhcThemeMode = ThemeMode.system;

/// Builds the app themes from the Event edition tokens.
abstract final class BhcTheme {
  static ThemeData dark({
    BhcShapes shapes = BhcShapes.standard,
    BhcTypography typography = BhcTypography.standard,
    BhcEffects effects = BhcEffects.standard,
    BhcMotion motion = BhcMotion.standard,
  }) => _build(
    BhcTokens.dark,
    Brightness.dark,
    BhcColors.dark,
    shapes,
    typography,
    effects,
    motion,
  );
  static ThemeData light({
    BhcShapes shapes = BhcShapes.standard,
    BhcTypography typography = BhcTypography.standard,
    BhcEffects effects = BhcEffects.light,
    BhcMotion motion = BhcMotion.standard,
  }) => _build(
    BhcTokens.light,
    Brightness.light,
    BhcColors.light,
    shapes,
    typography,
    effects,
    motion,
  );

  /// The [brightness] variant of a theme file (see [BhcThemeFile]).
  static ThemeData fromFile(BhcThemeFile file, Brightness brightness) {
    final v = brightness == Brightness.dark ? file.dark : file.light;
    return _build(
      v.palette,
      brightness,
      BhcColors.fromPalette(v.palette, glowOpacity: v.glowOpacity),
      file.shapes,
      file.typography,
      v.effects,
      file.motion,
    );
  }

  static ThemeData _build(
    BhcPalette p,
    Brightness brightness,
    BhcColors colors,
    BhcShapes shapes,
    BhcTypography typography,
    BhcEffects effects,
    BhcMotion motion,
  ) {
    final isDark = brightness == Brightness.dark;

    // Amber (primary) is used sparingly: ring, progress and the primary
    // action. Selection and focus use the text color (see component themes).
    final scheme = ColorScheme(
      brightness: brightness,
      primary: p.corona,
      onPrimary: p.onCorona,
      secondary: p.text,
      onSecondary: p.background,
      tertiary: p.muted,
      onTertiary: p.background,
      error: isDark ? const Color(0xFFFF8A80) : const Color(0xFFB3261E),
      onError: isDark ? const Color(0xFF1A0504) : const Color(0xFFFFFDF8),
      surface: p.background,
      onSurface: p.text,
      onSurfaceVariant: p.muted,
      surfaceDim: p.background,
      surfaceBright: p.raised,
      surfaceContainerLowest: p.background,
      surfaceContainerLow: p.surface,
      surfaceContainer: p.surface,
      surfaceContainerHigh: p.raised,
      surfaceContainerHighest: p.raised,
      outline: p.hairline,
      outlineVariant: p.hairline,
      secondaryContainer: p.raised,
      onSecondaryContainer: p.text,
      primaryContainer: p.raised,
      onPrimaryContainer: p.text,
      inverseSurface: p.text,
      onInverseSurface: p.background,
      inversePrimary: p.corona,
      shadow: const Color(0xFF000000),
      scrim: const Color(0xFF000000),
      surfaceTint: const Color(0x00000000),
    );

    final text = _textTheme(p, typography);
    const hairline = BorderSide(width: BhcStroke.hairline);
    final line = hairline.copyWith(color: p.hairline);

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: p.background,
      canvasColor: p.background,
      dividerColor: p.hairline,
      splashFactory: NoSplash.splashFactory,
      textTheme: text,
      extensions: <ThemeExtension<dynamic>>[
        colors,
        motion,
        shapes,
        typography,
        effects,
      ],
      appBarTheme: AppBarThemeData(
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: p.background,
        surfaceTintColor: const Color(0x00000000),
        foregroundColor: p.text,
        centerTitle: false,
        titleTextStyle: text.titleLarge,
        iconTheme: IconThemeData(color: p.text),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: p.text,
        textColor: p.text,
        subtitleTextStyle: text.bodyMedium?.copyWith(color: p.muted),
        contentPadding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
        minVerticalPadding: BhcSpacing.sm,
      ),
      dividerTheme: DividerThemeData(
        color: p.hairline,
        thickness: BhcStroke.hairline,
        space: BhcStroke.hairline,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.raised,
        contentTextStyle: text.bodyMedium,
        actionTextColor: p.text,
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        shape: RoundedRectangleBorder(
          side: line,
          borderRadius: BorderRadius.circular(shapes.card),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: const Color(0x00000000),
        modalBackgroundColor: p.surface,
        elevation: 0,
        showDragHandle: true,
        dragHandleColor: p.hairline,
        shape: RoundedRectangleBorder(
          side: line,
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(shapes.mini),
          ),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: const Color(0x00000000),
        elevation: 0,
        titleTextStyle: text.titleLarge,
        shape: RoundedRectangleBorder(
          side: line,
          borderRadius: BorderRadius.circular(shapes.mini),
        ),
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 3,
        activeTrackColor: p.text,
        inactiveTrackColor: p.hairline,
        thumbColor: p.text,
        overlayColor: p.text.withValues(alpha: 0.12),
        trackShape: const RectangularSliderTrackShape(),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: p.background,
        selectedColor: p.raised,
        side: line,
        labelStyle: text.labelLarge,
        checkmarkColor: p.text,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(shapes.card),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          side: WidgetStatePropertyAll(line),
          foregroundColor: WidgetStatePropertyAll(p.text),
          backgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? p.raised : null,
          ),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: p.background,
        surfaceTintColor: const Color(0x00000000),
        indicatorColor: const Color(0x00000000),
        elevation: 0,
        height: 64,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (s) => text.labelMedium?.copyWith(
            color: s.contains(WidgetState.selected) ? p.text : p.muted,
            fontWeight: s.contains(WidgetState.selected)
                ? FontWeight.w600
                : FontWeight.w400,
          ),
        ),
        iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(
            color: s.contains(WidgetState.selected) ? p.text : p.muted,
          ),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: p.background,
        indicatorColor: const Color(0x00000000),
        elevation: 0,
        selectedLabelTextStyle: text.labelMedium?.copyWith(
          color: p.text,
          fontWeight: FontWeight.w600,
        ),
        unselectedLabelTextStyle: text.labelMedium?.copyWith(color: p.muted),
        selectedIconTheme: IconThemeData(color: p.text),
        unselectedIconTheme: IconThemeData(color: p.muted),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: p.text,
          minimumSize: const Size.square(BhcSpacing.touch),
        ),
      ),
      // Amber only for the primary action.
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.corona,
          foregroundColor: p.onCorona,
          minimumSize: const Size(BhcSpacing.touch, BhcSpacing.touch),
          textStyle: text.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: p.text),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(foregroundColor: p.text, side: line),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: p.corona,
        linearTrackColor: p.hairline,
        circularTrackColor: p.hairline,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? p.background : p.muted,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? p.text : p.raised,
        ),
        trackOutlineColor: WidgetStatePropertyAll(p.hairline),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? p.text : null,
        ),
        checkColor: WidgetStatePropertyAll(p.background),
        side: BorderSide(color: p.muted, width: 1.5),
      ),
      radioTheme: RadioThemeData(fillColor: WidgetStatePropertyAll(p.text)),
      focusColor: p.text.withValues(alpha: 0.12),
      hoverColor: p.text.withValues(alpha: 0.07),
    );
  }

  static TextTheme _textTheme(BhcPalette p, BhcTypography typography) {
    TextStyle display(
      double size,
      double height, {
      double ls = 0,
      FontWeight w = BhcType.medium,
    }) => TextStyle(
      fontFamily: typography.display,
      fontSize: size,
      height: height / size,
      letterSpacing: ls,
      fontWeight: w,
      color: p.text,
    );
    TextStyle sans(double size, double height, FontWeight w, {double ls = 0}) =>
        TextStyle(
          fontFamily: typography.body,
          fontSize: size,
          height: height / size,
          letterSpacing: ls,
          fontWeight: w,
          color: p.text,
        );

    return TextTheme(
      // Masthead 42/44, display 31/34.
      displayLarge: display(42, 44, ls: -0.42, w: FontWeight.w700),
      displayMedium: display(31, 34, ls: -0.31),
      displaySmall: display(26, 30, ls: -0.26),
      headlineLarge: display(31, 34, ls: -0.31),
      headlineMedium: display(26, 30, ls: -0.26),
      headlineSmall: display(22, 26, ls: -0.2),
      // Section head 19/23.
      titleLarge: display(19, 23, ls: -0.2),
      titleMedium: sans(16, 22, FontWeight.w600),
      titleSmall: sans(14, 20, FontWeight.w600),
      bodyLarge: sans(15, 22, FontWeight.w400),
      bodyMedium: sans(14, 20, FontWeight.w400),
      bodySmall: sans(12, 16, FontWeight.w400).copyWith(color: p.muted),
      labelLarge: sans(13, 18, FontWeight.w600),
      labelMedium: sans(12, 16, FontWeight.w600),
      // Kicker: 11/14 caps +0.18em (apply upper-casing at the call site).
      labelSmall: sans(
        11,
        14,
        FontWeight.w600,
        ls: 1.98,
      ).copyWith(color: p.muted),
    );
  }
}
