import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/transcripts/transcript_export.dart';
import '../../domain/episode_player.dart';
import '../../domain/opml_files.dart' show ShareOrigin;
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/transcript.dart';
import '../../domain/transcription_jobs.dart' show TranscriptionJobPhase;
import '../../l10n/generated/app_localizations.dart';
import '../../state/auto_transcription.dart'
    show DesktopKind, TranscriptOrigin, generatedTranscriptEntryProvider;
import '../../state/providers.dart';
import '../theme/bhc_colors.dart' show BhcMotion;
import '../widgets/format_duration.dart';
import '../episode/transcribe_episode.dart'
    show episodeHasGeneratedTranscriptProvider;
import 'transcript_entry.dart' show playingGeneratedTranscriptProvider;
import 'transcript_generate_panel.dart';

/// Whether the player has anything to show for [episode]: it lists at least
/// one transcript in a format the app reads.
bool hasReadableTranscript(Episode episode) =>
    episode.transcripts.any((ref) => transcriptFormatOf(ref) != null);

/// Opens the transcript of the episode that is playing (S14), or, with
/// [podcast] and [episode], of that episode even when it is not playing
/// (transcripts more S3).
Future<void> showTranscriptSheet(
  BuildContext context, {
  Podcast? podcast,
  Episode? episode,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => TranscriptSheet(podcast: podcast, episode: episode),
);

/// The transcript of the loaded episode. Among the files the feed lists the
/// best one for the device language is shown first (see [rankTranscripts]) and
/// the user can switch to another. A timed transcript (WebVTT, SubRip, JSON)
/// is synced: the current segment is highlighted, the list follows the
/// playback until the user scrolls (a "Follow" button resumes it) and tapping
/// a segment seeks to it. HTML and plain text are shown as static text.
class TranscriptSheet extends ConsumerStatefulWidget {
  const TranscriptSheet({super.key, this.podcast, this.episode});

  /// The episode to show; null for the one that is playing.
  final Podcast? podcast;
  final Episode? episode;

  @override
  ConsumerState<TranscriptSheet> createState() => _TranscriptSheetState();
}

enum _Phase { loading, error, ready, generate }

class _TranscriptSheetState extends ConsumerState<TranscriptSheet> {
  late final Podcast? _podcast;
  late final Episode? _episode;

  /// Which episode this is: the normalized feed URL and the GUID (a GUID is
  /// only unique within its feed).
  late final String? _episodeKey;

  /// The sheet was opened for a given episode, not the one that is playing.
  late final bool _fixed;

  /// The route this sheet is shown in, to dismiss it itself.
  ModalRoute<void>? _route;
  var _dismissed = false;
  var _refs = const <TranscriptRef>[];
  TranscriptRef? _selected;
  var _phase = _Phase.loading;
  Transcript? _transcript;

  /// The transcript shown was generated on this device (D34).
  var _generated = false;

  /// Tells a load that was overtaken by another (a switch, a retry).
  var _token = 0;

  @override
  void initState() {
    super.initState();
    final state = ref.read(playbackStateProvider).value ?? PlaybackState.idle;
    _fixed = widget.podcast != null && widget.episode != null;
    _podcast = _fixed ? widget.podcast : state.podcast;
    _episode = _fixed ? widget.episode : state.episode;
    _episodeKey = _keyOf(_podcast, _episode);
    unawaited(_start());
  }

  /// Ranks the files (the language remembered for the podcast first, then the
  /// device's) and opens the first. The view shows loading meanwhile.
  Future<void> _start() async {
    final podcast = _podcast;
    final episode = _episode;
    if (podcast == null || episode == null) return;
    if (!hasReadableTranscript(episode)) {
      // Nothing from the feed: the transcript made on this device, or the
      // way to make one (D34).
      await _openGenerated();
      return;
    }
    String? remembered;
    try {
      remembered = await ref
          .read(transcriptPreferencesProvider)
          .language(podcast.feedUrl);
    } catch (_) {
      remembered = null;
    }
    if (!mounted) return;
    final refs = rankTranscripts(
      episode.transcripts,
      deviceLanguage: ref.read(deviceLanguageProvider),
      preferredLanguage: remembered,
    );
    if (refs.isEmpty) return;
    setState(() => _refs = refs);
    unawaited(_load(refs.first, fallbackToSaved: true));
  }

  /// The episode has no feed transcript: shows a running, failed or finished
  /// job or the transcript saved by an earlier one, else the way to start.
  Future<void> _openGenerated() async {
    final podcast = _podcast;
    final episode = _episode;
    if (podcast == null || episode == null) return;
    final jobs = ref.read(transcriptionJobsProvider);
    final phase = jobs.stateOf(podcast.feedUrl, episode.guid).phase;
    if (phase == TranscriptionJobPhase.done) {
      await _showGenerated();
      return;
    }
    if (phase == TranscriptionJobPhase.idle) {
      Transcript? saved;
      try {
        saved = await ref
            .read(episodeTranscriptsProvider)
            .generatedTranscript(podcast.feedUrl, episode);
      } catch (_) {
        saved = null;
      }
      if (!mounted) return;
      if (saved != null && saved.segments.isNotEmpty) {
        setState(() {
          _generated = true;
          _transcript = saved;
          _phase = _Phase.ready;
        });
        return;
      }
    }
    if (!mounted) return;
    if (!ref.read(platformServicesProvider).onDeviceTranscription) {
      // Nothing to read and no way to make one here.
      _dismiss();
      return;
    }
    setState(() => _phase = _Phase.generate);
  }

  /// The job finished: shows what it saved, then lets the job go idle.
  Future<void> _showGenerated() async {
    final podcast = _podcast;
    final episode = _episode;
    if (podcast == null || episode == null) return;
    final token = ++_token;
    setState(() {
      _generated = true;
      _phase = _Phase.loading;
      _transcript = null;
    });
    Transcript? result;
    try {
      result = await ref
          .read(episodeTranscriptsProvider)
          .generatedTranscript(podcast.feedUrl, episode);
    } catch (_) {
      result = null;
    }
    if (!mounted || token != _token) return;
    ref.read(transcriptionJobsProvider).dismiss(podcast.feedUrl, episode.guid);
    setState(() {
      _transcript = result;
      _phase = result == null ? _Phase.error : _Phase.ready;
    });
  }

  /// Asks, then deletes the generated transcript of this episode (file and
  /// search rows) and closes the sheet (transcripts more S4).
  Future<void> _confirmDelete() async {
    final podcast = _podcast;
    final episode = _episode;
    if (podcast == null || episode == null) return;
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.transcriptDeleteTitle),
        content: Text(l10n.transcriptDeleteBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.dialogCancel),
          ),
          TextButton(
            key: const ValueKey('transcript-delete-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.generatedDeleteConfirm),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final container = ProviderScope.containerOf(context);
    final messenger = ScaffoldMessenger.of(context);
    var failed = false;
    try {
      await container
          .read(episodeTranscriptsProvider)
          .deleteGenerated(podcast.feedUrl, episode);
    } catch (_) {
      // Gone here, but the sync tombstone failed.
      failed = true;
    }
    if (failed) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.transcriptsDeleteFailed)),
      );
    }
    container
      ..invalidate(playingGeneratedTranscriptProvider)
      ..invalidate(episodeHasGeneratedTranscriptProvider)
      ..invalidate(generatedTranscriptsUsageProvider);
    if (mounted) _dismiss();
  }

  /// Asks which way to share the transcript shown (transcripts more S5), then
  /// does it: a file in the system share sheet (`.txt`, and `.srt` / `.vtt`
  /// when the transcript is timed) or the text on the clipboard.
  Future<void> _share() async {
    final transcript = _transcript;
    final podcast = _podcast;
    final episode = _episode;
    if (transcript == null || podcast == null || episode == null) return;
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final box = context.findRenderObject();
    final origin = box is RenderBox && box.hasSize
        ? () {
            final topLeft = box.localToGlobal(Offset.zero);
            return ShareOrigin(
              topLeft.dx,
              topLeft.dy,
              box.size.width,
              box.size.height,
            );
          }()
        : null;
    final sharer = ref.read(fileSharerProvider);
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(l10n.transcriptShareAction),
        children: [
          for (final (id, label) in [
            ('txt', l10n.transcriptShareText),
            if (transcript.synced) ('srt', l10n.transcriptShareSrt),
            if (transcript.synced) ('vtt', l10n.transcriptShareVtt),
            ('copy', l10n.transcriptCopyText),
          ])
            SimpleDialogOption(
              key: ValueKey('transcript-share-$id'),
              onPressed: () => Navigator.of(context).pop(id),
              child: Text(label),
            ),
        ],
      ),
    );
    if (choice == null) return;
    final segments = transcript.segments;
    final text = toPlainText(
      segments,
      episodeTitle: episode.title,
      podcastTitle: podcast.title,
    );
    if (choice == 'copy') {
      // Only the text: a header on a pasted text is noise.
      await Clipboard.setData(ClipboardData(text: toPlainText(segments)));
      messenger.showSnackBar(SnackBar(content: Text(l10n.transcriptCopied)));
      return;
    }
    final (extension, mimeType, content) = switch (choice) {
      'srt' => ('srt', 'application/x-subrip', toSrt(segments)),
      'vtt' => ('vtt', 'text/vtt', toVtt(segments)),
      _ => ('txt', 'text/plain', text),
    };
    try {
      await sharer.shareFile(
        fileName: exportFileName(episode.title, extension),
        bytes: utf8.encode(content),
        mimeType: mimeType,
        origin: origin,
      );
    } catch (_) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.transcriptShareFailed)),
      );
    }
  }

  /// Remembers the language of a file the user picked for this podcast (none
  /// declared: forgets, so the default rule applies again).
  void _remember(TranscriptRef picked) {
    final podcast = _podcast;
    if (podcast == null) return;
    try {
      unawaited(
        ref
            .read(transcriptPreferencesProvider)
            .setLanguage(podcast.feedUrl, picked.language)
            .catchError((Object _) {}),
      );
    } catch (_) {
      // Optional: the choice then lasts while the view is open.
    }
  }

  static String? _keyOf(Podcast? podcast, Episode? episode) =>
      podcast == null || episode == null
      ? null
      : '${normalizeFeedUrl(podcast.feedUrl)}\u0000${episode.guid}';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route ??= ModalRoute.of(context);
  }

  /// Closes this sheet, and anything shown above it (the switch menu).
  void _dismiss() {
    final route = _route;
    final navigator = route?.navigator;
    if (_dismissed || route == null || navigator == null || !route.isActive) {
      return;
    }
    _dismissed = true;
    navigator.popUntil((r) => identical(r, route));
    if (route.isCurrent) navigator.pop();
  }

  /// Loads [selected]. With [fallbackToSaved] (the file the view opened with,
  /// not one the user picked), a failure opens the transcript saved with the
  /// download instead, when that is another file.
  Future<void> _load(
    TranscriptRef selected, {
    bool fallbackToSaved = false,
  }) async {
    final podcast = _podcast;
    final episode = _episode;
    if (podcast == null || episode == null) return;
    final token = ++_token;
    setState(() {
      _selected = selected;
      _phase = _Phase.loading;
      _transcript = null;
    });
    Transcript? result;
    try {
      result = await ref
          .read(episodeTranscriptsProvider)
          .load(podcast.feedUrl, episode, selected);
    } catch (_) {
      result = null;
    }
    if (!mounted || token != _token) return;
    if (result == null && fallbackToSaved) {
      TranscriptRef? saved;
      try {
        saved = await ref
            .read(episodeTranscriptsProvider)
            .savedTranscript(podcast.feedUrl, episode);
      } catch (_) {
        saved = null;
      }
      if (!mounted || token != _token) return;
      if (saved != null && saved != selected) {
        unawaited(_load(saved));
        return;
      }
    }
    setState(() {
      _transcript = result;
      _phase = result == null ? _Phase.error : _Phase.ready;
    });
  }

  String _label(AppLocalizations l10n, TranscriptRef ref) {
    final name = switch (transcriptFormatOf(ref)) {
      TranscriptFormat.vtt => 'WebVTT',
      TranscriptFormat.json => 'JSON',
      TranscriptFormat.srt => 'SubRip',
      TranscriptFormat.html => 'HTML',
      TranscriptFormat.text => l10n.transcriptFormatText,
      null => ref.mimeType,
    };
    final language = ref.language?.trim() ?? '';
    return language.isEmpty ? name : '$name · $language';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    // The episode changed (queue): this transcript is no longer the one playing.
    ref.listen(playbackStateProvider, (_, next) {
      if (_fixed) return;
      final value = next.value;
      if (_keyOf(value?.podcast, value?.episode) != _episodeKey) _dismiss();
    });
    // Playback follows and seeks the episode that plays: another episode's
    // transcript is plain text.
    final playingNow = _keyOf(
      ref.watch(playbackStateProvider.select((v) => v.value?.podcast)),
      ref.watch(playbackStateProvider.select((v) => v.value?.episode)),
    );
    final selected = _selected;
    // While a job runs the panel has its own heading ("Transcribing this
    // episode"): the sheet title is the plain "Transcript" then.
    final podcast = _podcast;
    final episode = _episode;
    final jobActive =
        podcast != null &&
        episode != null &&
        (ref
                .watch(
                  transcriptionJobStateProvider((
                    feedUrl: podcast.feedUrl,
                    guid: episode.guid,
                  )),
                )
                .value
                ?.isActive ??
            false);
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.85,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 16, right: 4),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _phase == _Phase.generate && !jobActive
                            ? l10n.transcribeAction
                            : l10n.playerTranscript,
                        style: theme.textTheme.titleMedium,
                      ),
                      if (selected != null && _refs.length > 1)
                        Text(
                          _label(l10n, selected),
                          style: theme.textTheme.bodySmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                if (_phase == _Phase.ready &&
                    (_transcript?.segments.isNotEmpty ?? false))
                  PopupMenuButton<String>(
                    key: const ValueKey('transcript-menu'),
                    icon: const Icon(Icons.more_vert),
                    onSelected: (value) => unawaited(
                      value == 'share' ? _share() : _confirmDelete(),
                    ),
                    itemBuilder: (_) => [
                      PopupMenuItem<String>(
                        key: const ValueKey('transcript-menu-share'),
                        value: 'share',
                        child: Text(l10n.transcriptShareAction),
                      ),
                      if (_generated)
                        PopupMenuItem<String>(
                          value: 'delete',
                          child: Text(l10n.transcriptDeleteAction),
                        ),
                    ],
                  ),
                if (_refs.length > 1)
                  PopupMenuButton<TranscriptRef>(
                    tooltip: l10n.transcriptSwitch,
                    icon: const Icon(Icons.swap_horiz),
                    onSelected: (ref) {
                      if (ref == _selected) return;
                      _remember(ref);
                      unawaited(_load(ref));
                    },
                    itemBuilder: (_) => [
                      for (final ref in _refs)
                        CheckedPopupMenuItem<TranscriptRef>(
                          value: ref,
                          checked: ref == selected,
                          child: Text(
                            _label(l10n, ref),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          if (_generated && _phase == _Phase.ready) _generatedNote(l10n, theme),
          Expanded(
            child: _body(l10n, theme, isPlaying: playingNow == _episodeKey),
          ),
        ],
      ),
    );
  }

  /// The desktop device (a Mac, or a Windows or Linux computer that is not
  /// this device) that made the transcript shown (S12); null when this device
  /// or a phone did.
  DesktopKind? _madeOnOtherDesktop() {
    final podcast = _podcast;
    final episode = _episode;
    if (podcast == null || episode == null) return null;
    final entry = ref.watch(
      generatedTranscriptEntryProvider((podcast.feedUrl, episode.guid)),
    );
    return switch (entry?.origin) {
      TranscriptOrigin.yourMac => DesktopKind.mac,
      TranscriptOrigin.yourComputer => DesktopKind.computer,
      _ => null,
    };
  }

  /// What a transcript made on this device says about itself (design 01
  /// frame d): where it comes from, that it can be wrong, and that it is in
  /// the transcript search.
  Widget _generatedNote(AppLocalizations l10n, ThemeData theme) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
    child: Column(
      key: const ValueKey('transcript-generated-note'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          switch (_madeOnOtherDesktop()) {
            DesktopKind.mac => l10n.transcriptGeneratedOnMac,
            DesktopKind.computer => l10n.transcriptGeneratedOnComputer,
            null => l10n.transcribeGeneratedLabel,
          },
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        Text(l10n.transcribeGeneratedNote, style: theme.textTheme.bodySmall),
        Text(
          l10n.transcribeSearchable,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ),
  );

  Widget _body(
    AppLocalizations l10n,
    ThemeData theme, {
    required bool isPlaying,
  }) {
    switch (_phase) {
      case _Phase.generate:
        return GenerateTranscriptPanel(
          podcast: _podcast!,
          episode: _episode!,
          appLocale: Localizations.localeOf(context).toLanguageTag(),
          onGenerated: () => unawaited(_showGenerated()),
          onClose: _dismiss,
        );
      case _Phase.loading:
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 12),
              Text(l10n.transcriptLoading),
            ],
          ),
        );
      case _Phase.error:
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  l10n.transcriptError,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () {
                    final selected = _selected;
                    if (_generated) {
                      unawaited(_showGenerated());
                    } else if (selected != null) {
                      unawaited(_load(selected));
                    }
                  },
                  child: Text(l10n.transcriptRetry),
                ),
              ],
            ),
          ),
        );
      case _Phase.ready:
        final transcript = _transcript!;
        if (transcript.segments.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(l10n.transcriptEmpty, textAlign: TextAlign.center),
            ),
          );
        }
        return transcript.synced && isPlaying
            ? _SyncedTranscript(
                key: ObjectKey(transcript),
                segments: transcript.segments,
                onSeek: (position) =>
                    ref.read(episodePlayerProvider).seek(position),
              )
            : _StaticTranscript(
                key: ObjectKey(transcript),
                segments: transcript.segments,
              );
    }
  }
}

