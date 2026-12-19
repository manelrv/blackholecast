import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/platform_services.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart' show platformServicesProvider;
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import 'my_files_text.dart';

/// One way of getting a file into My files, as the empty state lists it.
class MyFilesWay {
  const MyFilesWay({required this.title, required this.body});

  final String title;
  final String body;
}

/// The ways in that work on this platform, in the order the empty state lists
/// them: the file picker everywhere; dragging files onto the window where the
/// platform takes drops (T6, macOS); Open with / Share on iOS and Android
/// (T5); the watched folder on Android (T7).
List<MyFilesWay> myFilesWays(
  AppLocalizations l10n,
  PlatformServices services,
) => [
  MyFilesWay(title: l10n.myFilesWayAddTitle, body: l10n.myFilesWayAddBody),
  if (services.fileDrop)
    MyFilesWay(title: l10n.myFilesWayDropTitle, body: l10n.myFilesWayDropBody),
  if (services.shareIntake)
    MyFilesWay(
      title: l10n.myFilesWayShareTitle,
      body: l10n.myFilesWayShareBody,
    ),
  if (services.watchedFolder)
    MyFilesWay(
      title: l10n.myFilesWayFolderTitle,
      body: l10n.myFilesWayFolderBody,
    ),
];

/// The empty My files: what it is for, the accepted formats and the ways in.
class MyFilesEmpty extends ConsumerWidget {
  const MyFilesEmpty({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
          for (final way in myFilesWays(
            l10n,
            ref.watch(platformServicesProvider),
          ))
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
