import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../episode/episode_actions_menu.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/auto_transcription.dart';
import '../../state/providers.dart';
import '../player/transcript_entry.dart'
    show playingGeneratedTranscriptProvider;
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';
import '../widgets/empty_state.dart';
import '../widgets/format_bytes.dart';
import '../widgets/readable_width.dart';
import '../widgets/relative_date.dart';
import '../widgets/screen_header.dart';
import '../episode/transcribe_episode.dart'
    show episodeHasGeneratedTranscriptProvider;
import '../widgets/sort_menu_button.dart';
import 'auto_transcription_status.dart';
import 'mac_queue_list.dart';

/// "12 transcripts · 12.0 MB of 100.0 MB on the server". The used size is the
/// sum of the text sizes of the live synced transcripts (an estimate: the
/// server keeps them compressed).
String transcriptsSummaryText(
  AppLocalizations l10n,
  String locale,
  List<GeneratedTranscriptEntry> entries,
) => l10n.transcriptsSummary(
  entries.length,
  formatBytes(entries.fold<int>(0, (sum, e) => sum + e.size), locale),
  formatBytes(transcriptQuotaDisplayBytes, locale),
);

/// The origin of a transcript, in words.
String transcriptOriginText(AppLocalizations l10n, TranscriptOrigin origin) =>
    switch (origin) {
      TranscriptOrigin.thisDevice => l10n.transcriptsOriginThisDevice,
      TranscriptOrigin.yourMac => l10n.transcriptsOriginYourMac,
      TranscriptOrigin.yourComputer => l10n.transcriptsOriginYourComputer,
      TranscriptOrigin.otherDevice => l10n.transcriptsOriginOtherDevice,
    };

/// How the list is ordered (design 02 frame e): newest first, grouped by
/// podcast (name, then newest first) or largest first.
enum TranscriptSort { newest, podcast, size }

String transcriptSortName(AppLocalizations l10n, TranscriptSort sort) =>
    switch (sort) {
      TranscriptSort.newest => l10n.transcriptsSortNewest,
      TranscriptSort.podcast => l10n.transcriptsSortPodcast,
      TranscriptSort.size => l10n.transcriptsSortSize,
    };

/// Which transcripts the list shows (design 02): all, those made by another
/// desktop device of the account (your Mac or computer), or those made here.
enum TranscriptFilter { all, desktop, thisDevice }

/// Opens the Transcripts section.
Future<void> openGeneratedTranscripts(BuildContext context) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const GeneratedTranscriptsScreen()),
    );

/// The Transcripts section (design 02): every generated transcript of the
/// account that this device knows (the synced ledger), newest first, with its
/// episode, podcast, origin (this device, your Mac or another device), size
/// and date, and a delete button that asks first and says it deletes
/// everywhere. Above the list: how many and how much space, the "server full"
/// banner and, on the Mac, the queue status (with why it is paused).
class GeneratedTranscriptsScreen extends ConsumerStatefulWidget {
  const GeneratedTranscriptsScreen({super.key});

  @override
  ConsumerState<GeneratedTranscriptsScreen> createState() =>
      _GeneratedTranscriptsScreenState();
}

