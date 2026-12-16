import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/episode_player.dart';
import '../../domain/playback_effects.dart';
import '../../domain/podcast_playback_settings.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../settings/effects_choices.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_shapes.dart';
import '../theme/bhc_tokens.dart';

/// A small indicator in the player (listen-better, S2/S3): which effects are
/// on for the playing episode (silence trimming level, voice boost), or that
/// they are paused for it when the engine could not apply them, and that the
/// podcast's sponsor chapters are skipped (D23, whatever the engine: it is
/// shown whenever the podcast's switch is on, chapters or not). Tapping it
/// opens the effects options of the episode's podcast. When none of these is
/// on it still shows, labelled with the options' name, so the effects can be
/// turned on from the player.
///
/// The effects are the podcast's own choice, else the general one. They are
/// listed only while the source playing goes through an engine that applies
/// them ([PlaybackState.effectsApplied]): on iOS the effects process
/// downloaded episodes only, so a streamed one shows the plain label.
class EffectsChip extends ConsumerWidget {
  const EffectsChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(playbackStructureProvider);
    final episode = state.episode;
    final feed = state.podcast?.feedUrl;
    // Effects are for episodes: a station has none to choose.
    if (episode == null || feed == null || state.live) {
      return const SizedBox.shrink();
    }
    final chosen = ref.watch(episodeEffectsProvider);
    final sponsors =
        ref.watch(podcastPlaybackSettingsProvider(feed)).value?.skipsSponsors ??
        false;
    final parts = <String>[
      if (chosen.active)
        if (state.effectsUnavailable)
          l10n.playerEffectsPaused
        else if (state.effectsApplied) ...[
          if (chosen.trim != TrimLevel.off)
            l10n.playerEffectsTrim(trimLevelLabel(l10n, chosen.trim)),
          if (chosen.boost) l10n.playerEffectsBoost,
        ],
      if (sponsors) l10n.playerEffectsSponsors,
    ];
    // Nothing active: the chip still opens the options, under their name.
    final label = parts.isEmpty ? l10n.playerEffectsTitle : parts.join(' · ');
    final colors = BhcColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: BhcSpacing.sm),
      child: Align(
        child: Tooltip(
          message: l10n.playerEffectsTitle,
          child: Material(
            key: const ValueKey('player-effects-chip'),
            color: colors.text.withValues(alpha: 0.03),
            shape: BhcShapes.of(context).border(
              BhcShapes.of(context).pill,
              side: BorderSide(color: colors.hairline),
            ),
            child: InkWell(
              customBorder: BhcShapes.of(context)
                  .border(BhcShapes.of(context).pill),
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
    final feed = ref.watch(playbackStructureProvider).podcast?.feedUrl;
    final own = feed == null
        ? null
        : ref.watch(podcastPlaybackSettingsProvider(feed)).value ??
              const PodcastPlaybackSettings();
    final repository = ref.read(podcastPlaybackSettingsRepositoryProvider);
    final hasEffects = ref.watch(
      platformServicesProvider.select((s) => s.hasAudioEffects),
    );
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
          if (hasEffects) ...[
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
          SwitchListTile(
            title: Text(l10n.skipSponsorChaptersTitle),
            subtitle: Text(l10n.skipSponsorChaptersHint),
            value: own?.skipsSponsors ?? false,
            onChanged: feed == null
                ? null
                : (value) => repository.setSkipSponsorChapters(feed, value),
          ),
        ],
      ),
    );
  }
}
