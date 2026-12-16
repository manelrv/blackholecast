import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../theme/bhc_tokens.dart';

/// What the Library shows (S4.1 of `odd/tasks/live-radio.md`): the
/// subscriptions or the radio stations.
enum LibrarySection { podcasts, radio }

/// The "Podcasts | Radio" switch under the Library header; like the Library's
/// view selector it is full width on a phone and at most 480 dp on wide
/// windows.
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
              child: SegmentedButton<LibrarySection>(
                key: const ValueKey('library-section'),
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: LibrarySection.podcasts,
                    icon: const Icon(Icons.mic_none),
                    label: Text(l10n.librarySectionPodcasts),
                  ),
                  ButtonSegment(
                    value: LibrarySection.radio,
                    icon: const Icon(Icons.radio),
                    label: Text(l10n.librarySectionRadio),
                  ),
                ],
                selected: {section},
                onSelectionChanged: (choice) => onChanged(choice.first),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
