import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/watched_folder.dart';
import '../l10n/generated/app_localizations.dart';
import '../state/providers.dart';
import '../state/watched_folder.dart';

/// Scans the Android watched folder when the app starts and every time it
/// comes back to the foreground, and says in a short notice how many audio
/// files were added, or why watching was turned off (T7). Sits under the
/// navigator, like `OpmlOpenAutomation`. Does nothing where the platform has no
/// watched folder.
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

  Future<void> _scan() async {
    if (!mounted || !ref.read(platformServicesProvider).watchedFolder) return;
    final result = await ref.read(watchedFolderProvider.notifier).scan();
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    final text = result.problem != null
        ? watchedFolderProblemText(l10n, result.problem!)
        : result.added > 0
        ? l10n.watchedFolderAdded(result.added)
        : null;
    if (text != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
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
