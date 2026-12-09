import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import 'bhc_tokens.dart';

/// How boxed components cut their corners.
enum BhcCorner {
  /// Rounded corners: the radius value is the corner radius.
  round,

  /// Chamfered corners: the radius value is the size of the cut, applied to
  /// the top-left and bottom-right corners only.
  chamfer,
}

/// The shape of the player's hero elements (cover, play button, orbit ring).
enum BhcHero {
  /// A circle (the ring and the cover) as in the standard theme.
  circle,

  /// A square with the theme's tile radius, cut as [BhcShapes.corner] says.
  square,
}

/// Corner radii, the corner style and the hero shape as a theme extension, so
/// a theme can change every shape of the app (a square terminal look sets the
/// radii to zero and the hero to a square; a chamfered look cuts corners).
/// Components read [BhcShapes.of] instead of [BhcRadius] and build their
/// shapes through [border], [decoration], [clip] and [inputBorder]; the
/// defaults are the [BhcRadius] tokens, round corners and circle heroes, so
/// the standard theme looks as before.
@immutable
class BhcShapes extends ThemeExtension<BhcShapes> {
  const BhcShapes({
    this.tile = BhcRadius.tile,
    this.row = BhcRadius.row,
    this.card = BhcRadius.card,
    this.mini = BhcRadius.mini,
    this.small = BhcRadius.small,
    this.cell = BhcRadius.cell,
    this.bar = BhcRadius.bar,
    this.pill = BhcRadius.pill,
    this.corner = BhcCorner.round,
    this.hero = BhcHero.circle,
  });

  static const standard = BhcShapes();

  /// The extension of the ambient theme (standard radii when absent).
  static BhcShapes of(BuildContext context) =>
      Theme.of(context).extension<BhcShapes>() ?? standard;

  /// Library tiles and large covers.
  final double tile;

  /// List row thumbnails and row highlights.
  final double row;

  /// Cards, chips, fields and outlined buttons.
  final double card;

  /// Mini player, dialogs and the top of bottom sheets.
  final double mini;

  /// Small chips and focus outlines.
  final double small;

  /// Cells inside a folder mosaic.
  final double cell;

  /// Thin progress and chart bars.
  final double bar;

  /// Pills: fully rounded ends (larger than half the height of any pill).
  final double pill;

  /// Corner style of every boxed component; [round] or [chamfer].
  final BhcCorner corner;

  /// Shape of the player cover, the play button and the orbit ring.
  final BhcHero hero;

  /// Radius of the hero elements when the hero is a [BhcHero.square].
  double get heroRadius => tile;

  /// The shape of a box with [radius] (a radius for [BhcCorner.round], the
  /// cut size for [BhcCorner.chamfer]). With [topOnly] only the top corners
  /// are rounded, or only the top-left one is cut. Bottom sheets are the
  /// exception to the two-corner rule: their bottom sits on the screen edge,
  /// so a chamfered sheet cuts the top-left corner only.
  OutlinedBorder border(
    double radius, {
    BorderSide side = BorderSide.none,
    bool topOnly = false,
  }) {
    final r = Radius.circular(radius);
    return switch (corner) {
      BhcCorner.round => RoundedRectangleBorder(
        side: side,
        borderRadius: topOnly
            ? BorderRadius.vertical(top: r)
            : BorderRadius.circular(radius),
      ),
      BhcCorner.chamfer => BhcChamferBorder(
        cut: radius,
        bottomRight: !topOnly,
        side: side,
      ),
    };
  }

  /// A box decoration of [radius]: a plain [BoxDecoration] when round (as
  /// components always had), a [ShapeDecoration] when chamfered (a
  /// [BoxDecoration] cannot cut corners).
  Decoration decoration(
    double radius, {
    Color? color,
    BorderSide? side,
    List<BoxShadow>? shadows,
    bool topOnly = false,
  }) => switch (corner) {
    BhcCorner.round => BoxDecoration(
      color: color,
      border: side == null ? null : Border.fromBorderSide(side),
      borderRadius: topOnly
          ? BorderRadius.vertical(top: Radius.circular(radius))
          : BorderRadius.circular(radius),
      boxShadow: shadows,
    ),
    BhcCorner.chamfer => ShapeDecoration(
      color: color,
      shape: border(radius, side: side ?? BorderSide.none, topOnly: topOnly),
      shadows: shadows,
    ),
  };