class _GeneratedTranscriptsScreenState
    extends ConsumerState<GeneratedTranscriptsScreen> {
  var _sort = TranscriptSort.newest;
  var _filter = TranscriptFilter.all;

  Future<void> _confirmDelete(
    BuildContext context,
    GeneratedTranscriptEntry entry,
    String title,
  ) async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.transcriptsDeleteTitle(title)),
        content: Text(l10n.transcriptsDeleteBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.dialogCancel),
          ),
          TextButton(
            key: const ValueKey('transcripts-delete-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.generatedDeleteConfirm),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    var failed = false;
    try {
      // Deleting needs only the episode's GUID; the ledger's tombstone syncs.
      await ref
          .read(episodeTranscriptsProvider)
          .deleteGenerated(
            entry.feedUrl,
            Episode(
              guid: entry.guid,
              title: title,
              enclosure: Enclosure(url: entry.feedUrl),
            ),
          );
    } catch (_) {
      // Gone here, but the sync tombstone failed.
      failed = true;
    }
    ref
      ..invalidate(playingGeneratedTranscriptProvider)
      ..invalidate(episodeHasGeneratedTranscriptProvider)
      ..invalidate(generatedTranscriptsUsageProvider);
    if (failed) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.transcriptsDeleteFailed)),
      );
    }
  }

  /// The entries in the chosen order; ties keep the newest first.
  List<GeneratedTranscriptEntry> _sorted(
    List<GeneratedTranscriptEntry> entries,
    List<Podcast> podcasts,
  ) {
    String podcastOf(GeneratedTranscriptEntry e) {
      final feed = normalizeFeedUrl(e.feedUrl);
      for (final p in podcasts) {
        if (normalizeFeedUrl(p.feedUrl) == feed) return p.title.toLowerCase();
      }
      return '';
    }

    int newest(GeneratedTranscriptEntry a, GeneratedTranscriptEntry b) =>
        b.createdAt.compareTo(a.createdAt);
    final sorted = [...entries]
      ..sort(
        (a, b) => switch (_sort) {
          TranscriptSort.newest => newest(a, b),
          TranscriptSort.size =>
            b.size != a.size ? b.size.compareTo(a.size) : newest(a, b),
          TranscriptSort.podcast =>
            podcastOf(a) != podcastOf(b)
                ? podcastOf(a).compareTo(podcastOf(b))
                : newest(a, b),
        },
      );
    return sorted;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final entries =
        ref.watch(generatedTranscriptEntriesProvider).value ??
        const <GeneratedTranscriptEntry>[];
    final podcasts = ref.watch(subscriptionsProvider).value ?? const [];
    final quotaFull = ref.watch(transcriptQuotaFullProvider).value ?? false;
    final mac = ref.watch(platformServicesProvider).autoTranscription;
    final now = ref.read(homeClockProvider)();
    // The desktop chip exists only while another desktop made a transcript.
    final desktops = {
      for (final e in entries)
        if (e.fromOtherDevice && e.desktop != null) e.desktop!,
    };
    final filter = _filter == TranscriptFilter.desktop && desktops.isEmpty
        ? TranscriptFilter.all
        : _filter;
    final shown = _sorted(
      entries
          .where(
            (e) => switch (filter) {
              TranscriptFilter.all => true,
              TranscriptFilter.desktop =>
                e.fromOtherDevice && e.desktop != null,
              TranscriptFilter.thisDevice => !e.fromOtherDevice,
            },
          )
          .toList(),
      podcasts,
    );
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            ReadableWidth(
              child: ScreenHeader(
                title: l10n.transcriptsTitle,
                titleKey: const ValueKey('transcripts-title'),
              ),
            ),
            Expanded(
              child: ReadableInset(
                builder: (context, inset) => ListView(
                  padding: inset,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: BhcSpacing.edge,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            transcriptsSummaryText(l10n, locale, entries),
                            key: const ValueKey('transcripts-summary'),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.muted,
                            ),
                          ),
                          Text(
                            l10n.transcriptsQuotaNote,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (entries.isNotEmpty)
                      _FilterChips(
                        selected: filter,
                        desktop: desktops.isEmpty
                            ? null
                            : desktops.length == 1 &&
                                  desktops.first == DesktopKind.mac
                            ? l10n.transcriptsOriginYourMac
                            : l10n.transcriptsOriginYourComputer,
                        onSelected: (f) => setState(() => _filter = f),
                      ),
                    if (mac)
                      const AutoTranscriptionStatusLine(
                        key: ValueKey('transcripts-queue-status'),
                      ),
                    if (!mac) const MacQueueList(),
                    if (quotaFull) const _QuotaBanner(),
                    if (entries.length > 1)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: BhcSpacing.edge,
                        ),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: SortMenuButton<TranscriptSort>(
                            key: const ValueKey('transcripts-sort'),
                            options: TranscriptSort.values,
                            selected: _sort,
                            label: (sort) => transcriptSortName(l10n, sort),
                            onSelected: (sort) => setState(() => _sort = sort),
                          ),
                        ),
                      ),
                    if (entries.isNotEmpty)
                      Padding(
                        key: const ValueKey('transcripts-done-heading'),
                        padding: const EdgeInsets.fromLTRB(
                          BhcSpacing.edge,
                          BhcSpacing.sm,
                          BhcSpacing.edge,
                          BhcSpacing.xs,
                        ),
                        child: Text(
                          l10n.transcriptsDoneHeading(shown.length),
                          style: theme.textTheme.titleSmall,
                        ),
                      ),
                    if (entries.isEmpty)
                      const Padding(
                        padding: EdgeInsets.only(top: BhcSpacing.xl),
                        child: _Empty(),
                      )
                    else
                      for (final entry in shown)
                        _row(context, entry, podcasts, locale, now),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(
    BuildContext context,
    GeneratedTranscriptEntry entry,
    List<Podcast> podcasts,
    String locale,
    DateTime now,
  ) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: BhcColors.of(context).muted,
    );
    final feed = normalizeFeedUrl(entry.feedUrl);
    Podcast? podcast;
    for (final p in podcasts) {
      if (normalizeFeedUrl(p.feedUrl) == feed) podcast = p;
    }
    Episode? episode;
    for (final e in podcast?.episodes ?? const <Episode>[]) {
      if (e.guid == entry.guid) episode = e;
    }
    final title = episode?.title ?? entry.guid;
    final detail = l10n.transcriptsRowDetail(
      transcriptOriginText(l10n, entry.origin),
      relativeDate(l10n, locale, entry.createdAt, now),
    );
    final tile = ListTile(
      key: ValueKey('transcript-row-${entry.guid}'),
      contentPadding: const EdgeInsetsDirectional.only(
        start: BhcSpacing.edge,
        end: BhcSpacing.sm,
        top: BhcSpacing.xs,
        bottom: BhcSpacing.xs,
      ),
      leading: CoverImage(
        url: episode?.imageUrl ?? podcast?.imageUrl,
        size: 48,
        radius: BhcShapes.of(context).row,
      ),
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            [?podcast?.title, formatBytes(entry.size, locale)].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: muted,
          ),
          Text(
            detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: muted,
          ),
        ],
      ),
      trailing: IconButton(
        key: ValueKey('transcript-delete-${entry.guid}'),
        tooltip: l10n.transcriptsDeleteAction,
        icon: const Icon(Icons.delete_outline),
        onPressed: () => unawaited(_confirmDelete(context, entry, title)),
      ),
    );
    return podcast == null || episode == null
        ? tile
        : EpisodeMenuRegion(podcast: podcast, episode: episode, child: tile);
  }
}

