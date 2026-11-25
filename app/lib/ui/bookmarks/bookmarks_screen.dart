import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/bookmark.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/filled_search_field.dart';
import '../widgets/screen_header.dart';
import 'bookmark_note_sheet.dart';
import 'bookmark_tile.dart';

/// Every bookmark, newest first (S4), each labelled with its episode and
/// podcast. The search field looks in the notes. A tap plays from that moment;
/// edit note and delete (with Undo) are in the menu of each one.
class BookmarksScreen extends ConsumerStatefulWidget {
  const BookmarksScreen({super.key});

  @override
  ConsumerState<BookmarksScreen> createState() => _BookmarksScreenState();
}

class _BookmarksScreenState extends ConsumerState<BookmarksScreen> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// The subscribed podcast and its episode a bookmark names; either may be
  /// null (unsubscribed, or an episode the feed dropped).
  (Podcast?, Episode?) _resolve(List<Podcast> podcasts, Bookmark b) {
    final feed = normalizeFeedUrl(b.feedUrl);
    for (final p in podcasts) {
      if (normalizeFeedUrl(p.feedUrl) != feed) continue;
      for (final e in p.episodes) {
        if (e.guid == b.guid) return (p, e);
      }
      return (p, null);
    }
    return (null, null);
  }

  void _delete(Bookmark b) {
    final l10n = AppLocalizations.of(context);
    final repository = ref.read(bookmarkRepositoryProvider);
    unawaited(repository.delete(b.id));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(l10n.bookmarkDeleted),
          action: SnackBarAction(
            label: l10n.bookmarkUndo,
            onPressed: () => unawaited(repository.restore(b.id)),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = BhcColors.of(context);
    final everything =
        ref.watch(allBookmarksProvider('')).value ?? const <Bookmark>[];
    final shown =
        ref.watch(allBookmarksProvider(_query)).value ?? const <Bookmark>[];
    final podcasts = ref.watch(subscriptionsProvider).value ?? const [];
    final play = ref.watch(playMomentProvider);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.only(bottom: BhcSpacing.xl),
          children: [
            ScreenHeader(
              title: l10n.bookmarksTitle,
              titleKey: const ValueKey('bookmarks-title'),
            ),
            if (everything.isEmpty && _query.isEmpty)
              Padding(
                key: const ValueKey('bookmarks-empty'),
                padding: const EdgeInsets.all(BhcSpacing.xl),
                child: Text(
                  l10n.bookmarksEmpty,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.muted),
                ),
              )
            else ...[
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: BhcSpacing.edge,
                ),
                child: FilledSearchField(
                  controller: _search,
                  hint: l10n.bookmarksSearchHint,
                  onChanged: (q) => setState(() => _query = q),
                  onClear: () => setState(() => _query = ''),
                ),
              ),
              if (shown.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(BhcSpacing.xl),
                  child: Text(
                    l10n.bookmarksNoMatches,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: colors.muted),
                  ),
                ),
              for (final b in shown)
                Builder(
                  builder: (context) {
                    final (podcast, episode) = _resolve(podcasts, b);
                    final playable = podcast != null && episode != null;
                    return BookmarkTile(
                      key: ValueKey(b.id),
                      bookmark: b,
                      podcastTitle: podcast?.title ?? b.feedUrl.host,
                      episodeTitle: episode?.title,
                      unavailable: !playable,
                      onTap: playable
                          ? () => play(podcast, episode, b.position)
                          : null,
                      onEdit: () =>
                          unawaited(showBookmarkNoteSheet(context, b)),
                      onDelete: () => _delete(b),
                    );
                  },
                ),
            ],
          ],
        ),
      ),
    );
  }
}
