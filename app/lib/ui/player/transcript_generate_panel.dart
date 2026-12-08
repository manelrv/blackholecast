import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/language_names.dart';
import '../../domain/download.dart';
import '../../domain/network_status.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/transcription_jobs.dart';
import '../../domain/transcription_model.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../../state/transcribe_requests.dart';
import '../episode/episode_detail_screen.dart';
import '../episode/transcribe_advice.dart';
import '../settings/transcription_models_section.dart'
    show modelFailureText, modelName;
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/format_bytes.dart';
import 'transcript_entry.dart';

/// The text of a failed job's reason (the `detail` is for logs only).
String transcribeFailureText(
  AppLocalizations l10n,
  TranscriptionJobFailure failure,
) => switch (failure) {
  TranscriptionJobFailure.modelInvalid => l10n.transcribeFailureModelInvalid,
  TranscriptionJobFailure.audioUnreadable =>
    l10n.transcribeFailureAudioUnreadable,
  TranscriptionJobFailure.audioUnsupported =>
    l10n.transcribeFailureAudioUnsupported,
  TranscriptionJobFailure.engineFailed => l10n.transcribeFailureEngineFailed,
  TranscriptionJobFailure.unsupportedDevice =>
    l10n.transcribeFailureUnsupportedDevice,
  TranscriptionJobFailure.noText => l10n.transcribeFailureNoText,
  TranscriptionJobFailure.saveFailed => l10n.transcribeFailureSaveFailed,
  TranscriptionJobFailure.inputsGone => l10n.transcribeFailureInputsGone,
};

/// How the languages are named in the picker: each in its own language.
const _languageNames = languageEndonyms;

/// The picker's codes: the named languages first, then the rest by code.
List<String> _pickerCodes() {
  final rest =
      whisperLanguageCodes.where((c) => !_languageNames.containsKey(c)).toList()
        ..sort();
  return [..._languageNames.keys, ...rest];
}

final _allowMobileDataProvider = StreamProvider.autoDispose<bool>(
  (ref) => ref
      .watch(playbackSettingsRepositoryProvider)
      .watch()
      .map((s) => s.allowMobileData),
);

/// The "transcribe this episode" half of the transcript sheet (D34, S7, design
/// 01 frames b-d): the model choice and its download, then the job's progress,
/// the pause for heat, the cancel with confirmation, the failure with a retry,
/// and the "one at a time" explanation. When the job is done it calls
/// [onGenerated] and the sheet shows the transcript.
class GenerateTranscriptPanel extends ConsumerStatefulWidget {
  const GenerateTranscriptPanel({
    super.key,
    required this.podcast,
    required this.episode,
    required this.appLocale,
    required this.onGenerated,
    required this.onClose,
  });

  final Podcast podcast;
  final Episode episode;

  /// The app's locale tag, the language of last resort (see
  /// [whisperLanguageFor]).
  final String? appLocale;

  /// The job finished and the transcript is saved.
  final VoidCallback onGenerated;

  /// Closes the sheet ("Not now", opening the other episode).
  final VoidCallback onClose;

  @override
  ConsumerState<GenerateTranscriptPanel> createState() =>
      _GenerateTranscriptPanelState();
}

