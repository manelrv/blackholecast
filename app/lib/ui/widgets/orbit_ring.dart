import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/bhc_colors.dart';
import '../theme/bhc_shapes.dart';
import '../theme/bhc_tokens.dart';

/// Smallest drawn progress arc (2°) so any progress above zero is visible.
const double orbitRingMinSweep = 2 * math.pi / 180;

/// Sweep in radians of the progress arc for [value] (0..1): zero only at
/// zero, never less than [orbitRingMinSweep] above it.
double orbitRingSweep(double value) =>
    value > 0 ? math.max(2 * math.pi * value, orbitRingMinSweep) : 0;

/// The signature ring: a hairline track with an amber progress arc of
/// [value] (0..1, clamped) starting at 12 o'clock, clockwise.
///
/// A circle by default, or a rounded square with the theme's hero radius when
/// [BhcShapes.hero] is a square; with [borderRadius] it follows a rounded
/// square of that radius. [child] is laid out inside the ring with [inset] padding.
/// With [drift] a small satellite dot slowly orbits (circle only); it never
/// animates when `MediaQuery.disableAnimations` is set.
class OrbitRing extends StatefulWidget {
  const OrbitRing({
    super.key,
    required this.value,
    this.size,
    this.strokeWidth = BhcStroke.ringProgress,
    this.trackWidth = BhcStroke.ringTrack,
    this.inset = 0,
    this.borderRadius,
    this.drift = false,
    this.child,
  });

  /// Progress, clamped to 0..1.
  final double value;

  /// Outer size; null fills the parent constraints.
  final double? size;
  final double strokeWidth;
  final double trackWidth;

  /// Padding between the ring and [child].
  final double inset;

  /// Rounded-square ring radius; null draws a circle (or the theme's square
  /// hero).
  final double? borderRadius;

  /// Slow satellite drift (60 s per turn), off under reduced motion.
  final bool drift;
  final Widget? child;

  @override
  State<OrbitRing> createState() => _OrbitRingState();
}

class _OrbitRingState extends State<OrbitRing> with TickerProviderStateMixin {
  AnimationController? _controller;

  void _sync(bool animate, Duration period) {
    if (animate) {
      final c = _controller ??= AnimationController(vsync: this);
      c.duration = period;
      if (!c.isAnimating) c.repeat();
    } else {
      _controller?.dispose();
      _controller = null;
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final shapes = BhcShapes.of(context);
    final radius =
        widget.borderRadius ??
        (shapes.hero == BhcHero.square ? shapes.heroRadius : null);
    final wantsDrift = widget.drift && radius == null;
    _sync(wantsDrift && !reduce, BhcMotion.of(context).drift);
    final controller = _controller;

    CustomPainter painter(double turn) => _OrbitRingPainter(
      value: widget.value.isNaN ? 0 : widget.value.clamp(0.0, 1.0),
      progress: colors.ring,
      track: colors.ringTrack,
      satellite: colors.text.withValues(alpha: 0.75),
      strokeWidth: widget.strokeWidth,
      trackWidth: widget.trackWidth,
      borderRadius: radius,
      satelliteTurn: wantsDrift ? turn : null,
    );

    final content = widget.child == null
        ? null
        : Padding(padding: EdgeInsets.all(widget.inset), child: widget.child);

    final paint = controller == null
        ? CustomPaint(
            key: const ValueKey('orbit-ring-paint'),
            painter: painter(0),
            child: content,
          )
        : AnimatedBuilder(
            animation: controller,
            builder: (_, child) => CustomPaint(
              key: const ValueKey('orbit-ring-paint'),
              painter: painter(controller.value),
              child: child,
            ),
            child: content,
          );

    return Semantics(
      excludeSemantics: false,
      child: RepaintBoundary(
        child: SizedBox(width: widget.size, height: widget.size, child: paint),
      ),
    );
  }
}

class _OrbitRingPainter extends CustomPainter {
  _OrbitRingPainter({
    required this.value,
    required this.progress,
    required this.track,
    required this.satellite,
    required this.strokeWidth,
    required this.trackWidth,
    required this.borderRadius,
    required this.satelliteTurn,
  });

  final double value;
  final Color progress;
  final Color track;
  final Color satellite;
  final double strokeWidth;
  final double trackWidth;
  final double? borderRadius;

  /// 0..1 turn of the satellite, or null for none.
  final double? satelliteTurn;

  @override
  void paint(Canvas canvas, Size size) {
    final inset = math.max(strokeWidth, trackWidth) / 2;
    final rect = Offset.zero & size;
    final ring = rect.deflate(inset);
    if (ring.width <= 0 || ring.height <= 0) return;

    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = trackWidth
      ..color = track;
    final progressPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = progress;

    final radius = borderRadius;
    if (radius == null) {
      final r = math.min(ring.width, ring.height) / 2;
      final center = ring.center;
      canvas.drawCircle(center, r, trackPaint);
      if (value > 0) {
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: r),
          -math.pi / 2,
          orbitRingSweep(value),
          false,
          progressPaint,
        );
      }
      final turn = satelliteTurn;
      if (turn != null) {
        final a = -math.pi / 2 + 2 * math.pi * turn;
        final rs = r - 10;
        canvas.drawCircle(
          center + Offset(math.cos(a), math.sin(a)) * rs,
          2.6,
          Paint()..color = satellite,
        );
      }
    } else {
      final r = math.min(radius, math.min(ring.width, ring.height) / 2);
      canvas.drawRRect(
        RRect.fromRectAndRadius(ring, Radius.circular(r)),
        trackPaint,
      );
      if (value > 0) {
        final metrics = _roundedRectFromTop(ring, r).computeMetrics().first;
        canvas.drawPath(
          metrics.extractPath(
            0,
            metrics.length * orbitRingSweep(value) / (2 * math.pi),
          ),
          progressPaint,
        );
      }
    }
  }

  /// Rounded-rect path starting at top center, clockwise.
  static Path _roundedRectFromTop(Rect b, double r) {
    final p = Path()..moveTo(b.center.dx, b.top);
    p.lineTo(b.right - r, b.top);
    p.arcToPoint(Offset(b.right, b.top + r), radius: Radius.circular(r));
    p.lineTo(b.right, b.bottom - r);
    p.arcToPoint(Offset(b.right - r, b.bottom), radius: Radius.circular(r));
    p.lineTo(b.left + r, b.bottom);
    p.arcToPoint(Offset(b.left, b.bottom - r), radius: Radius.circular(r));
    p.lineTo(b.left, b.top + r);
    p.arcToPoint(Offset(b.left + r, b.top), radius: Radius.circular(r));
    p.close();
    return p;
  }

  @override
  bool shouldRepaint(_OrbitRingPainter old) =>
      old.value != value ||
      old.progress != progress ||
      old.track != track ||
      old.satellite != satellite ||
      old.strokeWidth != strokeWidth ||
      old.trackWidth != trackWidth ||
      old.borderRadius != borderRadius ||
      old.satelliteTurn != satelliteTurn;
}
