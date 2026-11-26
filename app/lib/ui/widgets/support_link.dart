import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';

/// The creator's support link (`podcast:funding`, D23, S3): "Support this
/// podcast" with the feed's own text under it when it has one. Tapping opens
/// the address, as the feed wrote it, in the external browser. Nothing shows
/// when [podcast] has no link.
class SupportLink extends ConsumerWidget {
  const SupportLink({
    super.key,
    required this.podcast,
    this.inset = BhcSpacing.edge,
  });

  final Podcast podcast;

  /// Space at both sides of the row.
  final double inset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = podcast.fundingUrl;
    if (url == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final text = podcast.fundingText;
    return ListTile(
      key: const ValueKey('support-link'),
      contentPadding: EdgeInsets.symmetric(horizontal: inset),
      leading: Icon(Icons.favorite_border, color: colors.muted),
      title: Text(l10n.podcastSupport),
      subtitle: text == null
          ? null
          : Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            ),
      trailing: Icon(Icons.open_in_new, size: 18, color: colors.muted),
      onTap: () => unawaited(_open(context, ref, url)),
    );
  }

  Future<void> _open(BuildContext context, WidgetRef ref, String url) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final message = AppLocalizations.of(context).podcastSupportOpenFailed;
    var opened = false;
    try {
      opened = await ref.read(externalLinkOpenerProvider).open(url);
    } catch (_) {
      // Treated as not opened.
    }
    if (!opened) messenger?.showSnackBar(SnackBar(content: Text(message)));
  }
}