class _GenerateTranscriptPanelState
    extends ConsumerState<GenerateTranscriptPanel> {
  /// The model the user picked; null until then (see [_initialModel]).
  TranscriptionModelId? _picked;

  /// The choice is open even though a model is ready ("Change model").
  var _changing = false;

  /// The user asked to download and transcribe: start once it is ready.
  var _startWhenReady = false;

  /// The language the user picked, when the app cannot tell.
  String? _pickedLanguage;

  /// The language rule found nothing and the engine refused: ask.
  var _askLanguage = false;

  /// Why the last start was refused, shown in the panel.
  String? _refusal;

  var _doneReported = false;

  ({Uri feedUrl, String guid}) get _id =>
      (feedUrl: widget.podcast.feedUrl, guid: widget.episode.guid);

  String? get _language =>
      _pickedLanguage ??
      whisperLanguageFor(
        feedLanguage: widget.podcast.language,
        appLocale: widget.appLocale,
      );

  bool get _isCatalan =>
      whisperLanguageCode(widget.podcast.language) == 'ca' ||
      (whisperLanguageCode(widget.podcast.language) == null &&
          whisperLanguageCode(widget.appLocale) == 'ca');

  TranscriptionModelId _initialModel(
    Map<TranscriptionModelId, ModelStatus> statuses,
    TranscriptionModelId defaultId,
  ) {
    bool ready(TranscriptionModelId id) =>
        statuses[id]?.phase == ModelPhase.ready;
    if (ready(defaultId)) return defaultId;
    for (final model in transcriptionModels) {
      if (ready(model.id)) return model.id;
    }
    for (final model in transcriptionModels) {
      final phase = statuses[model.id]?.phase;
      if (phase == ModelPhase.downloading ||
          phase == ModelPhase.verifying ||
          phase == ModelPhase.paused) {
        return model.id;
      }
    }
    return _isCatalan ? TranscriptionModelId.best : defaultId;
  }

  Future<void> _start(TranscriptionModelId id) async {
    final language = _language;
    if (language == null) return;
    final result = await ref
        .read(transcriptionJobsProvider)
        .start(
          widget.podcast.feedUrl,
          widget.episode,
          modelId: id,
          language: language,
        );
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _askLanguage = result == TranscriptionStart.unsupportedLanguage;
      _refusal = switch (result) {
        TranscriptionStart.started || TranscriptionStart.alreadyRunning => null,
        TranscriptionStart.busy => l10n.transcribeBusyGeneric,
        TranscriptionStart.notDownloaded => l10n.transcribeFailureInputsGone,
        TranscriptionStart.modelNotReady => l10n.transcribeFailureModelInvalid,
        TranscriptionStart.unsupportedLanguage => l10n.transcribeLanguageHint,
      };
    });
  }

  Future<void> _onStartPressed(
    TranscriptionModelId id,
    ModelStatus status,
  ) async {
    // Slower than the audio on this device: say so first (T4); the user can
    // still go on.
    if (!await confirmTranscriptionSpeed(
      context,
      ref,
      widget.podcast,
      widget.episode,
      model: id,
    )) {
      return;
    }
    if (!mounted) return;
    if (status.phase == ModelPhase.ready) {
      unawaited(_start(id));
      return;
    }
    setState(() {
      _startWhenReady = true;
      _refusal = null;
    });
    unawaited(ref.read(transcriptionModelManagerProvider).download(id));
  }

  Future<void> _confirmCancel() async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.transcribeCancelTitle),
        content: Text(l10n.transcribeCancelBody),
        actions: [
          TextButton(
            key: const ValueKey('transcribe-cancel-keep'),
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.transcribeCancelKeep),
          ),
          TextButton(
            key: const ValueKey('transcribe-cancel-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.transcribeCancel),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref
          .read(transcriptionJobsProvider)
          .cancel(widget.podcast.feedUrl, widget.episode.guid);
    }
  }

  @override
  Widget build(BuildContext context) {
    final jobs = ref.read(transcriptionJobsProvider);
    final job =
        ref.watch(transcriptionJobStateProvider(_id)).value ??
        jobs.stateOf(widget.podcast.feedUrl, widget.episode.guid);
    final statuses = ref.watch(transcriptionModelStatusesProvider).value ?? {};
    final defaultId =
        ref.watch(defaultTranscriptionModelProvider).value ??
        TranscriptionModelId.standard;
    final selected = _picked ?? _initialModel(statuses, defaultId);

    // The download the user asked for ended: go on, or stop waiting.
    ref.listen(transcriptionModelStatusesProvider, (_, next) {
      if (!_startWhenReady) return;
      final status = next.value?[selected];
      if (status == null) return;
      if (status.phase == ModelPhase.ready) {
        _startWhenReady = false;
        unawaited(_start(selected));
      } else if (status.phase == ModelPhase.paused ||
          (status.phase == ModelPhase.absent && status.failure != null)) {
        _startWhenReady = false;
      }
    });

    switch (job.phase) {
      case TranscriptionJobPhase.done:
        if (!_doneReported) {
          _doneReported = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) widget.onGenerated();
          });
        }
        return const Center(child: CircularProgressIndicator());
      case TranscriptionJobPhase.running:
      case TranscriptionJobPhase.pausedHot:
      case TranscriptionJobPhase.pausedBackground:
        return _Running(
          job: job,
          desktop: ref.watch(platformServicesProvider).desktopWindow,
          onCancel: () => unawaited(_confirmCancel()),
        );
      case TranscriptionJobPhase.failed:
        return _Failed(
          failure: job.failure ?? TranscriptionJobFailure.engineFailed,
          onRetry: () {
            final status = statuses[selected] ?? const ModelStatus.absent();
            if (status.phase == ModelPhase.ready) {
              unawaited(_start(selected));
            } else {
              jobs.dismiss(widget.podcast.feedUrl, widget.episode.guid);
            }
          },
        );
      case TranscriptionJobPhase.idle:
        break;
    }

    final waiting = ref.watch(
      pendingTranscriptionsProvider.select(
        (m) => m.containsKey(
          episodeKeyOf(widget.podcast.feedUrl, widget.episode.guid),
        ),
      ),
    );
    final download = ref.watch(
      podcastDownloadsProvider(widget.podcast.feedUrl)
          .select((v) => v.value?[widget.episode.guid]),
    );
    if (waiting && download?.status != DownloadStatus.downloaded) {
      final total = download?.totalBytes;
      return _WaitingDownload(
        progress: download == null || total == null || total <= 0
            ? 0
            : (download.bytes / total).clamp(0.0, 1.0),
        onCancel: () => ref
            .read(pendingTranscriptionsProvider.notifier)
            .remove(widget.podcast.feedUrl, widget.episode.guid),
        onClose: widget.onClose,
      );
    }

    final other = jobs.active;
    if (other != null &&
        !(normalizeFeedUrl(other.feedUrl) ==
                normalizeFeedUrl(widget.podcast.feedUrl) &&
            other.guid == widget.episode.guid)) {
      return _Busy(other: other, onClose: widget.onClose);
    }

    return _Choice(
      podcast: widget.podcast,
      episode: widget.episode,
      statuses: statuses,
      selected: selected,
      expanded: _changing,
      isCatalan: _isCatalan,
      language: _language,
      needsLanguage: _language == null || _askLanguage,
      refusal: _refusal,
      onPick: (id) => setState(() {
        _picked = id;
        _refusal = null;
      }),
      onChange: () => setState(() => _changing = true),
      onLanguage: (code) => setState(() {
        _pickedLanguage = code;
        _askLanguage = false;
        _refusal = null;
      }),
      onStart: () => unawaited(
        _onStartPressed(
          selected,
          statuses[selected] ?? const ModelStatus.absent(),
        ),
      ),
      onCancelDownload: () => unawaited(
        ref.read(transcriptionModelManagerProvider).cancel(selected),
      ),
      onClose: widget.onClose,
      pickedLanguage: _pickedLanguage,
    );
  }
}

