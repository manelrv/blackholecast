import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/bhc_colors.dart';
import '../theme/bhc_effects.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';
import '../widgets/orbit_ring.dart';

/// Outer size of the ring around the player cover (artboard: 296).
const double playerRingSize = 296;

/// Gap between the ring and the circular cover (artboard: inset 28).
const double _coverInset = 28;

/// Screen background: a soft radial glow at the top over the void.
///
/// The tint is the theme glow token (no artwork colour extraction in the
/// codebase); it cross-fades when it changes unless animations are reduced.
class PlayerGlow extends StatelessWidget {
  const PlayerGlow({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    final falloff = BhcEffects.of(context).glowFalloff;
    final motion = BhcMotion.of(context);
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final tint = colors.glow;
    return AnimatedContainer(
      key: const ValueKey('player-glow'),
      duration: reduce ? Duration.zero : motion.glow,
      curve: motion.glowCurve,
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: const Alignment(0, -0.42),
          radius: 0.95,
          colors: [
            tint.withValues(alpha: colors.glowOpacity),
            tint.withValues(alpha: colors.glowOpacity * falloff),
            tint.withValues(alpha: 0),
          ],
          stops: const [0, 0.58, 0.9],
        ),
      ),
      child: child,
    );
  }
}

/// Cover in the theme's hero shape (a circle by default) framed by the orbit ring; the ring shows episode progress.
class PlayerCover extends StatelessWidget {
  const PlayerCover({
    super.key,
    required this.url,
    required this.progress,
    this.position = Duration.zero,
  });

  final Uri? url;

  /// Playback position over duration, 0..1.
  final double progress;

  /// Playback position; drives the slow satellite drift (one turn per
  /// [BhcMotionTokens.drift] of playback), so it stands still when paused.
  final Duration position;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final period = BhcMotion.of(context).drift.inMicroseconds;
    // Driven by the position instead of a free-running controller: it only
    // moves while audio plays and never keeps the tree animating at rest.
    final turn = reduce ? 0.0 : position.inMicroseconds / period;
    final shapes = BhcShapes.of(context);
    final coverShadows = BhcEffects.of(context).coverShadow
        .boxShadows(colors.glow);
    return Stack(
      children: [
        OrbitRing(
          key: const ValueKey('player-ring'),
          value: progress,
          size: playerRingSize,
          inset: _coverInset,
          child: DecoratedBox(
            decoration: shapes.hero == BhcHero.circle
                ? BoxDecoration(shape: BoxShape.circle, boxShadow: coverShadows)
                : shapes.decoration(shapes.heroRadius, shadows: coverShadows),
            child: CoverImage(
              url: url,
              size: playerRingSize - 2 * _coverInset,
              circle: true,
            ),
          ),
        ),
        // The satellite circles; a square ring has none.
        if (shapes.hero == BhcHero.circle)
          Positioned.fill(
            child: IgnorePointer(
              child: PlayerSatellite(
                key: const ValueKey('player-satellite'),
                turn: turn,
                color: colors.text.withValues(alpha: 0.75),
                animate: !reduce,
              ),
            ),
          ),
      ],
    );
  }
}

/// The satellite dot circling inside the ring. [turn] is the unwrapped number
/// of turns; changes glide over a second (finite, so a test can settle).
class PlayerSatellite extends StatelessWidget {
  const PlayerSatellite({
    super.key,
    required this.turn,
    required this.color,
    required this.animate,
  });

  final double turn;
  final Color color;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: turn),
      duration: animate ? BhcMotion.of(context).satellite : Duration.zero,
      builder: (_, t, _) => CustomPaint(painter: _SatellitePainter(t, color)),
    );
  }
}

class _SatellitePainter extends CustomPainter {
  _SatellitePainter(this.turn, this.color);

  final double turn;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final a = -math.pi / 2 + 2 * math.pi * (turn % 1);
    final r = math.min(size.width, size.height) / 2 - 10;
    canvas.drawCircle(
      size.center(Offset.zero) + Offset(math.cos(a), math.sin(a)) * r,
      2.6,
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_SatellitePainter old) =>
      old.turn != turn || old.color != color;
}