/// The filter row (design 02): All, the desktop ([desktop] is its label, null
/// when no other desktop made a transcript) and This device.
class _FilterChips extends StatelessWidget {
  const _FilterChips({
    required this.selected,
    required this.desktop,
    required this.onSelected,
  });

  final TranscriptFilter selected;
  final String? desktop;
  final ValueChanged<TranscriptFilter> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final labels = {
      TranscriptFilter.all: l10n.transcriptsFilterAll,
      TranscriptFilter.desktop: ?desktop,
      TranscriptFilter.thisDevice: l10n.transcriptsOriginThisDevice,
    };
    return SingleChildScrollView(
      key: const ValueKey('transcripts-filters'),
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(
        horizontal: BhcSpacing.edge,
        vertical: BhcSpacing.sm,
      ),
      child: Row(
        children: [
          for (final (filter, label) in labels.entries.map(
            (e) => (e.key, e.value),
          ))
            Padding(
              padding: const EdgeInsetsDirectional.only(end: BhcSpacing.sm),
              child: ChoiceChip(
                label: Text(label),
                selected: selected == filter,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => onSelected(filter),
              ),
            ),
        ],
      ),
    );
  }
}

class _Empty extends ConsumerWidget {
  const _Empty();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return KeyedSubtree(
      key: const ValueKey('transcripts-empty'),
      child: EmptyState(
        icon: Icons.subtitles_outlined,
        title: l10n.transcriptsEmptyTitle,
        hint: ref.watch(desktopKindProvider) == DesktopKind.computer
            ? l10n.transcriptsEmptyHintComputer
            : l10n.transcriptsEmptyHint,
      ),
    );
  }
}

/// The server's transcript space is full (the server said so): a bordered
/// `raised` card with the way out.
class _QuotaBanner extends StatelessWidget {
  const _QuotaBanner();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    return Container(
      key: const ValueKey('transcripts-quota-banner'),
      margin: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.sm,
        BhcSpacing.edge,
        BhcSpacing.sm,
      ),
      padding: const EdgeInsets.all(BhcSpacing.md),
      decoration: BoxDecoration(
        color: colors.raised,
        borderRadius: BorderRadius.circular(BhcShapes.of(context).card),
        border: Border.all(color: colors.hairline),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 20, color: colors.text),
          const SizedBox(width: BhcSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.transcriptsQuotaFullTitle,
                  style: theme.textTheme.titleSmall,
                ),
                Text(
                  l10n.transcriptsQuotaFullBody,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