/// The model choice, its notices and the download.
class _Choice extends ConsumerWidget {
  const _Choice({
    required this.podcast,
    required this.episode,
    required this.statuses,
    required this.selected,
    required this.expanded,
    required this.isCatalan,
    required this.language,
    required this.needsLanguage,
    required this.refusal,
    required this.onPick,
    required this.onChange,
    required this.onLanguage,
    required this.onStart,
    required this.onCancelDownload,
    required this.onClose,
    required this.pickedLanguage,
  });

  final Podcast podcast;
  final Episode episode;
  final Map<TranscriptionModelId, ModelStatus> statuses;
  final TranscriptionModelId selected;
  final bool expanded;
  final bool isCatalan;
  final String? language;
  final bool needsLanguage;
  final String? refusal;
  final ValueChanged<TranscriptionModelId> onPick;
  final VoidCallback onChange;
  final ValueChanged<String> onLanguage;
  final VoidCallback onStart;
  final VoidCallback onCancelDownload;
  final VoidCallback onClose;
  final String? pickedLanguage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final locale = Localizations.localeOf(context).toString();
    final status = statuses[selected] ?? const ModelStatus.absent();
    final model = transcriptionModel(selected);
    final name = modelName(l10n, selected);
    final ready = status.phase == ModelPhase.ready;
    final transferring =
        status.phase == ModelPhase.downloading ||
        status.phase == ModelPhase.verifying;

