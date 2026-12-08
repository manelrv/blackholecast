import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../../domain/smart_list.dart' show SmartListColour;
import 'bhc_tokens.dart';

/// Non-Material tokens, read with `Theme.of(context).extension<BhcColors>()`
/// or [BhcColors.of].
@immutable
class BhcColors extends ThemeExtension<BhcColors> {
  const BhcColors({
    required this.glow,
    required this.glowOpacity,
    required this.ring,
    required this.ringTrack,
    required this.hairline,
    required this.text,
    required this.muted,
    required this.raised,
    required this.onRing,
  });

  factory BhcColors.fromPalette(BhcPalette p, {required double glowOpacity}) =>
      BhcColors(
        glow: p.glow,
        glowOpacity: glowOpacity,
        ring: p.corona,
        ringTrack: p.muted.withValues(alpha: BhcTokens.ringTrackAlpha),
        hairline: p.hairline,
        text: p.text,
        muted: p.muted,
        raised: p.raised,
        onRing: p.onCorona,
      );

  static final dark = BhcColors.fromPalette(
    BhcTokens.dark,
    glowOpacity: BhcTokens.glowOpacityDark,
  );
  static final light = BhcColors.fromPalette(
    BhcTokens.light,
    glowOpacity: BhcTokens.glowOpacityLight,
  );

  /// The extension of the ambient theme (dark tokens when absent).
  static BhcColors of(BuildContext context) =>
      Theme.of(context).extension<BhcColors>() ?? dark;

  /// Default glow tint behind artwork; artwork-derived tint replaces it.
  final Color glow;

  /// Strength of the glow (0..1).
  final double glowOpacity;

  /// Amber ring / progress arc.
  final Color ring;
  final Color ringTrack;
  final Color hairline;

  /// Text levels: [text] primary, [muted] secondary.
  final Color text;
  final Color muted;
  final Color raised;

  /// Content on an amber fill (play button).
  final Color onRing;

  /// The marker colour of a smart list: [muted] turned to the hue of the
  /// colour name (see [BhcListMarkers]); never amber.
  Color listMarker(SmartListColour colour) {
    final tone = BhcListMarkers.tones[colour.name]!;
    return HSLColor.fromColor(muted)
        .withHue(tone.hue)
        .withSaturation(tone.saturation)
        .toColor();
  }

  @override
  BhcColors copyWith({
    Color? glow,
    double? glowOpacity,
    Color? ring,
    Color? ringTrack,
    Color? hairline,
    Color? text,
    Color? muted,
    Color? raised,
    Color? onRing,
  }) => BhcColors(
    glow: glow ?? this.glow,
    glowOpacity: glowOpacity ?? this.glowOpacity,
    ring: ring ?? this.ring,
    ringTrack: ringTrack ?? this.ringTrack,
    hairline: hairline ?? this.hairline,
    text: text ?? this.text,
    muted: muted ?? this.muted,
    raised: raised ?? this.raised,
    onRing: onRing ?? this.onRing,
  );

  @override
  BhcColors lerp(ThemeExtension<BhcColors>? other, double t) {
    if (other is! BhcColors) return this;
    return BhcColors(
      glow: Color.lerp(glow, other.glow, t)!,
      glowOpacity: lerpDouble(glowOpacity, other.glowOpacity, t)!,
      ring: Color.lerp(ring, other.ring, t)!,
      ringTrack: Color.lerp(ringTrack, other.ringTrack, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      text: Color.lerp(text, other.text, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      raised: Color.lerp(raised, other.raised, t)!,
      onRing: Color.lerp(onRing, other.onRing, t)!,
    );
  }
}

/// Motion tokens as a theme extension.
@immutable
class BhcMotion extends ThemeExtension<BhcMotion> {
  const BhcMotion({
    this.drift = BhcMotionTokens.drift,
    this.press = BhcMotionTokens.press,
    this.pressCurve = BhcMotionTokens.pressCurve,
    this.chapter = BhcMotionTokens.chapter,
    this.glow = BhcMotionTokens.glow,
    this.glowCurve = BhcMotionTokens.glowCurve,
    this.enter = BhcMotionTokens.enter,
    this.enterCurve = BhcMotionTokens.enterCurve,
    this.fade = BhcMotionTokens.fade,
    this.scroll = BhcMotionTokens.scroll,
    this.satellite = BhcMotionTokens.satellite,
  });

  static const standard = BhcMotion();

  static BhcMotion of(BuildContext context) =>
      Theme.of(context).extension<BhcMotion>() ?? standard;

  final Duration drift;
  final Duration press;
  final Curve pressCurve;
  final Duration chapter;
  final Duration glow;
  final Curve glowCurve;
  final Duration enter;
  final Curve enterCurve;
  final Duration fade;
  final Duration scroll;
  final Duration satellite;

  @override
  BhcMotion copyWith({
    Duration? drift,
    Duration? press,
    Curve? pressCurve,
    Duration? chapter,
    Duration? glow,
    Curve? glowCurve,
    Duration? enter,
    Curve? enterCurve,
    Duration? fade,
    Duration? scroll,
    Duration? satellite,
  }) => BhcMotion(
    drift: drift ?? this.drift,
    press: press ?? this.press,
    pressCurve: pressCurve ?? this.pressCurve,
    chapter: chapter ?? this.chapter,
    glow: glow ?? this.glow,
    glowCurve: glowCurve ?? this.glowCurve,
    enter: enter ?? this.enter,
    enterCurve: enterCurve ?? this.enterCurve,
    fade: fade ?? this.fade,
    scroll: scroll ?? this.scroll,
    satellite: satellite ?? this.satellite,
  );

  /// Durations and curves do not interpolate; the nearer theme wins.
  @override
  BhcMotion lerp(ThemeExtension<BhcMotion>? other, double t) =>
      other is BhcMotion && t >= 0.5 ? other : this;
}
