import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/playback_effects.dart';
import '../../domain/playback_settings.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_download_settings.dart';
import '../../domain/podcast_playback_settings.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/auto_transcription.dart';
import '../../state/providers.dart';
import '../settings/effects_choices.dart';
import '../widgets/readable_width.dart';
import '../widgets/bhc_app_bar.dart';

/// Settings of one podcast (S10): Playback (a speed of its own, skip intro,
/// skip outro, silence trimming and voice boost where the platform has them; synced between devices) and Downloads (automatic downloads of
/// new episodes and how many to keep; device-local).
class PodcastSettingsScreen extends ConsumerStatefulWidget {
  const PodcastSettingsScreen({super.key, required this.podcast});

  final Podcast podcast;

  @override
  ConsumerState<PodcastSettingsScreen> createState() =>
      _PodcastSettingsScreenState();
}

class _PodcastSettingsScreenState extends ConsumerState<PodcastSettingsScreen> {
  Podcast get podcast => widget.podcast;

  /// Speed slider value while the user drags; null otherwise.
  double? _dragging;

  Future<void> _pickSkip(
    String title,
    int selected,
    Future<void> Function(int seconds) store,
  ) async {
    final l10n = AppLocalizations.of(context);
    final picked = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(title),
        children: [
          for (final seconds in skipSecondsOptions)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(seconds),
              child: Row(
                children: [
                  Expanded(child: Text(l10n.podcastSkipSeconds(seconds))),
                  if (seconds == selected) const Icon(Icons.check),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked != null) await store(picked);
  }

  Future<void> _pickTrim(TrimLevel? selected) async {
    final picked = await pickPodcastTrim(context, selected: selected);
    if (picked == null) return;
    await ref
        .read(podcastPlaybackSettingsRepositoryProvider)
        .setTrimLevel(podcast.feedUrl, picked.value);
  }

  Future<void> _pickBoost(bool? selected) async {
    final picked = await pickPodcastBoost(context, selected: selected);
    if (picked == null) return;
    await ref
        .read(podcastPlaybackSettingsRepositoryProvider)
        .setVoiceBoost(podcast.feedUrl, picked.value);
  }

  /// "Automatic transcription": follow the general setting, Always or Never
  /// (D35, S12). The Mac does the work; the choice syncs.
  Future<void> _pickAutoTranscribe(AutoTranscribe? selected) async {
    final l10n = AppLocalizations.of(context);
    final computer = ref.read(desktopKindProvider) == DesktopKind.computer;
    final picked = await showDialog<_AutoChoice>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(l10n.podcastAutoTranscribeTitle),
        children: [
          for (final choice in _AutoChoice.values)
            SimpleDialogOption(
              key: ValueKey('podcast-auto-transcribe-${choice.key}'),
              onPressed: () => Navigator.of(context).pop(choice),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(choice.label(l10n)),
                        Text(
                          choice.hint(l10n, computer: computer),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (choice.value == selected) const Icon(Icons.check),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked == null) return;
    await ref
        .read(podcastPlaybackSettingsRepositoryProvider)
        .setAutoTranscribe(podcast.feedUrl, picked.value);
  }

  Future<void> _pickKeepLimit(int selected) async {
    final l10n = AppLocalizations.of(context);
    final picked = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(l10n.podcastKeepLimitTitle),
        children: [
          for (final limit in keepLimitOptions)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(limit),
              child: Row(
                children: [
                  Expanded(child: Text(l10n.episodeCount(limit))),
                  if (limit == selected) const Icon(Icons.check),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked != null) {
      await ref
          .read(podcastDownloadSettingsRepositoryProvider)
          .setKeepLimit(podcast.feedUrl, picked);
    }
  }

  Widget _header(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleSmall
          ?.copyWith(color: Theme.of(context).colorScheme.primary),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final settings =
        ref.watch(podcastDownloadSettingsProvider(podcast.feedUrl)).value ??
        const PodcastDownloadSettings();
    final repository = ref.read(podcastDownloadSettingsRepositoryProvider);
    final playback =
        ref.watch(podcastPlaybackSettingsProvider(podcast.feedUrl)).value ??
        const PodcastPlaybackSettings();
    final playbackRepository = ref.read(
      podcastPlaybackSettingsRepositoryProvider,
    );
    // Silence trimming and voice boost need an engine that applies them (iOS
    // and Android): a platform without one does not show them.
    final hasEffects = ref.watch(
      platformServicesProvider.select((s) => s.hasAudioEffects),
    );
    final globalSpeed =
        ref.watch(playbackSettingsProvider).value?.speed ?? defaultSpeed;
    final customSpeed = playback.speed != null;
    final shownSpeed = _dragging ?? playback.speed ?? globalSpeed;
    return Scaffold(
      appBar: BhcAppBar(title: Text(l10n.podcastSettingsTitle)),
      body: ReadableInset(
        builder: (context, inset) => ListView(
          padding: inset,
          children: [
            ListTile(
              title: Text(podcast.title),
              subtitle: podcast.author == null ? null : Text(podcast.author!),
            ),
            _header(context, l10n.podcastSettingsPlayback),
            SwitchListTile(
              title: Text(l10n.podcastCustomSpeed),
              subtitle: Text(l10n.podcastCustomSpeedHint),
              value: customSpeed,
              onChanged: (value) => playbackRepository.setSpeed(
                podcast.feedUrl,
                value ? globalSpeed : null,
              ),
            ),
            ListTile(
              enabled: customSpeed,
              title: Text(l10n.podcastSpeed),
              trailing: Text(l10n.playerSpeedValue(shownSpeed)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Slider(
                semanticFormatterCallback: (v) => l10n.playerSpeedValue(v),
                min: minSpeed,
                max: maxSpeed,
                divisions: ((maxSpeed - minSpeed) * 10).round(),
                label: l10n.playerSpeedValue(shownSpeed),
                value: shownSpeed.clamp(minSpeed, maxSpeed),
                onChanged: customSpeed
                    ? (v) => setState(() => _dragging = normalizeSpeed(v))
                    : null,
                onChangeEnd: (v) {
                  setState(() => _dragging = null);
                  playbackRepository.setSpeed(podcast.feedUrl, v);
                },
              ),
            ),
            ListTile(
              title: Text(l10n.podcastSkipIntro),
              subtitle: Text(
                l10n.podcastSkipSeconds(playback.skipIntroSeconds),
              ),
              onTap: () => _pickSkip(
                l10n.podcastSkipIntro,
                playback.skipIntroSeconds,
                (seconds) =>
                    playbackRepository.setSkipIntro(podcast.feedUrl, seconds),
              ),
            ),
            ListTile(
              title: Text(l10n.podcastSkipOutro),
              subtitle: Text(
                l10n.podcastSkipSeconds(playback.skipOutroSeconds),
              ),
              onTap: () => _pickSkip(
                l10n.podcastSkipOutro,
                playback.skipOutroSeconds,
                (seconds) =>
                    playbackRepository.setSkipOutro(podcast.feedUrl, seconds),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Text(
                l10n.podcastSkipNote,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            if (hasEffects) ...[
              ListTile(
                title: Text(l10n.settingsTrimSilences),
                subtitle: Text(podcastTrimLabel(l10n, playback.trimLevel)),
                onTap: () => _pickTrim(playback.trimLevel),
              ),
              ListTile(
                title: Text(l10n.settingsVoiceBoost),
                subtitle: Text(podcastBoostLabel(l10n, playback.voiceBoost)),
                onTap: () => _pickBoost(playback.voiceBoost),
              ),
            ],
            SwitchListTile(
              title: Text(l10n.skipSponsorChaptersTitle),
              subtitle: Text(l10n.skipSponsorChaptersHint),
              value: playback.skipsSponsors,
              onChanged: (value) => playbackRepository.setSkipSponsorChapters(
                podcast.feedUrl,
                value,
              ),
            ),
            if (hasEffects)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Text(
                  l10n.podcastEffectsNote,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            const Divider(),
            _header(context, l10n.settingsTranscription),
            ListTile(
              key: const ValueKey('podcast-auto-transcribe'),
              title: Text(l10n.podcastAutoTranscribeTitle),
              subtitle: Text(
                _AutoChoice.of(playback.autoTranscribe).label(l10n),
              ),
              onTap: () => _pickAutoTranscribe(playback.autoTranscribe),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                ref.watch(desktopKindProvider) == DesktopKind.computer
                    ? l10n.podcastAutoTranscribeNoteComputer
                    : l10n.podcastAutoTranscribeNote,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const Divider(),
            _header(context, l10n.podcastSettingsDownloads),
            SwitchListTile(
              title: Text(l10n.podcastAutoDownload),
              subtitle: Text(l10n.podcastAutoDownloadHint),
              value: settings.autoDownload,
              onChanged: (value) =>
                  repository.setAutoDownload(podcast.feedUrl, value),
            ),
            ListTile(
              title: Text(l10n.podcastKeepLimit(settings.keepLimit)),
              subtitle: Text(l10n.podcastKeepLimitHint),
              onTap: () => _pickKeepLimit(settings.keepLimit),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Text(
                l10n.podcastAutoDownloadWifiNote,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The three choices of "Automatic transcription" of a podcast.
enum _AutoChoice {
  general('general', null),
  always('always', AutoTranscribe.always),
  never('never', AutoTranscribe.never);

  const _AutoChoice(this.key, this.value);

  final String key;
  final AutoTranscribe? value;

  static _AutoChoice of(AutoTranscribe? value) =>
      values.firstWhere((c) => c.value == value);

  String label(AppLocalizations l10n) => switch (this) {
    general => l10n.podcastAutoTranscribeUseGeneral,
    always => l10n.podcastAutoTranscribeAlways,
    never => l10n.podcastAutoTranscribeNever,
  };

  String hint(AppLocalizations l10n, {required bool computer}) =>
      switch (this) {
        general =>
          computer
              ? l10n.podcastAutoTranscribeGeneralHintComputer
              : l10n.podcastAutoTranscribeGeneralHint,
        always =>
          computer
              ? l10n.podcastAutoTranscribeAlwaysHintComputer
              : l10n.podcastAutoTranscribeAlwaysHint,
        never =>
          computer
              ? l10n.podcastAutoTranscribeNeverHintComputer
              : l10n.podcastAutoTranscribeNeverHint,
      };
}