    if (transferring) {
      final percent = (status.progress * 100).floor();
      return _Scroll(
        children: [
          Text(
            status.phase == ModelPhase.verifying
                ? l10n.modelStateVerifying
                : l10n.transcribeModelDownloading(name, percent),
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: BhcSpacing.sm),
          LinearProgressIndicator(
            key: const ValueKey('transcribe-model-progress'),
            value: status.phase == ModelPhase.verifying
                ? null
                : status.progress,
          ),
          const SizedBox(height: BhcSpacing.xs),
          if (status.phase == ModelPhase.downloading)
            Text(
              l10n.transcribeModelProgress(
                formatBytes(status.receivedBytes, locale),
                formatBytes(status.totalBytes, locale),
              ),
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            ),
          const SizedBox(height: BhcSpacing.lg),
          if (status.phase == ModelPhase.downloading)
            OutlinedButton(
              key: const ValueKey('transcribe-cancel-download'),
              onPressed: onCancelDownload,
              child: Text(l10n.transcribeCancelDownload),
            ),
          const SizedBox(height: BhcSpacing.lg),
          _Privacy(text: l10n.transcribeAudioStays),
        ],
      );
    }

    final showChoice = !ready || expanded;
    final minutes = episode.duration?.inMinutes;
    String line(TranscriptionModel m) {
      final size = formatBytes(m.bytes, locale);
      if (minutes == null || minutes <= 0) {
        return l10n.transcribeModelLine(size, m.minutesPerHour);
      }
      final estimate = (m.minutesPerHour * minutes / 60).ceil();
      return l10n.transcribeModelLineEstimate(
        size,
        m.minutesPerHour,
        estimate < 1 ? 1 : estimate,
      );
    }

    final allowMobile = ref.watch(_allowMobileDataProvider).value ?? false;
    final network = ref.watch(networkTypeProvider).value;
    final free = ref.watch(transcriptionFreeSpaceProvider).value;
    final notice = [
      if (allowMobile)
        l10n.transcribeNetworkAnyNetwork
      else
        switch (network) {
          NetworkType.wifi => l10n.transcribeNetworkWifiOnlyConnected,
          NetworkType.mobile => l10n.transcribeNetworkWifiOnlyOnMobile,
          _ => l10n.transcribeNetworkWifiOnly,
        },
      if (free != null) l10n.transcribeFreeSpace(formatBytes(free, locale)),
    ].join(' · ');
    final failure = status.failure;

