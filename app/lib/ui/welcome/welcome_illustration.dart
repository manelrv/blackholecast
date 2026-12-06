import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/orbit_ring.dart';

/// A satellite of the welcome illustration: an icon in a disc on one of the
/// rings, [radius] (0..120, in the artboard's 280 unit square) from the centre
/// at [degrees] (0 = 3 o'clock, clockwise like the screen).
class WelcomeSatellite {
  const WelcomeSatellite(this.icon, {required this.radius, this.degrees = -90});

  final IconData icon;
  final double radius;
  final double degrees;
}

/// The orbit-ring illustration of the welcome (`design/first-run/
/// 01-orbita-pantalla-completa.html`): three concentric rings built from
/// [OrbitRing], the outer one with the amber arc as the welcome's progress
/// ([value]: 1/3, 2/3, 1), a disc with [centerIcon] in the middle and
/// [satellites] on the rings. With [drift] the middle ring's satellite dot
/// orbits slowly (never under reduced motion: [OrbitRing] decides).
///
/// Decorative: one [label] for screen readers, nothing inside is read.
class WelcomeIllustration extends StatelessWidget {
  const WelcomeIllustration({
    super.key,
    required this.size,
    required this.value,
    required this.centerIcon,
    required this.label,
    this.satellites = const [],
    this.drift = false,
  });

  final double size;
  final double value;
  final IconData centerIcon;
  final String label;
  final List<WelcomeSatellite> satellites;
  final bool drift;

  // The artboard draws on a 280 unit square; the rings are 240, 168 and 96
  // wide, the centre disc 54 and the satellites 42.
  static const _unit = 280.0;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    final scale = size / _unit;
    // Icons stay readable in the small illustrations.
    final iconSize = math.max(16.0, 24 * scale);
    final center = size / 2;

    Widget disc(
      double diameter,
      IconData icon,
      Color fill,
      double border, {
      Offset? at,
    }) {
      final c = at ?? Offset(center, center);
      return Positioned(
        left: c.dx - diameter / 2,
        top: c.dy - diameter / 2,
        width: diameter,
        height: diameter,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: fill,
            border: Border.all(color: colors.text, width: border),
          ),
          child: Icon(icon, size: iconSize, color: colors.text),
        ),
      );
    }

    Widget ring(double diameter, {double value = 0, bool drift = false}) =>
        Positioned(
          left: center - diameter / 2,
          top: center - diameter / 2,
          child: OrbitRing(size: diameter, value: value, drift: drift),
        );

    return Semantics(
      label: label,
      image: true,
      child: ExcludeSemantics(
        child: SizedBox.square(
          dimension: size,
          child: Stack(
            children: [
              ring(168 * scale, drift: drift),
              ring(96 * scale),
              ring(240 * scale, value: value),
              for (final s in satellites)
                disc(
                  42 * scale,
                  s.icon,
                  colors.raised,
                  1.5,
                  at:
                      Offset(center, center) +
                      Offset(
                            math.cos(s.degrees * math.pi / 180),
                            math.sin(s.degrees * math.pi / 180),
                          ) *
                          (s.radius * scale),
                ),
              disc(
                54 * scale,
                centerIcon,
                Theme.of(context).scaffoldBackgroundColor,
                BhcStroke.ringProgress - 1,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
