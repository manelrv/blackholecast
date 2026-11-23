import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/episode_player.dart';
import '../../domain/podcast.dart';
import '../../domain/transcript.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';

/// Whether the player has anything to show for [episode]: it lists at least
/// one transcript in a format the app reads.
bool hasReadableTranscript(Episode episode) =>
    episode.transcripts.any((ref) => transcriptFormatOf(ref) != null);

/// Opens the transcript of the episode that is playing (S14).
Future<void> showTranscriptSheet(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const TranscriptSheet(),
    );

/// The transcript of the loaded episode. Among the files the feed lists the
/// best one for the device language is shown first (see [rankTranscripts]) and
/// the user can switch to another. A timed transcript (WebVTT, SubRip, JSON)
/// is synced: the current segment is highlighted, the list follows the
/// playback until the user scrolls (a "Follow" button resumes it) and tapping
/// a segment seeks to it. HTML and plain text are shown as static text.
class TranscriptSheet extends ConsumerStatefulWidget {
  const TranscriptSheet({super.key});

  @override
  ConsumerState<TranscriptSheet> createState() => _TranscriptSheetState();
}

enum _Phase { loading, error, ready }

class _TranscriptSheetState extends ConsumerState<TranscriptSheet> {
  late final Podcast? _podcast;
  late final Episode? _episode;
  late final List<TranscriptRef> _refs;
  TranscriptRef? _selected;
  var _phase = _Phase.loading;
  Transcript? _transcript;

  /// Tells a load that was overtaken by another (a switch, a retry).
  var _token = 0;

  @override
  void initState() {
    super.initState();
    final state = ref.read(playbackStateProvider).value ?? PlaybackState.idle;
    _podcast = state.podcast;
    _episode = state.episode;
    _refs = _episode == null
        ? const []
        : rankTranscripts(
            _episode.transcripts,
            deviceLanguage: ref.read(deviceLanguageProvider),
          );
    if (_refs.isNotEmpty) {
      _selected = _refs.first;
      unawaited(_load(_refs.first));
    }
  }

  Future<void> _load(TranscriptRef selected) async {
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
      final guid = next.value?.episode?.guid;
      if (guid != _episode?.guid && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    });
    final selected = _selected;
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
                        l10n.playerTranscript,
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
                if (_refs.length > 1)
                  PopupMenuButton<TranscriptRef>(
                    tooltip: l10n.transcriptSwitch,
                    icon: const Icon(Icons.swap_horiz),
                    onSelected: (ref) {
                      if (ref != _selected) unawaited(_load(ref));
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
          Expanded(child: _body(l10n, theme)),
        ],
      ),
    );
  }

  Widget _body(AppLocalizations l10n, ThemeData theme) {
    switch (_phase) {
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
                    if (selected != null) unawaited(_load(selected));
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
        return transcript.synced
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

class _SyncedTranscriptState extends ConsumerState<_SyncedTranscript> {
  final _controller = ScrollController();

  /// Keys of the segments that were built, to scroll to one that is.
  final _keys = <int, GlobalKey>{};
  var _following = true;
  var _shownIndex = -2;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _pause() {
    if (_following) setState(() => _following = false);
  }

  void _resume(int index) {
    setState(() => _following = true);
    _scheduleScroll(index, animate: true);
  }

  void _scheduleScroll(int index, {required bool animate, int attempt = 0}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_following || !_controller.hasClients) return;
      final context = _keys[index]?.currentContext;
      if (context != null && context.mounted) {
        unawaited(
          Scrollable.ensureVisible(
            context,
            alignment: 0.35,
            duration: animate
                ? const Duration(milliseconds: 250)
                : Duration.zero,
            curve: Curves.easeInOut,
          ),
        );
        return;
      }
      // Not built yet (far away in a long list): jump near it, then refine.
      if (attempt >= 6) return;
      final position = _controller.position;
      final count = math.max(1, widget.segments.length - 1);
      final estimate = position.maxScrollExtent * index / count;
      _controller.jumpTo(
        estimate.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
      _scheduleScroll(index, animate: false, attempt: attempt + 1);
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
