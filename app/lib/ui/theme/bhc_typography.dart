import 'package:material_ui/material_ui.dart';

import 'bhc_tokens.dart';

/// Font families as a theme extension, so a theme can change the type of the
/// whole app (D41: only fonts bundled with the app). Components that set a
/// family read [BhcTypography.of]; the text theme is built from the same
/// values. The standard theme uses Space Grotesk for display and the platform
/// sans for body text.
@immutable
class BhcTypography extends ThemeExtension<BhcTypography> {
  const BhcTypography({this.display = BhcType.display, this.body});

  static const standard = BhcTypography();

  /// The extension of the ambient theme (standard families when absent).
  static BhcTypography of(BuildContext context) =>
      Theme.of(context).extension<BhcTypography>() ?? standard;

  /// Family of masthead, display, headline and title large text.
  final String display;

  /// Family of body and label text; null is the platform sans.
  final String? body;

  @override
  BhcTypography copyWith({String? display, String? body}) =>
      BhcTypography(display: display ?? this.display, body: body ?? this.body);

  /// Families do not interpolate; the nearer theme wins.
  @override
  BhcTypography lerp(ThemeExtension<BhcTypography>? other, double t) =>
      other is BhcTypography && t >= 0.5 ? other : this;
}
