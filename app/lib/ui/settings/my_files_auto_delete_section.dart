import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/my_files_auto_delete.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/my_files_auto_delete.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/group_label.dart';

/// The label of a played-files choice.
String playedRuleLabel(AppLocalizations l10n, PlayedFilesRule rule) =>
    switch (rule) {
      PlayedFilesRule.never => l10n.myFilesAutoDeleteNever,
      PlayedFilesRule.whenFinished => l10n.myFilesAutoDeleteWhenFinished,
      _ => l10n.myFilesAutoDeleteAfterFinishing(rule.delay!.inDays),
    };

/// The label of an unplayed-files choice.
String unplayedRuleLabel(AppLocalizations l10n, UnplayedFilesRule rule) =>
    switch (rule) {
      UnplayedFilesRule.never => l10n.myFilesAutoDeleteNever,
      _ => l10n.myFilesAutoDeleteAfterAdding(rule.age!.inDays),
    };

/// Settings > Storage: the two automatic-deletion settings of My files (I42,
/// S9), both Never by default and kept on this device only. Choosing one
/// deletes nothing: the deletion runs when the app starts or resumes, or when
/// a file is finished; choosing records which files enter the warning list.
class MyFilesAutoDeleteSection extends ConsumerWidget {
  const MyFilesAutoDeleteSection({super.key, this.labelKey});

  /// Key of the group label (the screen scrolls to it).
  final GlobalKey? labelKey;

  Future<void> _choose(WidgetRef ref, AutoDeleteSettings settings) async {
    await ref.read(autoDeleteStoreProvider).writeSettings(settings);
    unawaited(ref.read(myFilesAutoDeleteProvider).updateWarnings());
  }

  Future<T?> _pick<T>(
    BuildContext context, {
    required String title,
    required List<T> values,
    required T selected,
    required String Function(T) label,
  }) => showDialog<T>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(title),
      children: [
        for (final value in values)
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(value),
            child: Row(
              children: [
                Expanded(child: Text(label(value))),
                if (value == selected) const Icon(Icons.check),
              ],
            ),
          ),
      ],
    ),
  );

  /// After a confirmation: a clean row where every file there is now is kept.
  Future<void> _reset(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.myFilesAutoDeleteResetTitle),
        content: Text(l10n.myFilesAutoDeleteResetBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.dialogCancel),
          ),
          TextButton(
            key: const ValueKey('settings-auto-delete-reset-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.myFilesAutoDeleteReset),
          ),
        ],
      ),
    );
    if (sure == true) {
      await ref.read(myFilesAutoDeleteProvider).resetMarks();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final settings =
        ref.watch(autoDeleteSettingsProvider).value ??
        const AutoDeleteSettings();
    final paused = ref.watch(autoDeleteMarksProvider).value?.corrupt ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GroupLabel(l10n.myFilesAutoDeleteTitle, key: labelKey),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
          child: Text(
            l10n.myFilesAutoDeleteHint,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: BhcColors.of(context).muted),
          ),
        ),
        if (paused)
          ListTile(
            key: const ValueKey('settings-auto-delete-paused'),
            leading: const Icon(Icons.pause_circle_outline),
            title: Text(l10n.myFilesAutoDeletePaused),
            trailing: TextButton(
              key: const ValueKey('settings-auto-delete-reset'),
              onPressed: () => unawaited(_reset(context, ref)),
              child: Text(l10n.myFilesAutoDeleteReset),
            ),
          ),
        ListTile(
          key: const ValueKey('settings-auto-delete-played'),
          title: Text(l10n.myFilesAutoDeletePlayedTitle),
          subtitle: Text(playedRuleLabel(l10n, settings.played)),
          onTap: () async {
            final picked = await _pick<PlayedFilesRule>(
              context,
              title: l10n.myFilesAutoDeletePlayedTitle,
              values: PlayedFilesRule.values,
              selected: settings.played,
              label: (rule) => playedRuleLabel(l10n, rule),
            );
            if (picked != null) {
              await _choose(ref, settings.copyWith(played: picked));
            }
          },
        ),
        ListTile(
          key: const ValueKey('settings-auto-delete-unplayed'),
          title: Text(l10n.myFilesAutoDeleteUnplayedTitle),
          subtitle: Text(unplayedRuleLabel(l10n, settings.unplayed)),
          onTap: () async {
            final picked = await _pick<UnplayedFilesRule>(
              context,
              title: l10n.myFilesAutoDeleteUnplayedTitle,
              values: UnplayedFilesRule.values,
              selected: settings.unplayed,
              label: (rule) => unplayedRuleLabel(l10n, rule),
            );
            if (picked != null) {
              await _choose(ref, settings.copyWith(unplayed: picked));
            }
          },
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            BhcSpacing.edge,
            0,
            BhcSpacing.edge,
            BhcSpacing.sm,
          ),
          child: Text(
            l10n.myFilesAutoDeleteUnplayedHint,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: BhcColors.of(context).muted),
          ),
        ),
      ],
    );
  }
}