/// HTML and plain text: paragraphs, selectable, nothing to follow.
class _StaticTranscript extends StatelessWidget {
  const _StaticTranscript({super.key, required this.segments});

  final List<TranscriptSegment> segments;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        itemCount: segments.length,
        itemBuilder: (context, index) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: SelectableText(segments[index].text),
        ),
      ),
    );
  }
}

/// Timed segments: the current one highlighted, following the playback.
class _SyncedTranscript extends ConsumerStatefulWidget {
  const _SyncedTranscript({
    super.key,
    required this.segments,
    required this.onSeek,
  });

  final List<TranscriptSegment> segments;
  final void Function(Duration position) onSeek;

  @override
  ConsumerState<_SyncedTranscript> createState() => _SyncedTranscriptState();
}

/// Most frames spent looking for a row that is not built yet.
const _maxScrollAttempts = 40;

class _SyncedTranscriptState extends ConsumerState<_SyncedTranscript> {
  final _controller = ScrollController();

  /// Keys of the segments that were built, to scroll to one that is.
  final _keys = <int, GlobalKey>{};
  var _following = true;
  var _shownIndex = -2;

  /// Identifies the latest scroll request: a chain started for an older target
  /// stops at its next step.
  var _scrollGeneration = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _pause() {
    _scrollGeneration++;
    if (_following) setState(() => _following = false);
  }

