import 'package:material_ui/material_ui.dart';

import '../../domain/episode_state_repository.dart';
import '../../domain/new_episode.dart';
import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_shapes.dart';
import 'format_duration.dart';

/// Pieces shared by the episode rows of the podcast screen and the queue.

/// "1 h 11 min" / "35 min" / "< 1 min" (the library's formatter).
String episodeLength(AppLocalizations l10n, Duration d) {
  final parts = remainingParts(d);
  return l10n.libraryTimeLeft(parts.hours, parts.minutes);
}

/// Time left text for a [position] in [duration]: "1 h 8 min left", or what
/// was listened when the length is unknown; null when nothing was listened of
/// an unknown length.
String? timeLeftText(
  AppLocalizations l10n,
  Duration? duration,
  Duration position,
) {
  if (duration != null && duration > Duration.zero) {
    return l10n.episodeTimeLeft(episodeLength(l10n, duration - position));
  }
  if (position > Duration.zero) {
    return l10n.episodeListened(formatDuration(position));
  }
  return null;
}

/// Fraction (0 to 1) of [duration] reached at [position]; null when the
/// length is unknown.
double? progressFraction(Duration? duration, Duration position) {
  if (duration == null || duration <= Duration.zero) return null;
  return (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
}

/// The length of a row's meta line: "1 h 11 min"; once started (and not
/// played), "1 h 8 min left", or what was listened when the length is unknown.
/// Null for an unstarted episode of unknown length.
String? episodeLengthText(
  AppLocalizations l10n,
  Episode episode,
  EpisodeState state,
) {
  final duration = episode.duration;
  final length = duration != null && duration > Duration.zero ? duration : null;
  final started = !state.played && state.position > Duration.zero;
  if (started) return timeLeftText(l10n, length, state.position);
  return length == null ? null : episodeLength(l10n, length);
}

/// Progress of a started episode of known length; null otherwise.
double? episodeProgressFraction(Episode episode, EpisodeState state) {
  if (state.played || state.position <= Duration.zero) return null;
  return progressFraction(episode.duration, state.position);
}

/// Thin (3 px) amber progress bar on the ring-track token.
class EpisodeProgressBar extends StatelessWidget {
  const EpisodeProgressBar({super.key, required this.value});

  final double value;

  @override
  Widget build(BuildContext context) {
    return LinearProgressIndicator(
      value: value,
      minHeight: 3,
      borderRadius: BorderRadius.circular(BhcShapes.of(context).bar),
      color: Theme.of(context).colorScheme.primary,
      backgroundColor: BhcColors.of(context).ringTrack,
      semanticsLabel: AppLocalizations.of(context).episodeProgress,
    );
  }
}
