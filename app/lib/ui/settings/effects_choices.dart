import 'package:material_ui/material_ui.dart';

import '../../domain/playback_effects.dart';
import '../../l10n/generated/app_localizations.dart';

/// The name of a silence trimming level.
String trimLevelLabel(AppLocalizations l10n, TrimLevel level) =>
    switch (level) {
      TrimLevel.off => l10n.trimLevelOff,
      TrimLevel.light => l10n.trimLevelLight,
      TrimLevel.medium => l10n.trimLevelMedium,
      TrimLevel.strong => l10n.trimLevelStrong,
    };

/// What a podcast's own trim choice reads: "Follow general settings" for
/// null.
String podcastTrimLabel(AppLocalizations l10n, TrimLevel? level) =>
    level == null
    ? l10n.podcastEffectFollowGeneral
    : trimLevelLabel(l10n, level);

/// What a podcast's own voice boost choice reads.
String podcastBoostLabel(AppLocalizations l10n, bool? boost) => switch (boost) {
  null => l10n.podcastEffectFollowGeneral,
  true => l10n.podcastEffectOn,
  false => l10n.podcastEffectOff,
};

/// The answer of a choice dialog: null when it was dismissed, else
/// [value] (which may itself be null: "follow the general setting").
class EffectChoice<T> {
  const EffectChoice(this.value);

  final T? value;
}

/// Asks for a podcast's own trim level: "Follow general settings" (null),
/// Off, Light, Medium or Strong.
Future<EffectChoice<TrimLevel>?> pickPodcastTrim(
  BuildContext context, {
  required TrimLevel? selected,
}) {
  final l10n = AppLocalizations.of(context);
  return showDialog<EffectChoice<TrimLevel>>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(l10n.settingsTrimSilences),
      children: [
        for (final level in <TrimLevel?>[null, ...TrimLevel.values])
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(EffectChoice(level)),
            child: Row(
              children: [
                Expanded(child: Text(podcastTrimLabel(l10n, level))),
                if (level == selected) const Icon(Icons.check),
              ],
            ),
          ),
      ],
    ),
  );
}

/// Asks for a podcast's own voice boost: "Follow general settings" (null),
/// On or Off.
Future<EffectChoice<bool>?> pickPodcastBoost(
  BuildContext context, {
  required bool? selected,
}) {
  final l10n = AppLocalizations.of(context);
  return showDialog<EffectChoice<bool>>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(l10n.settingsVoiceBoost),
      children: [
        for (final boost in const <bool?>[null, true, false])
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(EffectChoice(boost)),
            child: Row(
              children: [
                Expanded(child: Text(podcastBoostLabel(l10n, boost))),
                if (boost == selected) const Icon(Icons.check),
              ],
            ),
          ),
      ],
    ),
  );
}
