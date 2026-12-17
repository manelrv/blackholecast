import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';

/// A small warning on a library row or tile whose feed was skipped because its saved
/// login cannot be read (the podcast screen explains and offers to sign in).
class LoginUnreadableMarker extends ConsumerWidget {
  const LoginUnreadableMarker({super.key, required this.feedUrl});

  final Uri feedUrl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = normalizeFeedUrl(feedUrl);
    final unreadable = ref.watch(
      loginUnreadableFeedsProvider.select(
        (feeds) => feeds.value?.contains(key) ?? false,
      ),
    );
    if (!unreadable) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return Tooltip(
      message: l10n.libraryLoginUnreadable,
      child: Icon(
        Icons.lock_outline,
        size: 20,
        semanticLabel: l10n.libraryLoginUnreadable,
        color: Theme.of(context).colorScheme.error,
      ),
    );
  }
}
