import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/watched_folder.dart';
import '../l10n/generated/app_localizations.dart';
import '../state/providers.dart';
import '../state/watched_folder.dart';

/// Scans the Android watched folder when the app starts and every time it
/// comes back to the foreground (T7), and tells the user, in a snackbar on
/// whatever screen is showing, what any scan did: how many audio files were
/// added, how many were refused (their reasons are in My files), or why
/// watching was turned off. Sits under the navigator, like
/// `OpmlOpenAutomation`. Does nothing where the platform has no watched folder.
class WatchedFolderAutomation extends ConsumerStatefulWidget {
  const WatchedFolderAutomation({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<WatchedFolderAutomation> createState() =>
      _WatchedFolderAutomationState();
}

class _WatchedFolderAutomationState
    extends ConsumerState<WatchedFolderAutomation>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scan());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _scan();
  }

  void _scan() {
    if (!mounted || !ref.read(platformServicesProvider).watchedFolder) return;
    ref.read(watchedFolderProvider.notifier).scan();
  }

  void _show(WatchedFolderScanResult result) {
    final l10n = AppLocalizations.of(context);
    final problem = result.problem;
    final lines = problem != null
        ? [watchedFolderProblemText(l10n, problem)]
        : [
            if (result.added > 0) l10n.watchedFolderAdded(result.added),
            if (result.refused > 0) l10n.watchedFolderRefused(result.refused),
          ];
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [for (final line in lines) Text(line)],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(platformServicesProvider).watchedFolder) {
      ref.listen(watchedFolderNoticeProvider, (previous, notice) {
        if (notice != null && mounted) _show(notice.result);
      });
    }
    return widget.child;
  }
}

/// The explanation of [problem] for the user.
String watchedFolderProblemText(
  AppLocalizations l10n,
  WatchedFolderProblem problem,
) => switch (problem) {
  WatchedFolderProblem.revoked => l10n.watchedFolderRevoked,
  WatchedFolderProblem.missing => l10n.watchedFolderMissing,
  WatchedFolderProblem.pickFailed => l10n.watchedFolderPickFailed,
};
