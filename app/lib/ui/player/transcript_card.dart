import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import 'transcript_entry.dart';
import 'transcript_sheet.dart';

/// The player's card for an episode with no transcript of its own (D34, S7,
/// design 03 frame a): "Transcribe this episode" when it is downloaded, a
/// muted "Download it to transcribe it" when it is not, and, while a job runs,
/// the progress drawn by the card's border. The card that opens an existing
/// transcript is the player's own (`_SheetCard`); this one is only built for
/// the other kinds.
class TranscriptActionCard extends ConsumerWidget {
  const TranscriptActionCard({super.key, required this.entry});

  final TranscriptEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = BhcColors.of(context);
    final text = Theme.of(context).textTheme;
    final kind = entry.kind;
    final percent = transcriptPercent(entry.progress);
    final remaining = entry.remaining;
    final (
      String key,
      String title,
      String? line,
      IconData icon,
    ) = switch (kind) {
      TranscriptEntryKind.generate => (
        'transcript-generate-card',
        l10n.transcribeAction,
        l10n.transcribeCardHint,
        Icons.subject,
      ),
      TranscriptEntryKind.needsDownload => (
        'transcript-needs-download-card',
        l10n.playerTranscript,
        l10n.transcribeNeedsDownload,
        Icons.download_outlined,
      ),
      TranscriptEntryKind.pausedHot => (
        'transcript-running-card',
        l10n.playerTranscript,
        l10n.transcribePausedHotCard(percent),
        Icons.pause_circle_outline,
      ),
      TranscriptEntryKind.pausedBackground => (
        'transcript-running-card',
        l10n.playerTranscript,
        l10n.transcribePausedBackgroundCard(percent),
        Icons.pause_circle_outline,
      ),
      _ => (
        'transcript-running-card',
        l10n.playerTranscript,
        null,
        Icons.subject,
      ),
    };
    final actionable = kind != TranscriptEntryKind.needsDownload;
    final titleText = kind == TranscriptEntryKind.running
        ? l10n.transcribeRunning(percent)
        : title;
    final lineText = kind == TranscriptEntryKind.running
        ? (remaining == null
              ? l10n.transcribePreparing
              : l10n.transcribeRemaining(transcriptMinutesLeft(remaining)))
        : line;
    final muted = kind == TranscriptEntryKind.needsDownload;
    final shapes = BhcShapes.of(context);
    final content = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: BhcSpacing.md + 2,
        vertical: BhcSpacing.md,
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: colors.muted),
          const SizedBox(width: BhcSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  titleText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleLarge?.copyWith(
                    fontSize: 14.5,
                    color: muted ? colors.muted : null,
                  ),
                ),
                if (lineText != null)
                  Text(
                    lineText,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodySmall?.copyWith(color: colors.muted),
                  ),
              ],
            ),
          ),
          if (actionable)
            Icon(Icons.chevron_right, size: 18, color: colors.muted),
        ],
      ),
    );
    final card = Material(
      color: colors.text.withValues(alpha: muted ? 0.015 : 0.03),
      shape: shapes.border(
        shapes.card,
        // The running card draws its own border (progress).
        side: entry.isJob
            ? BorderSide.none
            : BorderSide(
                color: muted
                    ? colors.hairline.withValues(alpha: 0.6)
                    : colors.hairline,
              ),
      ),
      child: actionable
          ? InkWell(
              customBorder: shapes.border(shapes.card),
              onTap: () => unawaited(showTranscriptSheet(context)),
              child: content,
            )
          : content,
    );
    return Padding(
      key: ValueKey(key),
      padding: const EdgeInsets.only(top: BhcSpacing.sm),
      child: Semantics(
        container: true,
        label: [titleText, ?lineText].join('. '),
        button: actionable,
        enabled: actionable,
        excludeSemantics: true,
        child: entry.isJob
            ? TranscriptCardBorder(
                progress: entry.progress,
                paused:
                    kind == TranscriptEntryKind.pausedHot ||
                    kind == TranscriptEntryKind.pausedBackground,
                child: card,
              )
            : card,
      ),
    );
  }
}

/// A rounded border that draws [progress] (0-1) clockwise from the top
/// centre over a quiet track: amber while the work goes on, muted while it
/// is [paused] for heat (amber stays for progress; a stopped job is not
/// progressing). The arc is never shorter than a dot once there is progress.
class TranscriptCardBorder extends StatelessWidget {
  const TranscriptCardBorder({
    super.key,
    required this.progress,
    required this.child,
    this.paused = false,
  });

  final double progress;
  final bool paused;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    return CustomPaint(
      foregroundPainter: _BorderPainter(
        progress: progress.clamp(0.0, 1.0),
        track: colors.ringTrack,
        arc: paused ? colors.muted : colors.ring,
        radius: BhcShapes.of(context).card,
        corner: BhcShapes.of(context).corner,
      ),
      child: child,
    );
  }
}

class _BorderPainter extends CustomPainter {
  _BorderPainter({
    required this.progress,
    required this.track,
    required this.arc,
    required this.radius,
    required this.corner,
  });

