import 'dart:ui' show Color, FontWeight;

import 'package:flutter/animation.dart' show Cubic, Curve;

/// Raw design tokens from `design/visual-directions/04-event-edition.html`
/// (source of truth: `design/system.md`). Names match the artboard.
///
/// Dark is the designed default; light is a variant on warm paper.
class BhcPalette {
  const BhcPalette({
    required this.background,
    required this.surface,
    required this.raised,
    required this.hairline,
    required this.text,
    required this.muted,
    required this.corona,
    required this.onCorona,
    required this.glow,
  });

  /// Page background (artboard "void" / "paper").
  final Color background;
  final Color surface;
  final Color raised;
  final Color hairline;

  /// Primary text / ink (artboard "starlight" / "ink").
  final Color text;

  /// Secondary text (artboard "dust").
  final Color muted;

  /// The amber accent (artboard "corona"). Darker in light mode for contrast.
  final Color corona;
  final Color onCorona;

  /// Default glow tint (artwork-derived tint replaces it at runtime).
  final Color glow;
}

final class BhcDarkPalette extends BhcPalette {
  const BhcDarkPalette()
    : super(
        background: const Color(0xFF05060A),
        surface: const Color(0xFF0C0E15),
        raised: const Color(0xFF131724),
        hairline: const Color(0xFF2A3043),
        text: const Color(0xFFEEF0F6),
        muted: const Color(0xFFA3ABC0),
        corona: const Color(0xFFFFB454),
        onCorona: const Color(0xFF1A1004),
        glow: const Color(0xFFFF963C),
      );
}

final class BhcLightPalette extends BhcPalette {
  const BhcLightPalette()
    : super(
        background: const Color(0xFFF6F1E7),
        surface: const Color(0xFFFFFDF8),
        raised: const Color(0xFFECE5D6),
        hairline: const Color(0xFFD6CCB7),
        text: const Color(0xFF14120F),
        muted: const Color(0xFF5A5345),
        corona: const Color(0xFF985000),
        onCorona: const Color(0xFFFFFDF8),
        glow: const Color(0xFFFFBE78),
      );
}

/// The two palettes.
abstract final class BhcTokens {
  static const dark = BhcDarkPalette();
  static const light = BhcLightPalette();

  /// Soft opacity of the glow behind artwork (dark / light).
  static const double glowOpacityDark = 0.30;
  static const double glowOpacityLight = 0.22;

  /// Opacity of the muted text color used as the ring track, so the full
  /// circle reads even at low progress.
  static const double ringTrackAlpha = 0.4;
}

/// 4 pt spacing scale. Screen edge 24–28, touch targets >= 44.
abstract final class BhcSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;

  /// Horizontal screen edge.
  static const double edge = 24;

  /// Minimum touch target.
  static const double touch = 44;
}

/// Corner radii of the standard theme. Components read them through
/// `BhcShapes.of(context)` so a theme can change them. Circle only for the
/// player cover, the play button and person avatars.
abstract final class BhcRadius {
  /// Library "continue listening" tile.
  static const double tile = 15;

  /// List row thumbnail.
  static const double row = 10;

  /// Cards (transcript quote, sheets).
  static const double card = 14;

  /// Mini player.
  static const double mini = 16;

  /// Small chips and focus outlines.
  static const double small = 6;

  /// Cells inside a folder mosaic.
  static const double cell = 4;

  /// Thin progress and chart bars.
  static const double bar = 2;

  /// Pills: larger than half the height of any pill, so the ends are round.
  static const double pill = 999;
}

/// Smart list colour markers (S4): each of the six names is the muted text
/// token turned to a hue, at a low saturation, so a marker stays in the
/// muted lightness of the theme (readable in dark and light) and quiet next to
/// the text. None is near amber (hue 30 to 45).
abstract final class BhcListMarkers {
  /// Hue in degrees and saturation (0..1) by colour name.
  static const Map<String, ({double hue, double saturation})> tones = {
    'mist': (hue: 220, saturation: 0.12),
    'sky': (hue: 205, saturation: 0.55),
    'sage': (hue: 140, saturation: 0.40),
    'sand': (hue: 60, saturation: 0.30),
    'rose': (hue: 345, saturation: 0.55),
    'violet': (hue: 265, saturation: 0.50),
  };

  /// Diameter of the marker dot.
  static const double size = 10;
}

/// Stroke widths.
abstract final class BhcStroke {
  /// 1 px hairline rule.
  static const double hairline = 1;

  /// Ring track.
  static const double ringTrack = 2;

  /// Ring progress arc.
  static const double ringProgress = 3;
}

/// Type tokens shared by the text theme.
abstract final class BhcType {
  /// Bundled Space Grotesk (SIL OFL 1.1) for masthead, display, headline and
  /// title large. Weights bundled: 400, 500, 700.
  static const String display = 'SpaceGrotesk';

  static const FontWeight regular = FontWeight.w400;
  static const FontWeight medium = FontWeight.w500;
  static const FontWeight label = FontWeight.w600;
}

/// Motion tokens. All of them are skipped when the platform asks to reduce
/// motion (`MediaQuery.disableAnimations`).
abstract final class BhcMotionTokens {
  /// Slow satellite drift around the ring.
  static const drift = Duration(seconds: 60);

  /// Press feedback on the play button.
  static const press = Duration(milliseconds: 120);
  static const Curve pressCurve = Cubic(0, 0, 0.58, 1); // ease-out

  /// Chapter label cross-fade.
  static const chapter = Duration(milliseconds: 200);

  /// Artwork-tinted glow change.
  static const glow = Duration(milliseconds: 600);
  static const Curve glowCurve = Cubic(0.42, 0, 0.58, 1); // ease-in-out

  /// Screen content entering: 280 ms, 16 px rise.
  static const enter = Duration(milliseconds: 280);
  static const Curve enterCurve = Cubic(0.2, 0.8, 0.2, 1);

  /// Cover image fading in once it has loaded.
  static const fade = Duration(milliseconds: 150);

  /// Scrolling an item into view (transcript follow, settings jump).
  static const scroll = Duration(milliseconds: 250);

  /// The satellite catching up with the playback position.
  static const satellite = Duration(seconds: 1);
  static const double enterRise = 16;
}