  /// Clips [child] to a box of [radius]: a [ClipRRect] when round.
  Widget clip(double radius, {required Widget child}) => switch (corner) {
    BhcCorner.round => ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: child,
    ),
    BhcCorner.chamfer => ClipPath(
      clipper: ShapeBorderClipper(shape: border(radius)),
      child: child,
    ),
  };

  /// The border of a filled text field of [radius] with no outline.
  InputBorder inputBorder(double radius) => switch (corner) {
    BhcCorner.round => OutlineInputBorder(
      borderRadius: BorderRadius.circular(radius),
      borderSide: BorderSide.none,
    ),
    BhcCorner.chamfer => _ShapeInputBorder(border(radius)),
  };

  @override
  BhcShapes copyWith({
    double? tile,
    double? row,
    double? card,
    double? mini,
    double? small,
    double? cell,
    double? bar,
    double? pill,
    BhcCorner? corner,
    BhcHero? hero,
  }) => BhcShapes(
    tile: tile ?? this.tile,
    row: row ?? this.row,
    card: card ?? this.card,
    mini: mini ?? this.mini,
    small: small ?? this.small,
    cell: cell ?? this.cell,
    bar: bar ?? this.bar,
    pill: pill ?? this.pill,
    corner: corner ?? this.corner,
    hero: hero ?? this.hero,
  );

  @override
  BhcShapes lerp(ThemeExtension<BhcShapes>? other, double t) {
    if (other is! BhcShapes) return this;
    double l(double a, double b) => lerpDouble(a, b, t)!;
    return BhcShapes(
      tile: l(tile, other.tile),
      row: l(row, other.row),
      card: l(card, other.card),
      mini: l(mini, other.mini),
      small: l(small, other.small),
      cell: l(cell, other.cell),
      bar: l(bar, other.bar),
      pill: l(pill, other.pill),
      corner: t >= 0.5 ? other.corner : corner,
      hero: t >= 0.5 ? other.hero : hero,
    );
  }
}

/// A text field border with no outline that fills and clips to [shape].
class _ShapeInputBorder extends InputBorder {
  const _ShapeInputBorder(this.shape) : super(borderSide: BorderSide.none);

  final OutlinedBorder shape;

  @override
  // An outline border for layout (the same field height as the rounded
  // one), but it paints no stroke.
  bool get isOutline => true;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  InputBorder copyWith({BorderSide? borderSide}) => this;

  @override
  ShapeBorder scale(double t) => this;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      shape.getInnerPath(rect, textDirection: textDirection);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      shape.getOuterPath(rect, textDirection: textDirection);

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0,
    double gapPercentage = 0,
    TextDirection? textDirection,
  }) {}
}

/// A box with its top-left and bottom-right corners cut by [cut] (only the
/// top-left one when [bottomRight] is false), the chamfer corner style.
///
/// The cut is exact whenever it fits: it is bounded to the shorter side of the
/// box and, with both corners cut, to a quarter of width plus height, so the
/// two cut lines stay apart and an oversized cut (a radius of 999) still
/// leaves an interior. Unlike [BeveledRectangleBorder] the limit is not half
/// the shorter side, so a 10 dp cut on a 100 x 16 box stays 10 dp.
/// The outline is stroked inside the shape ([BorderSide.strokeAlignInside]).
@immutable
class BhcChamferBorder extends OutlinedBorder {
  const BhcChamferBorder({
    required this.cut,
    this.bottomRight = true,
    super.side,
  });

  /// Size of each cut along both of its edges.
  final double cut;

  /// Whether the bottom-right corner is cut too.
  final bool bottomRight;

  /// The cut on [rect] once bounded (see the class comment).
  double _boundedCut(Rect rect) {
    var c = math.min(cut, math.min(rect.width, rect.height));
    if (bottomRight) c = math.min(c, (rect.width + rect.height) / 4);
    return math.max(0.0, c);
  }

  Path _path(Rect rect, double c) {
    final path = Path()
      ..moveTo(rect.left + c, rect.top)
      ..lineTo(rect.right, rect.top);
    if (bottomRight) {
      path
        ..lineTo(rect.right, rect.bottom - c)
        ..lineTo(rect.right - c, rect.bottom);
    } else {
      path.lineTo(rect.right, rect.bottom);
    }
    return path
      ..lineTo(rect.left, rect.bottom)
      ..lineTo(rect.left, rect.top + c)
      ..close();
  }

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(side.width);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      _path(rect, _boundedCut(rect));

  /// The outer polygon inset by the stroke width perpendicular to every edge:
  /// on the deflated box the diagonal of the cut moves by `width * sqrt(2)`
  /// along x + y, so the cut shrinks by `width * (2 - sqrt(2))`.
  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) {
    final w = side.width;
    final c = _boundedCut(rect) - w * (2 - math.sqrt2);
    return _path(rect.deflate(w), math.max(0.0, c));
  }

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none || side.width == 0) return;
    canvas
      ..save()
      ..clipPath(getOuterPath(rect))
      ..drawPath(
        getOuterPath(rect),
        side.toPaint()..strokeWidth = side.width * 2,
      )
      ..restore();
  }

  @override
  BhcChamferBorder copyWith({BorderSide? side}) => BhcChamferBorder(
    cut: cut,
    bottomRight: bottomRight,
    side: side ?? this.side,
  );

  @override
  ShapeBorder scale(double t) => BhcChamferBorder(
    cut: cut * t,
    bottomRight: bottomRight,
    side: side.scale(t),
  );

  @override
  bool operator ==(Object other) =>
      other is BhcChamferBorder &&
      other.cut == cut &&
      other.bottomRight == bottomRight &&
      other.side == side;

  @override
  int get hashCode => Object.hash(cut, bottomRight, side);
}