    return _Scroll(
      children: [
        Text(
          l10n.transcribeIntro,
          style: theme.textTheme.bodyMedium?.copyWith(color: colors.muted),
        ),
        const SizedBox(height: BhcSpacing.lg),
        if (showChoice) ...[
          Text(
            l10n.transcribeModelHeading,
            style: theme.textTheme.labelLarge?.copyWith(color: colors.muted),
          ),
          const SizedBox(height: BhcSpacing.sm),
          for (final m in transcriptionModels)
            _ModelOption(
              model: m,
              selected: m.id == selected,
              name: modelName(l10n, m.id),
              line: line(m),
              ready: statuses[m.id]?.phase == ModelPhase.ready,
              recommended: m.id == TranscriptionModelId.best
                  ? isCatalan
                  : !isCatalan,
              recommendedCatalan:
                  m.id == TranscriptionModelId.best && isCatalan,
              onTap: () => onPick(m.id),
            ),
          const SizedBox(height: BhcSpacing.sm),
          Row(
            children: [
              Icon(Icons.wifi, size: 16, color: colors.muted),
              const SizedBox(width: BhcSpacing.sm),
              Expanded(
                child: Text(
                  notice,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                  ),
                ),
              ),
            ],
          ),
        ],
        if (needsLanguage) ...[
          const SizedBox(height: BhcSpacing.md),
          _LanguagePicker(value: pickedLanguage, onChanged: onLanguage),
        ],
        if (failure != null) ...[
          const SizedBox(height: BhcSpacing.md),
          Text(
            modelFailureText(l10n, failure, status.neededBytes, locale),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ],
        if (refusal != null) ...[
          const SizedBox(height: BhcSpacing.md),
          Text(refusal!, style: TextStyle(color: theme.colorScheme.error)),
        ],
        const SizedBox(height: BhcSpacing.lg),
        FilledButton(
          key: const ValueKey('transcribe-start'),
          onPressed: language == null ? null : onStart,
          child: Text(
            ready
                ? l10n.transcribeStartWith(name)
                : l10n.transcribeDownloadAndStart(
                    formatBytes(model.bytes, locale),
                  ),
          ),
        ),
        const SizedBox(height: BhcSpacing.sm),
        if (ready && !expanded)
          TextButton(
            key: const ValueKey('transcribe-change-model'),
            onPressed: onChange,
            child: Text(l10n.transcribeChangeModel),
          )
        else
          TextButton(
            key: const ValueKey('transcribe-not-now'),
            onPressed: onClose,
            child: Text(l10n.transcribeNotNow),
          ),
        const SizedBox(height: BhcSpacing.md),
        _Privacy(text: l10n.transcribeAudioStays),
      ],
    );
  }
}

class _Scroll extends StatelessWidget {
  const _Scroll({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: ListView(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.lg,
        BhcSpacing.sm,
        BhcSpacing.lg,
        BhcSpacing.xl,
      ),
      children: children,
    ),
  );
}

class _Privacy extends StatelessWidget {
  const _Privacy({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.lock_outline, size: 16, color: colors.muted),
        const SizedBox(width: BhcSpacing.sm),
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: colors.muted),
          ),
        ),
      ],
    );
  }
}

class _ModelOption extends StatelessWidget {
  const _ModelOption({
    required this.model,
    required this.selected,
    required this.name,
    required this.line,
    required this.ready,
    required this.recommended,
    required this.recommendedCatalan,
    required this.onTap,
  });

