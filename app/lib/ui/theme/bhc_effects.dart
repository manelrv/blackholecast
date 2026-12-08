import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

/// A soft shadow whose tint comes from the component (amber on the play
/// button, the artwork glow behind the cover). A zero [opacity] turns it off.
@immutable
class BhcShadow {
  const BhcShadow({
    required this.opacity,
    required this.blur,
    required this.spread,
  });

  /// No shadow.
  static const none = BhcShadow(opacity: 0, blur: 0, spread: 0);

  final double opacity;
  final double blur;
  final double spread;

  /// The shadows to paint with [color]: empty when the shadow is off.
  List<BoxShadow> boxShadows(Color color) => opacity <= 0
      ? const []
      : [
          BoxShadow(
            color: color.withValues(alpha: opacity),
            blurRadius: blur,
            spreadRadius: spread,
          ),
        ];

  static BhcShadow lerp(BhcShadow a, BhcShadow b, double t) => BhcShadow(
    opacity: lerpDouble(a.opacity, b.opacity, t)!,
    blur: lerpDouble(a.blur, b.blur, t)!,
    spread: lerpDouble(a.spread, b.spread, t)!,
  );

  @override
  bool operator ==(Object other) =>
      other is BhcShadow &&
      other.opacity == opacity &&
      other.blur == blur &&
      other.spread == spread;

  @override
  int get hashCode => Object.hash(opacity, blur, spread);
}

/// Glow and shadows as a theme extension, so a theme can soften or remove
/// them (a flat terminal look turns them off). The glow tint and its main
/// strength stay in `BhcColors` (`glow`, `glowOpacity`); this holds what the
/// components add on top. [standard] is the dark look and [light] the light
/// look, as before the extension existed.
@immutable
class BhcEffects extends ThemeExtension<BhcEffects> {
  const BhcEffects({
    this.playButtonShadow = const BhcShadow(opacity: 0.38, blur: 34, spread: 3),
    this.coverShadow = const BhcShadow(opacity: 0.42, blur: 64, spread: 6),
    this.glowFalloff = 0.23,
    this.topGlowOpacity = 0.13,
    this.welcomeGlowOpacity = 0.13,
  });

  static const standard = BhcEffects();

  /// The light theme has no glow behind the cover or the library header.
  static const light = BhcEffects(
    coverShadow: BhcShadow.none,
    topGlowOpacity: 0,
  );

  /// The extension of the ambient theme; when absent, the standard effects
  /// for a dark theme and the light ones for a light theme.
  static BhcEffects of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<BhcEffects>() ??
        (theme.brightness == Brightness.light ? light : standard);
  }

  /// Amber halo of the primary play button.
  final BhcShadow playButtonShadow;

  /// Glow-tinted halo around the player cover.
  final BhcShadow coverShadow;

  /// Strength of the middle gradient stop of the player and podcast glows,
  /// as a fraction of `BhcColors.glowOpacity`.
  final double glowFalloff;

  /// Strength of the glow in the corner of the library header (0 = none).
  final double topGlowOpacity;

  /// Strength of the glow in the corner of the welcome screen (0 = none).
  final double welcomeGlowOpacity;

  @override
  BhcEffects copyWith({
    BhcShadow? playButtonShadow,
    BhcShadow? coverShadow,
    double? glowFalloff,
    double? topGlowOpacity,
    double? welcomeGlowOpacity,
  }) => BhcEffects(
    playButtonShadow: playButtonShadow ?? this.playButtonShadow,
    coverShadow: coverShadow ?? this.coverShadow,
    glowFalloff: glowFalloff ?? this.glowFalloff,
    topGlowOpacity: topGlowOpacity ?? this.topGlowOpacity,
    welcomeGlowOpacity: welcomeGlowOpacity ?? this.welcomeGlowOpacity,
  );

  @override
  BhcEffects lerp(ThemeExtension<BhcEffects>? other, double t) {
    if (other is! BhcEffects) return this;
    double l(double a, double b) => lerpDouble(a, b, t)!;
    return BhcEffects(
      playButtonShadow: BhcShadow.lerp(
        playButtonShadow,
        other.playButtonShadow,
        t,
      ),
      // Present in one brightness only: they switch at the midpoint, as the
      // brightness does, instead of fading through a half-strength halo.
      coverShadow: t < 0.5 ? coverShadow : other.coverShadow,
      glowFalloff: l(glowFalloff, other.glowFalloff),
      topGlowOpacity: t < 0.5 ? topGlowOpacity : other.topGlowOpacity,
      welcomeGlowOpacity: l(welcomeGlowOpacity, other.welcomeGlowOpacity),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is BhcEffects &&
      other.playButtonShadow == playButtonShadow &&
      other.coverShadow == coverShadow &&
      other.glowFalloff == glowFalloff &&
      other.topGlowOpacity == topGlowOpacity &&
      other.welcomeGlowOpacity == welcomeGlowOpacity;

  @override
  int get hashCode => Object.hash(
    playButtonShadow,
    coverShadow,
    glowFalloff,
    topGlowOpacity,
    welcomeGlowOpacity,
  );
}