  void _resume(int index) {
    setState(() => _following = true);
    _scheduleScroll(index, animate: true);
  }

  /// Brings segment [index] into view. Rows have different heights, so the
  /// position of a row that is not built yet is not known: jump to where it
  /// should be (from the average height of the rows that are built), look
  /// again after the frame, and repeat until the row is built; then scroll
  /// exactly to it. Gives up after [_maxScrollAttempts] frames.
  void _scheduleScroll(
    int index, {
    required bool animate,
    int attempt = 0,
    int? generation,
  }) {
    // A new request (no generation yet) replaces any chain still looking.
    final mine = generation ?? ++_scrollGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mine != _scrollGeneration) return;
      if (!mounted || !_following || !_controller.hasClients) return;
      final context = _keys[index]?.currentContext;
      if (context != null && context.mounted) {
        unawaited(
          Scrollable.ensureVisible(
            context,
            alignment: 0.35,
            duration: animate && attempt == 0
                ? BhcMotion.of(this.context).scroll
                : Duration.zero,
            curve: Curves.easeInOut,
          ),
        );
        return;
      }
      if (attempt >= _maxScrollAttempts) return;
      final position = _controller.position;
      var built = 0;
      var indexSum = 0;
      var heightSum = 0.0;
      for (final entry in _keys.entries) {
        final box = entry.value.currentContext?.findRenderObject();
        if (box is RenderBox && box.attached && box.hasSize) {
          built++;
          indexSum += entry.key;
          heightSum += box.size.height;
        }
      }
      final double target;
      if (built == 0) {
        final count = math.max(1, widget.segments.length - 1);
        target = position.maxScrollExtent * index / count;
      } else {
        target =
            position.pixels + (index - indexSum / built) * heightSum / built;
      }
      _controller.jumpTo(
        target.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
      WidgetsBinding.instance.ensureVisualUpdate();
      _scheduleScroll(
        index,
        animate: false,
        attempt: attempt + 1,
        generation: mine,
      );
    });
  }

  GlobalKey _keyOf(int index) => _keys.putIfAbsent(index, GlobalKey.new);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final segments = widget.segments;
    final current = ref.watch(
      playbackStateProvider.select(
        (s) => transcriptSegmentIndexAt(
          segments,
          s.value?.position ?? Duration.zero,
        ),
      ),
    );
    if (current != _shownIndex) {
      _shownIndex = current;
      if (_following && current >= 0) {
        _scheduleScroll(current, animate: true);
      }
    }
    return Stack(
      children: [
        Listener(
          // Mouse wheel and trackpad scrolling count as scrolling by hand.
          onPointerSignal: (event) {
            if (event is PointerScrollEvent) _pause();
          },
          child: NotificationListener<ScrollStartNotification>(
            onNotification: (notification) {
              if (notification.dragDetails != null) _pause();
              return false;
            },
            child: ListView.builder(
              controller: _controller,
              padding: const EdgeInsets.only(bottom: 72),
              itemCount: segments.length,
              itemBuilder: (context, index) {
                final segment = segments[index];
                final speaker = segment.speaker;
                return KeyedSubtree(
                  key: _keyOf(index),
                  child: ListTile(
                    selected: index == current,
                    selectedTileColor: theme.colorScheme.primaryContainer
                        .withValues(alpha: 0.5),
                    onTap: () => widget.onSeek(segment.start),
                    titleAlignment: ListTileTitleAlignment.top,
                    leading: Text(
                      formatDuration(segment.start),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    title: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (speaker != null)
                          Text(
                            speaker,
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        Text(segment.text),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        if (!_following)
          Positioned(
            left: 0,
            right: 0,
            bottom: 16,
            child: Center(
              child: FilledButton.tonalIcon(
                onPressed: () => _resume(math.max(current, 0)),
                icon: const Icon(Icons.vertical_align_center),
                label: Text(l10n.transcriptFollow),
              ),
            ),
          ),
      ],
    );
  }
}