  final TranscriptionModel model;
  final bool selected;
  final String name;
  final String line;
  final bool ready;
  final bool recommended;
  final bool recommendedCatalan;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final radius = BorderRadius.circular(BhcShapes.of(context).card);
    return Padding(
      padding: const EdgeInsets.only(bottom: BhcSpacing.sm),
      child: Semantics(
        inMutuallyExclusiveGroup: true,
        selected: selected,
        child: Material(
          color: colors.text.withValues(alpha: selected ? 0.06 : 0.02),
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(
              color: selected ? colors.text : colors.hairline,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: InkWell(
            key: ValueKey('transcribe-model-${model.id.name}'),
            customBorder: RoundedRectangleBorder(borderRadius: radius),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(BhcSpacing.md),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    selected
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    size: 20,
                    color: selected ? colors.text : colors.muted,
                  ),
                  const SizedBox(width: BhcSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text.rich(
                          TextSpan(
                            text: name,
                            children: [
                              if (recommended && !recommendedCatalan)
                                TextSpan(
                                  text: '  ${l10n.transcribeRecommended}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.muted,
                                  ),
                                ),
                              if (ready)
                                TextSpan(
                                  text: '  ${l10n.modelStateReady}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.muted,
                                  ),
                                ),
                            ],
                          ),
                          style: theme.textTheme.titleMedium,
                        ),
                        Text(
                          line,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.muted,
                          ),
                        ),
                        if (model.warmsDevice)
                          Text(
                            l10n.transcribeModelWarms,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.muted,
                            ),
                          ),
                        if (recommendedCatalan)
                          Text(
                            l10n.transcribeRecommendedCatalan,
                            style: theme.textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Asks for the language when neither the feed nor the app locale gives one
/// the engine knows (the engine never guesses).
class _LanguagePicker extends StatelessWidget {
  const _LanguagePicker({required this.value, required this.onChanged});

  final String? value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.transcribeLanguageHint,
          style: theme.textTheme.bodySmall?.copyWith(
            color: BhcColors.of(context).muted,
          ),
        ),
        DropdownButton<String>(
          key: const ValueKey('transcribe-language-picker'),
          isExpanded: true,
          value: value,
          hint: Text(l10n.transcribeLanguageLabel),
          items: [
            for (final code in _pickerCodes())
              DropdownMenuItem(
                value: code,
                child: Text(_languageNames[code] ?? code.toUpperCase()),
              ),
          ],
          onChanged: (code) {
            if (code != null) onChanged(code);
          },
        ),
      ],
    );
  }
}

class _Running extends StatelessWidget {
  const _Running({
    required this.job,
    required this.desktop,
    required this.onCancel,
  });

  final TranscriptionJobState job;

  /// On a desktop the job never pauses (only iOS does, see
  /// `transcriptionForegroundProvider`) and there is no phone to plug in.
  final bool desktop;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final locale = Localizations.localeOf(context).toString();
    final background = job.phase == TranscriptionJobPhase.pausedBackground;
    final hot = job.phase == TranscriptionJobPhase.pausedHot || background;
    final percent = transcriptPercent(job.progress);
    final remaining = job.remaining;
    final detail = [
      if (background)
        l10n.transcribePausedBackgroundDetail(percent)
      else if (hot)
        l10n.transcribePausedHotDetail(percent)
      else ...[
        if (remaining != null)
          l10n.transcribeRemaining(transcriptMinutesLeft(remaining))
        else
          l10n.transcribePreparing,
      ],
    ];
    Widget hint(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(bottom: BhcSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: colors.muted),
          const SizedBox(width: BhcSpacing.sm),
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
    return _Scroll(
      children: [
        if (hot) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                background ? Icons.pause_circle_outline : Icons.thermostat,
                size: 20,
                color: colors.muted,
              ),
              const SizedBox(width: BhcSpacing.sm),
              Expanded(
                child: Text(
                  background
                      ? l10n.transcribePausedBackground
                      : l10n.transcribePausedHot,
                  style: theme.textTheme.titleMedium,
                ),
              ),
            ],
          ),
        ] else
          Text(l10n.transcribeRunningTitle, style: theme.textTheme.titleMedium),
        const SizedBox(height: BhcSpacing.md),
        Row(
          children: [
            Expanded(
              child: LinearProgressIndicator(
                key: const ValueKey('transcribe-progress'),
                value: job.progress.clamp(0.0, 1.0),
                color: hot ? colors.muted : null,
              ),
            ),
            const SizedBox(width: BhcSpacing.md),
            Text(
              NumberFormat.percentPattern(locale).format(percent / 100),
              style: theme.textTheme.titleMedium,
            ),
          ],
        ),
        const SizedBox(height: BhcSpacing.xs),
        Text(
          detail.join(' · '),
          style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
        ),
        if (!hot && job.chunk > 0)
          Text(
            l10n.transcribeChunk(job.chunk, job.chunkCount),
            style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
          ),
        if (!hot && job.throttled)
          Text(
            l10n.transcribeThrottled,
            key: const ValueKey('transcribe-throttled'),
            style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
          ),
        const SizedBox(height: BhcSpacing.lg),
        if (!hot) ...[
          hint(Icons.headphones_outlined, l10n.transcribeHintListening),
          if (desktop)
            hint(Icons.desktop_windows_outlined, l10n.transcribeHintOpenDesktop)
          else ...[
            hint(Icons.phone_iphone, l10n.transcribeHintOpen),
            hint(Icons.power_outlined, l10n.transcribeHintPlugged),
          ],
        ],
        const SizedBox(height: BhcSpacing.md),
        OutlinedButton(
          key: const ValueKey('transcribe-cancel'),
          onPressed: onCancel,
          child: Text(l10n.transcribeCancel),
        ),
      ],
    );
  }
}

