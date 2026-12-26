import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../state/discover.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_shapes.dart';
import '../theme/bhc_tokens.dart';
import 'discover_labels.dart';

/// The language choice of Discover (design `02-explorar-primero`): an outlined
/// 44 px button with the chosen language (each in its own language; "All"
/// first in the menu, then up to three) that opens a menu of checked items.
/// The choice is Discover's: the category screens follow it. Nothing when
/// there is no language to choose.
class DiscoverLanguageMenu extends ConsumerWidget {
  const DiscoverLanguageMenu({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final state = ref.watch(discoverControllerProvider);
    if (state.languages.isEmpty) return const SizedBox.shrink();
    final chosen = state.language ?? '';
    return PopupMenuButton<String>(
      key: const ValueKey('discover-language-menu'),
      tooltip: l10n.discoverLanguageLabel,
      initialValue: chosen,
      onSelected: (v) => unawaited(
        ref
            .read(discoverControllerProvider.notifier)
            .selectLanguage(v.isEmpty ? null : v),
      ),
      itemBuilder: (_) => [
        CheckedPopupMenuItem(
          key: const ValueKey('discover-language-all'),
          value: '',
          checked: chosen.isEmpty,
          child: Text(l10n.discoverLanguageAll),
        ),
        for (final code in state.languages)
          CheckedPopupMenuItem(
            key: ValueKey('discover-language-$code'),
            value: code,
            checked: chosen == code,
            child: Text(discoverLanguageName(code)),
          ),
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: BhcSpacing.touch),
        padding: const EdgeInsetsDirectional.only(
          start: BhcSpacing.md,
          end: BhcSpacing.sm,
        ),
        decoration: BhcShapes.of(context).decoration(
          BhcShapes.of(context).card,
          side: BorderSide(color: colors.hairline, width: BhcStroke.hairline),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              chosen.isEmpty
                  ? l10n.discoverLanguageAll
                  : discoverLanguageName(chosen),
              key: const ValueKey('discover-language-current'),
              style: theme.textTheme.labelLarge,
            ),
            Icon(Icons.arrow_drop_down, size: 20, color: colors.muted),
          ],
        ),
      ),
    );
  }
}
