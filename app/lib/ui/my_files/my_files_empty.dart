import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import 'my_files_text.dart';

/// One way of getting a file into My files, as the empty state lists it.
class MyFilesWay {
  const MyFilesWay({required this.title, required this.body});

  final String title;
  final String body;
}

/// The ways in that work on this build, in the order the empty state lists
/// them: the file picker, and, where the platform takes dropped files
/// ([fileDrop], T6), dragging them onto the window. The share and open-with
/// way (T5) and the watched folder on Android (T7) each add their own entry
/// here, for the platforms that have them.
List<MyFilesWay> myFilesWays(
  AppLocalizations l10n, {
  bool fileDrop = false,
}) => [
  MyFilesWay(title: l10n.myFilesWayAddTitle, body: l10n.myFilesWayAddBody),
  if (fileDrop)
    MyFilesWay(title: l10n.myFilesWayDropTitle, body: l10n.myFilesWayDropBody),
];

/// The empty My files: what it is for, the accepted formats and the ways in.
class MyFilesEmpty extends StatelessWidget {
  const MyFilesEmpty({super.key, this.fileDrop = false});

  /// Whether the platform takes dropped files (lists that way in).
  final bool fileDrop;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = BhcColors.of(context).muted;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.xl,
        BhcSpacing.edge,
        BhcSpacing.xl,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.audio_file_outlined, size: 48, color: muted),
          const SizedBox(height: BhcSpacing.md),
          Text(l10n.myFilesEmptyTitle, style: theme.textTheme.titleLarge),
          const SizedBox(height: BhcSpacing.sm),
          Text(
            l10n.myFilesEmptyBody,
            style: theme.textTheme.bodyMedium?.copyWith(color: muted),
          ),
          const SizedBox(height: BhcSpacing.sm),
          Text(
            l10n.myFilesFormats(localFileCommonFormatsText()),
            key: const ValueKey('my-files-empty-formats'),
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          ),
          const SizedBox(height: BhcSpacing.lg),
          Text(l10n.myFilesWaysIntro, style: theme.textTheme.titleSmall),
          for (final way in myFilesWays(l10n, fileDrop: fileDrop))
            Padding(
              padding: const EdgeInsets.only(top: BhcSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(way.title, style: theme.textTheme.titleMedium),
                  Text(
                    way.body,
                    style: theme.textTheme.bodySmall?.copyWith(color: muted),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
