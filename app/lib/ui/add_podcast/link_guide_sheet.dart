import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';

/// Whether adding a podcast also submits it to the open podcast index. The
/// server side is not shipped yet, so the guide hides its line about it.
const submitsToIndex = false;

/// Whether the quiet "Thanks" SnackBar shows after a podcast added by link
/// was submitted to the index. Off together with [submitsToIndex] until the
/// server has its Podcast Index key; see docs/architecture.md.
const showSubmitThanks = false;

/// [showSubmitThanks] as a provider, so tests can switch it.
final submitThanksEnabledProvider = Provider<bool>((ref) => showSubmitThanks);

/// Shows the short guide on adding a podcast from the link of its page.
Future<void> showLinkGuide(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (_) => const SafeArea(child: LinkGuide()),
);

/// The guide's content: where to find the link, in plain words.
class LinkGuide extends StatelessWidget {
  const LinkGuide({super.key, this.showIndexLine = submitsToIndex});

  /// Show the line about submitting to the open podcast index.
  final bool showIndexLine;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: BhcColors.of(context).muted,
    );
    final steps = [
      l10n.linkGuideIvoox,
      l10n.linkGuideWebsite,
      l10n.linkGuideFeed,
    ];
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          BhcSpacing.edge,
          0,
          BhcSpacing.edge,
          BhcSpacing.lg,
        ),
        child: Column(
          key: const ValueKey('link-guide'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.linkGuideTitle, style: theme.textTheme.titleMedium),
            const SizedBox(height: BhcSpacing.md),
            for (final step in steps) ...[
              Text(step, style: theme.textTheme.bodyMedium),
              const SizedBox(height: BhcSpacing.sm),
            ],
            if (showIndexLine) ...[
              const SizedBox(height: BhcSpacing.xs),
              Text(l10n.linkGuideSubmitToIndex, style: muted),
            ],
          ],
        ),
      ),
    );
  }
}
