import 'package:material_ui/material_ui.dart';

import '../../domain/chapter.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';

/// Thin scrubber: the seek control stays the [slider]; chapter ticks and
/// numbers are drawn around it and never take part in hit testing.
class PlayerScrubber extends StatelessWidget {
  const PlayerScrubber({
    super.key,
    required this.slider,
    required this.chapters,
    required this.duration,
    required this.currentIndex,
    this.bookmarks = const [],
  });

  /// The existing seek [Slider].
  final Widget slider;
  final List<Chapter> chapters;
  final Duration? duration;

  /// Index of the current chapter in [chapters]; -1 for none.
  final int currentIndex;

  /// Positions of the episode's bookmarks (S4); small marks above the track.
  final List<Duration> bookmarks;

  /// Above this many chapters only the current number is shown.
  static const maxNumbered = 12;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    final total = duration?.inMilliseconds ?? 0;
    final showChapters = chapters.isNotEmpty && total > 0;
    final bookmarkFractions = total > 0
        ? ([
            for (final b in bookmarks)
              if (b.inMilliseconds <= total) b.inMilliseconds / total,
          ]..sort())
        : const <double>[];
    final theme = SliderTheme.of(context).copyWith(
      trackHeight: 3,
      padding: EdgeInsets.zero,
      activeTrackColor: colors.text,
      inactiveTrackColor: colors.hairline,
      disabledActiveTrackColor: colors.hairline,
      disabledInactiveTrackColor: colors.hairline,
      thumbColor: colors.ring,
      disabledThumbColor: colors.hairline,
      overlayShape: SliderComponentShape.noOverlay,
      thumbShape: const _MarkerThumb(),
      trackShape: const _FlatTrack(),
    );
    return Column(
      children: [
        SizedBox(
          height: 24,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (showChapters)
                Positioned.fill(
                  child: IgnorePointer(
                    child: ExcludeSemantics(
                      child: ChapterTicks(
                        key: const ValueKey('chapter-ticks'),
                        fractions: _tickFractions(total),
                        color: colors.muted,
                      ),
                    ),
                  ),
                ),
              if (bookmarkFractions.isNotEmpty)
                Positioned.fill(
                  child: IgnorePointer(
                    child: ExcludeSemantics(
                      child: BookmarkMarks(
                        key: const ValueKey('bookmark-marks'),
                        fractions: bookmarkFractions,
                        color: colors.text,
                      ),
                    ),
                  ),
                ),
              SliderTheme(data: theme, child: slider),
            ],
          ),
        ),
        if (showChapters) _numbers(context, total, colors),
      ],
    );
  }

  /// Fractions of the chapter starts after the first, in time order.
  List<double> _tickFractions(int total) {
    final starts =
        chapters
            .map((c) => c.start.inMilliseconds)
            .where((ms) => ms > 0 && ms < total)
            .toSet()
            .toList()
          ..sort();
    return [for (final ms in starts) ms / total];
  }

  Widget _numbers(BuildContext context, int total, BhcColors colors) {
    final base = Theme.of(context).textTheme.labelSmall!
        .copyWith(fontSize: 10, letterSpacing: 0, color: colors.muted);
    final all = chapters.length <= maxNumbered;
    return ExcludeSemantics(
      child: SizedBox(
        height: 16,
        child: LayoutBuilder(
          builder: (context, box) => Stack(
            clipBehavior: Clip.none,
            children: [
              for (var i = 0; i < chapters.length; i++)
                if (all || i == currentIndex)
                  _number(i, total, box.maxWidth, base, colors),
            ],
          ),
        ),
      ),
    );
  }

  Widget _number(
    int i,
    int total,
    double width,
    TextStyle base,
    BhcColors colors,
  ) {
    final f = (chapters[i].start.inMilliseconds / total).clamp(0.0, 1.0);
    final on = i == currentIndex;
    final label = Container(
      key: on ? const ValueKey('chapter-number-current') : null,
      padding: const EdgeInsets.only(bottom: 1),
      decoration: on
          ? BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: colors.text,
                  width: BhcStroke.hairline,
                ),
              ),
            )
          : null,
      child: Text(
        '${i + 1}',
        style: on ? base.copyWith(color: colors.text) : base,
      ),
    );
    return Positioned(
      left: f * width,
      top: 0,
      child: f == 0
          ? label
          : FractionalTranslation(
              translation: const Offset(-0.5, 0),
              child: label,
            ),
    );
  }
}

/// Ticks at chapter starts ([fractions] of the duration, 0..1) over the track.
class ChapterTicks extends StatelessWidget {
  const ChapterTicks({super.key, required this.fractions, required this.color});

  final List<double> fractions;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _TicksPainter(fractions: fractions, color: color),
  );
}

class _TicksPainter extends CustomPainter {
  _TicksPainter({required this.fractions, required this.color});

  final List<double> fractions;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (final f in fractions) {
      final x = f * size.width;
      canvas.drawLine(
        Offset(x, size.height / 2 - 6.5),
        Offset(x, size.height / 2 + 6.5),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_TicksPainter old) =>
      old.color != color || old.fractions.length != fractions.length;
}

/// Small marks at bookmarked moments ([fractions] of the duration, 0..1),
/// drawn above the track.
class BookmarkMarks extends StatelessWidget {
  const BookmarkMarks({
    super.key,
    required this.fractions,
    required this.color,
  });

  final List<double> fractions;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _MarksPainter(fractions: fractions, color: color),
  );
}

class _MarksPainter extends CustomPainter {
  _MarksPainter({required this.fractions, required this.color});

  final List<double> fractions;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (final f in fractions) {
      canvas.drawCircle(Offset(f * size.width, 2.5), 2.5, paint);
    }
  }

  @override
  bool shouldRepaint(_MarksPainter old) =>
      old.color != color || !_same(old.fractions, fractions);

  static bool _same(List<double> a, List<double> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Full-width track without end caps or inset, so ticks line up.
class _FlatTrack extends SliderTrackShape with BaseSliderTrackShape {
  const _FlatTrack();

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final canvas = context.canvas;
    final inactive = Paint()
      ..color = isEnabled
          ? sliderTheme.inactiveTrackColor!
          : sliderTheme.disabledInactiveTrackColor!;
    final active = Paint()
      ..color = isEnabled
          ? sliderTheme.activeTrackColor!
          : sliderTheme.disabledActiveTrackColor!;
    // Hairline track, thicker played part (artboard: 1 px and 3 px).
    final mid = rect.center.dy;
    canvas.drawRect(
      Rect.fromLTRB(rect.left, mid - 0.5, rect.right, mid + 0.5),
      inactive,
    );
    canvas.drawRect(
      Rect.fromLTRB(rect.left, mid - 1.5, thumbCenter.dx, mid + 1.5),
      active,
    );
  }
}

/// The amber progress marker: a 3 x 17 bar.
class _MarkerThumb extends SliderComponentShape {
  const _MarkerThumb();

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size(3, 17);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final color = ColorTween(
      begin: sliderTheme.disabledThumbColor,
      end: sliderTheme.thumbColor,
    ).evaluate(enableAnimation)!;
    context.canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: center, width: 3, height: 17),
        const Radius.circular(1),
      ),
      Paint()..color = color,
    );
  }
}
