import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import 'bhc_tokens.dart';

/// Corner radii as a theme extension, so a theme can change every shape of
/// the app (a square terminal look sets them to zero). Components read
/// [BhcShapes.of] instead of [BhcRadius]; the defaults are the [BhcRadius]
/// tokens, so the standard theme looks as before.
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
  }) => BhcShapes(
    tile: tile ?? this.tile,
    row: row ?? this.row,
    card: card ?? this.card,
    mini: mini ?? this.mini,
    small: small ?? this.small,
    cell: cell ?? this.cell,
    bar: bar ?? this.bar,
    pill: pill ?? this.pill,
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
    );
  }
}
