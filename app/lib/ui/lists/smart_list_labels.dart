import 'package:material_ui/material_ui.dart';

import '../../domain/smart_list.dart';
import '../../l10n/generated/app_localizations.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/episode_parts.dart' show episodeLength;

/// The localized name of a list colour.
String smartListColourName(AppLocalizations l10n, SmartListColour colour) =>
    switch (colour) {
      SmartListColour.mist => l10n.smartListColourMist,
      SmartListColour.sky => l10n.smartListColourSky,
      SmartListColour.sage => l10n.smartListColourSage,
      SmartListColour.sand => l10n.smartListColourSand,
      SmartListColour.rose => l10n.smartListColourRose,
      SmartListColour.violet => l10n.smartListColourViolet,
    };

String smartListStateName(AppLocalizations l10n, SmartListState state) =>
    switch (state) {
      SmartListState.unplayed => l10n.smartListStateUnplayed,
      SmartListState.inProgress => l10n.smartListStateInProgress,
      SmartListState.played => l10n.smartListStatePlayed,
    };

String smartListSortName(AppLocalizations l10n, SmartListSort sort) =>
    switch (sort) {
      SmartListSort.newest => l10n.smartListSortNewest,
      SmartListSort.oldest => l10n.smartListSortOldest,
      SmartListSort.shortest => l10n.smartListSortShortest,
      SmartListSort.longest => l10n.smartListSortLongest,
    };

/// The message for a problem of a list.
String smartListIssueMessage(AppLocalizations l10n, SmartListIssue issue) =>
    switch (issue) {
      SmartListIssue.name => l10n.smartListIssueName,
      SmartListIssue.podcasts => l10n.smartListIssuePodcasts,
      SmartListIssue.folders => l10n.smartListIssueFolders,
      SmartListIssue.states => l10n.smartListIssueStates,
      SmartListIssue.minutes => l10n.smartListIssueMinutes,
      SmartListIssue.publishedWithinDays => l10n.smartListIssueDays,
      SmartListIssue.words => l10n.smartListIssueWords,
      SmartListIssue.limit => l10n.smartListIssueLimit,
      SmartListIssue.tooLarge => l10n.smartListIssueTooLarge,
      SmartListIssue.id || SmartListIssue.keep => l10n.smartListIssueOther,
    };

/// "12 episodes · 8 h 40 min": the count and the total length; a + marks a
/// lower bound (some lengths unknown); no known length, only the count.
String smartListSummary(
  AppLocalizations l10n, {
  required int count,
  required Duration total,
  required int unknown,
}) {
  if (total == Duration.zero && (unknown > 0 || count == 0)) {
    return l10n.queueSummaryCount(count);
  }
  final time = episodeLength(l10n, total);
  return l10n.queueSummary(
    count,
    unknown > 0 ? l10n.queueTimeAtLeast(time) : time,
  );
}

/// The small dot in the colour token of a list: text-coloured family, never
/// amber (see design/system.md, list colour markers).
class SmartListMarker extends StatelessWidget {
  const SmartListMarker({
    super.key,
    required this.colour,
    this.size = BhcListMarkers.size,
  });

  final SmartListColour colour;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: BhcColors.of(context).listMarker(colour),
      shape: BoxShape.circle,
    ),
  );
}

/// A colour choice: the marker dot in a ring when selected (touch target of
/// [BhcSpacing.touch]); used by the list editor and the folder colour sheet.
class ColourSwatch extends StatelessWidget {
  const ColourSwatch({
    super.key,
    required this.colour,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final SmartListColour colour;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: BhcSpacing.touch,
          height: BhcSpacing.touch,
          child: Center(
            child: Container(
              width: 32,
              height: 32,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? colors.text : Colors.transparent,
                  width: 1.5,
                ),
              ),
              child: SmartListMarker(colour: colour, size: 24),
            ),
          ),
        ),
      ),
    );
  }
}
