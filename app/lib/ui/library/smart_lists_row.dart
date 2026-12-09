import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/smart_list.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../lists/smart_list_editor_screen.dart';
import '../lists/smart_list_labels.dart';
import '../lists/smart_list_screen.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_typography.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';

/// The "Lists" block of the library (S4): a row of cards, one per smart list
/// (name in the display font with its colour marker, then the count and the
/// total time), and a New list card, which is there even with no lists.
class SmartListsRow extends ConsumerWidget {
  const SmartListsRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final lists = ref.watch(smartListsProvider).value ?? const <SmartList>[];
    final totals = ref.watch(smartListTotalsProvider).value ?? const {};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            BhcSpacing.edge,
            20,
            BhcSpacing.edge,
            12,
          ),
          child: Text(
            l10n.smartListsHeader,
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        // A scrolling Row, not a fixed-height ListView: as tall as its cards
        // at any text size.
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final list in lists) ...[
                  _ListCard(list: list, totals: totals[list.id]),
                  const SizedBox(width: BhcSpacing.md),
                ],
                const _NewListCard(),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

const _cardWidth = 164.0;

Decoration _cardDecoration(BuildContext context) =>
    BhcShapes.of(context).decoration(
      BhcShapes.of(context).card,
      side: BorderSide(
        color: BhcColors.of(context).hairline,
        width: BhcStroke.hairline,
      ),
    );

class _ListCard extends StatelessWidget {
  const _ListCard({required this.list, required this.totals});

  final SmartList list;
  final SmartListTotals? totals;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final t = totals;
    return InkWell(
      key: ValueKey('smart-list-${list.id}'),
      customBorder: BhcShapes.of(context).border(BhcShapes.of(context).card),
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => SmartListScreen(listId: list.id)),
      ),
      child: Container(
        width: _cardWidth,
        padding: const EdgeInsets.all(BhcSpacing.md),
        decoration: _cardDecoration(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Semantics(
                    label: smartListColourName(l10n, list.colour),
                    child: SmartListMarker(
                      key: ValueKey('smart-list-marker-${list.id}'),
                      colour: list.colour,
                    ),
                  ),
                ),
                const SizedBox(width: BhcSpacing.sm),
                Expanded(
                  child: Text(
                    list.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontFamily: BhcTypography.of(context).display,
                      fontSize: 15,
                      height: 1.2,
                      fontWeight: BhcType.medium,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: BhcSpacing.sm),
            Text(
              t == null
                  ? ' '
                  : smartListSummary(
                      l10n,
                      count: t.count,
                      total: t.total,
                      unknown: t.unknown,
                    ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            ),
          ],
        ),
      ),
    );
  }
}

class _NewListCard extends StatelessWidget {
  const _NewListCard();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return InkWell(
      key: const ValueKey('smart-list-new'),
      customBorder: BhcShapes.of(context).border(BhcShapes.of(context).card),
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => const SmartListEditorScreen()),
      ),
      child: Container(
        width: _cardWidth,
        padding: const EdgeInsets.all(BhcSpacing.md),
        decoration: _cardDecoration(context),
        child: Row(
          children: [
            const Icon(Icons.add, size: 20),
            const SizedBox(width: BhcSpacing.sm),
            Expanded(
              child: Text(
                l10n.smartListNewCard,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontFamily: BhcTypography.of(context).display,
                  fontSize: 15,
                  fontWeight: BhcType.medium,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