/// The episode is downloading because the user asked to transcribe it: the
/// job starts when it is done (transcripts more S3).
class _WaitingDownload extends StatelessWidget {
  const _WaitingDownload({
    required this.progress,
    required this.onCancel,
    required this.onClose,
  });

  final double progress;
  final VoidCallback onCancel;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return _Scroll(
      children: [
        Text(
          l10n.transcribeDownloadingFor(transcriptPercent(progress)),
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: BhcSpacing.sm),
        LinearProgressIndicator(
          key: const ValueKey('transcribe-waiting-progress'),
          value: progress,
        ),
        const SizedBox(height: BhcSpacing.lg),
        OutlinedButton(
          key: const ValueKey('transcribe-waiting-cancel'),
          onPressed: () {
            onCancel();
            onClose();
          },
          child: Text(l10n.transcribeDontTranscribe),
        ),
      ],
    );
  }
}

class _Failed extends StatelessWidget {
  const _Failed({required this.failure, required this.onRetry});

  final TranscriptionJobFailure failure;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return _Scroll(
      children: [
        Text(l10n.transcribeFailedTitle, style: theme.textTheme.titleMedium),
        const SizedBox(height: BhcSpacing.sm),
        Text(
          transcribeFailureText(l10n, failure),
          style: TextStyle(color: theme.colorScheme.error),
        ),
        const SizedBox(height: BhcSpacing.lg),
        FilledButton(
          key: const ValueKey('transcribe-retry'),
          onPressed: onRetry,
          child: Text(l10n.transcribeRetry),
        ),
      ],
    );
  }
}

/// Another episode is being transcribed: one at a time (design 02 is the
/// queue; this slice refuses instead of queueing).
class _Busy extends ConsumerWidget {
  const _Busy({required this.other, required this.onClose});

  final ({Uri feedUrl, String guid}) other;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final podcasts = ref.watch(subscriptionsProvider).value ?? const [];
    Podcast? podcast;
    Episode? episode;
    for (final p in podcasts) {
      if (normalizeFeedUrl(p.feedUrl) != normalizeFeedUrl(other.feedUrl)) {
        continue;
      }
      for (final e in p.episodes) {
        if (e.guid == other.guid) {
          podcast = p;
          episode = e;
        }
      }
    }
    final title = episode?.title;
    return _Scroll(
      children: [
        Text(
          title == null
              ? l10n.transcribeBusyGeneric
              : l10n.transcribeBusy(title),
          style: Theme.of(context).textTheme.bodyLarge,
        ),
        if (podcast != null && episode != null) ...[
          const SizedBox(height: BhcSpacing.lg),
          OutlinedButton(
            key: const ValueKey('transcribe-busy-open'),
            onPressed: () {
              final navigator = Navigator.of(context);
              final target = (podcast!, episode!);
              onClose();
              unawaited(
                navigator.push<void>(
                  MaterialPageRoute(
                    builder: (_) => EpisodeDetailScreen(
                      podcast: target.$1,
                      episode: target.$2,
                    ),
                  ),
                ),
              );
            },
            child: Text(l10n.transcribeBusyOpen),
          ),
        ],
      ],
    );
  }
}
