import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/download.dart';
import '../../domain/playback_effects.dart';
import '../../domain/podcast_playback_settings.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../settings/effects_choices.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';

/// A small indicator in the player (listen-better, S2/S3): which effects are
/// on for the playing episode (silence trimming level, voice boost), or that
/// they are paused for it when the engine could not apply them. Tapping it
/// opens the effects options of the episode's podcast. Nothing shows when no
/// effect is on.
///
/// The effects are the podcast's own choice, else the general one. On iOS the
/// effects process downloaded episodes only, so a streamed one shows nothing.
class EffectsChip extends ConsumerWidget {
  const EffectsChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(playbackStateProvider).value;
    final episode = state?.episode;
    final feed = state?.podcast?.feedUrl;
    if (episode == null || feed == null) return const SizedBox.shrink();
    final chosen = ref.watch(episodeEffectsProvider);
    final downloaded =
        ref
            .watch(podcastDownloadsProvider(feed))
            .value?[episode.guid]
            ?.status ==
        DownloadStatus.downloaded;
    final String label;
    if (!chosen.active) {
      return const SizedBox.shrink();
    } else if (state!.effectsUnavailable) {
      label = l10n.playerEffectsPaused;
    } else if (defaultTargetPlatform == TargetPlatform.iOS && !downloaded) {
      return const SizedBox.shrink();
    } else {
      label = [
        if (chosen.trim != TrimLevel.off)
          l10n.playerEffectsTrim(trimLevelLabel(l10n, chosen.trim)),
        if (chosen.boost) l10n.playerEffectsBoost,
      ].join(' · ');
    }
    final colors = BhcColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: BhcSpacing.sm),
      child: Align(
        child: Tooltip(
          message: l10n.playerEffectsTitle,
          child: Material(
            key: const ValueKey('player-effects-chip'),
            color: colors.text.withValues(alpha: 0.03),
            shape: StadiumBorder(side: BorderSide(color: colors.hairline)),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: () => showEffectsSheet(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: BhcSpacing.md,
                  vertical: BhcSpacing.sm,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.graphic_eq, size: 16, color: colors.muted),
                    const SizedBox(width: BhcSpacing.sm),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.text),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens the effects options of the playing episode's podcast.
Future<void> showEffectsSheet(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => const _EffectsSheet(),
    );

/// The trim level and voice boost of the playing episode's podcast, saved
/// (and synced) as that podcast's own choice.
class _EffectsSheet extends ConsumerWidget {
  const _EffectsSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final feed = ref.watch(playbackStateProvider).value?.podcast?.feedUrl;
    final own = feed == null
        ? null
        : ref.watch(podcastPlaybackSettingsProvider(feed)).value ??
              const PodcastPlaybackSettings();
    final repository = ref.read(podcastPlaybackSettingsRepositoryProvider);
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            l10n.playerEffectsTitle,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
            child: Text(
              l10n.playerEffectsPodcastHint,
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ),
          ListTile(
            title: Text(l10n.settingsTrimSilences),
            subtitle: Text(podcastTrimLabel(l10n, own?.trimLevel)),
            enabled: feed != null,
            onTap: () async {
              final picked = await pickPodcastTrim(
                context,
                selected: own?.trimLevel,
              );
              if (picked != null && feed != null) {
                await repository.setTrimLevel(feed, picked.value);
              }
            },
          ),
          ListTile(
            title: Text(l10n.settingsVoiceBoost),
            subtitle: Text(podcastBoostLabel(l10n, own?.voiceBoost)),
            enabled: feed != null,
            onTap: () async {
              final picked = await pickPodcastBoost(
                context,
                selected: own?.voiceBoost,
              );
              if (picked != null && feed != null) {
                await repository.setVoiceBoost(feed, picked.value);
              }
            },
          ),
        ],
      ),
    );
  }
}
