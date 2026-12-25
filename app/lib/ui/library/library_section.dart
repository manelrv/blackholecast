import 'package:material_ui/material_ui.dart';

import '../../data/radio/library_section_store.dart';
import '../../l10n/generated/app_localizations.dart';
import '../theme/bhc_tokens.dart';

export '../../data/radio/library_section_store.dart' show LibrarySection;

enum _Fit { withIcons, labelsOnly, stacked }

/// Material's segment: 12 dp of padding at both ends, an 18 dp icon and an
/// 8 dp gap before the label; the borders between segments take 1 dp each.
const _segmentPadding = 24.0;
const _iconAndGap = 26.0;
const _slack = 4.0;

/// How the [labels] fit [width] side by side at the current text scale.
_Fit _fit(BuildContext context, List<String> labels, double width) {
  final style = Theme.of(context).textTheme.labelLarge;
  final scaler = MediaQuery.textScalerOf(context);
  final direction = Directionality.of(context);
  var widest = 0.0;
  for (final label in labels) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      textDirection: direction,
      textScaler: scaler,
    )..layout();
    if (painter.width > widest) widest = painter.width;
    painter.dispose();
  }
  final each = (width - (labels.length - 1)) / labels.length;
  final label = widest + _segmentPadding + _slack;
  if (label + _iconAndGap <= each) return _Fit.withIcons;
  return label <= each ? _Fit.labelsOnly : _Fit.stacked;
}

/// The "Podcasts | Radio | History" switch under the Library header; like the
/// Library's view selector it is full width on a phone and at most 480 dp on
/// wide windows. When the three segments do not fit (large text, a narrow
/// window) they drop their icons and keep the labels; when even the labels
/// do not fit side by side the segments stack, so a label is never clipped.
class LibrarySectionSwitch extends StatelessWidget {
  const LibrarySectionSwitch({
    super.key,
    required this.section,
    required this.onChanged,
  });

  final LibrarySection section;
  final ValueChanged<LibrarySection> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.lg,
        BhcSpacing.edge,
        0,
      ),
      child: Semantics(
        container: true,
        label: l10n.librarySectionLabel,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SizedBox(
              width: double.infinity,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final labels = [
                    l10n.librarySectionPodcasts,
                    l10n.librarySectionRadio,
                    l10n.historyTitle,
                  ];
                  final fit = _fit(context, labels, constraints.maxWidth);
                  return SegmentedButton<LibrarySection>(
                    key: const ValueKey('library-section'),
                    showSelectedIcon: false,
                    direction: fit == _Fit.stacked
                        ? Axis.vertical
                        : Axis.horizontal,
                    segments: [
                      ButtonSegment(
                        value: LibrarySection.podcasts,
                        icon: fit == _Fit.withIcons
                            ? const Icon(Icons.mic_none)
                            : null,
                        label: Text(labels[0]),
                      ),
                      ButtonSegment(
                        value: LibrarySection.radio,
                        icon: fit == _Fit.withIcons
                            ? const Icon(Icons.radio)
                            : null,
                        label: Text(labels[1]),
                      ),
                      ButtonSegment(
                        value: LibrarySection.history,
                        icon: fit == _Fit.withIcons
                            ? const Icon(Icons.history)
                            : null,
                        label: Text(labels[2]),
                      ),
                    ],
                    selected: {section},
                    onSelectionChanged: (choice) => onChanged(choice.first),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