  final double progress;
  final Color track;
  final Color arc;
  final double radius;
  final BhcCorner corner;

  static const _track = 2.0;
  static const _arc = 3.0;

  /// The outline of the card, starting at the top centre and going clockwise.
  Path _outline(Size size) {
    final inset = _arc / 2;
    final rect = Rect.fromLTWH(
      inset,
      inset,
      size.width - _arc,
      size.height - _arc,
    );
    final r = math.min(radius, math.min(rect.width, rect.height) / 2);
    if (corner == BhcCorner.chamfer) {
      return Path()
        ..moveTo(rect.center.dx, rect.top)
        ..lineTo(rect.right, rect.top)
        ..lineTo(rect.right, rect.bottom - r)
        ..lineTo(rect.right - r, rect.bottom)
        ..lineTo(rect.left, rect.bottom)
        ..lineTo(rect.left, rect.top + r)
        ..lineTo(rect.left + r, rect.top)
        ..close();
    }
    final d = Radius.circular(r);
    return Path()
      ..moveTo(rect.center.dx, rect.top)
      ..lineTo(rect.right - r, rect.top)
      ..arcToPoint(Offset(rect.right, rect.top + r), radius: d)
      ..lineTo(rect.right, rect.bottom - r)
      ..arcToPoint(Offset(rect.right - r, rect.bottom), radius: d)
      ..lineTo(rect.left + r, rect.bottom)
      ..arcToPoint(Offset(rect.left, rect.bottom - r), radius: d)
      ..lineTo(rect.left, rect.top + r)
      ..arcToPoint(Offset(rect.left + r, rect.top), radius: d)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final path = _outline(size);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _track
        ..color = track,
    );
    if (progress <= 0) return;
    final metrics = path.computeMetrics().toList();
    final total = metrics.fold<double>(
      0,
      (sum, PathMetric m) => sum + m.length,
    );
    final length = math.max(total * progress, 2.0);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _arc
      ..strokeCap = StrokeCap.round
      ..color = arc;
    var left = length;
    for (final metric in metrics) {
      if (left <= 0) break;
      canvas.drawPath(
        metric.extractPath(0, math.min(left, metric.length)),
        paint,
      );
      left -= metric.length;
    }
  }

  @override
  bool shouldRepaint(_BorderPainter old) =>
      old.progress != progress ||
      old.track != track ||
      old.arc != arc ||
      old.radius != radius ||
      old.corner != corner;
}

/// The transcript button of the Now Playing column and the player-only view
/// (the same entry as the card): opens the transcript, offers to transcribe
/// it, or shows the job's progress as a ring around the icon. Nothing when the
/// episode has no transcript and is not downloaded.
class TranscriptIconButton extends ConsumerWidget {
  const TranscriptIconButton({
    super.key,
    required this.buttonKey,
    this.iconSize,
    this.compact = false,
  });

  /// The key of the button itself (absent, not hidden, when there is none).
  final Key buttonKey;
  final double? iconSize;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entry = ref.watch(transcriptEntryProvider);
    final l10n = AppLocalizations.of(context);
    final size = iconSize ?? 24;
    final percent = transcriptPercent(entry.progress);
    final (String tooltip, IconData icon) = switch (entry.kind) {
      TranscriptEntryKind.none ||
      TranscriptEntryKind.needsDownload => ('', Icons.subject),
      TranscriptEntryKind.transcript => (l10n.playerTranscript, Icons.subject),
      TranscriptEntryKind.generate => (
        l10n.transcribeAction,
        Icons.auto_awesome_outlined,
      ),
      TranscriptEntryKind.running => (
        l10n.transcribeRunning(percent),
        Icons.subject,
      ),
      TranscriptEntryKind.pausedHot => (
        l10n.transcribePausedHotCard(percent),
        Icons.pause_circle_outline,
      ),
      TranscriptEntryKind.pausedBackground => (
        l10n.transcribePausedBackgroundCard(percent),
        Icons.pause_circle_outline,
      ),
    };
    if (tooltip.isEmpty) return const SizedBox.shrink();
    final button = IconButton(
      key: buttonKey,
      tooltip: tooltip,
      visualDensity: compact ? VisualDensity.compact : null,
      iconSize: size,
      icon: Icon(icon),
      onPressed: () => unawaited(showTranscriptSheet(context)),
    );
    if (!entry.isJob) return button;
    final colors = BhcColors.of(context);
    return Stack(
      alignment: Alignment.center,
      children: [
        button,
        // A ring around the icon: amber progress, muted while paused.
        IgnorePointer(
          child: SizedBox.square(
            dimension: size + 12,
            child: CircularProgressIndicator(
              key: ValueKey(
                '${(buttonKey as ValueKey<String>).value}-progress',
              ),
              value: entry.progress.clamp(0.0, 1.0),
              strokeWidth: 2,
              backgroundColor: colors.ringTrack,
              color:
                  entry.kind == TranscriptEntryKind.pausedHot ||
                      entry.kind == TranscriptEntryKind.pausedBackground
                  ? colors.muted
                  : colors.ring,
            ),
          ),
        ),
      ],
    );
  }
}
