import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/feed/feed_fetcher.dart';
import '../../data/search/feed_choice.dart';
import '../../domain/discover.dart' show DiscoverPodcast;
import '../../domain/discover_ranking.dart' show ForYouReason;
import '../../domain/feed_submission.dart';
import '../../domain/network_status.dart';
import '../../domain/search_service.dart' show DirectoryStatus;
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/radio_station.dart' show RadioStation;
import '../../domain/recent_searches.dart';
import '../../domain/search_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../../state/radio.dart';
import '../podcast/podcast_preview_screen.dart';
import '../podcast/podcast_screen.dart';
import '../radio/radio_library.dart' show radioErrorMessage;
import '../discover/discover_labels.dart';
import '../discover/discover_shelves.dart';
import '../search/search_filter.dart';
import '../search/search_groups_view.dart';
import '../search/search_action_ui.dart';
import '../search/search_actions.dart';
import '../search/search_opener.dart';
import '../search/unified_search_controller.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_typography.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/feed_error_message.dart';
import '../widgets/filled_search_field.dart';
import '../widgets/screen_header.dart';
import 'link_guide_sheet.dart';
import 'search_result_row.dart';

/// One screen to find a podcast: text that looks like a URL subscribes to that
/// feed (with optional credentials); any other text searches (debounced).
/// Pops with the subscribed `Podcast` on success, or, when it is a tab root
/// (nothing to pop), calls [onSubscribed] instead.
class AddPodcastScreen extends ConsumerStatefulWidget {
  const AddPodcastScreen({super.key, this.onSubscribed, this.searchFocus});

  /// Focus node of the search field, for an owner that focuses it.
  final FocusNode? searchFocus;

  /// Called with the subscribed podcast instead of popping the screen.
  final void Function(Podcast podcast)? onSubscribed;

  @override
  ConsumerState<AddPodcastScreen> createState() => _AddPodcastScreenState();
}

class _AddPodcastScreenState extends ConsumerState<AddPodcastScreen> {
  final _url = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _private = false;
  bool _working = false;
  bool _invalidUrl = false;
  FeedFetchErrorKind? _error;
  bool _noFeedOnPage = false;

  late final _search = UnifiedSearchController(ref.read(searchServiceProvider));
  late final _opener = SearchOpener(
    ref,
    () => mounted ? Navigator.of(context) : null,
  );

  /// The groups the listener expanded with "See all N" (for this query).
  final _expanded = <SearchGroup>{};
  Uri? _subscribing; // normalized feed URL of the row being subscribed

  /// Whether the unified title bar (macOS) owns the search field: this screen
  /// then shows none, and follows [searchInputProvider] instead.
  bool get _barField => ref.read(platformServicesProvider).unifiedTitleBar;

  /// Tells the title bar's field what this screen put in its own text.
  void _mirror(String text) {
    if (!_barField) return;
    final input = ref.read(searchInputProvider.notifier);
    if (ref.read(searchInputProvider).text != text) input.setText(text);
  }

  @override
  void initState() {
    super.initState();
    _search.addListener(() {
      if (mounted) setState(() {});
    });
    if (_barField) {
      // Text typed in the bar before this screen was first shown.
      final text = ref.read(searchInputProvider).text;
      if (text.isNotEmpty) {
        _url.text = text;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          // Enter pressed before this screen existed searches at once.
          if (ref.read(searchInputProvider).submits > 0) {
            _onSubmitted(text);
          } else {
            _onChanged(text);
          }
        });
      }
    }
  }

  /// The title bar's field changed: its text becomes the query (or the URL),
  /// and Enter submits like the keyboard's Search key.
  void _inputChanged(SearchInput? previous, SearchInput next) {
    if (next.text != _url.text) {
      if (next.text.isEmpty) {
        _clearText();
      } else {
        _url.value = TextEditingValue(
          text: next.text,
          selection: TextSelection.collapsed(offset: next.text.length),
        );
        _onChanged(next.text);
      }
    } else if (previous != null && next.submits != previous.submits) {
      _onSubmitted(next.text);
    }
  }

  /// Finishes a subscription: pops with [podcast], or hands it to
  /// [AddPodcastScreen.onSubscribed] and leaves the screen ready for the next.
  void _done(Podcast podcast) {
    final callback = widget.onSubscribed;
    if (callback == null) {
      Navigator.of(context).pop(podcast);
      return;
    }
    setState(() {
      _working = false;
      _subscribing = null;
    });
    callback(podcast);
  }

  @override
  void dispose() {
    _search.dispose();
    _url.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  /// True when [input] has a scheme, or looks like `host.tld/path` (a dot, no
  /// spaces); anything else is a search.
  static bool looksLikeUrl(String input) => looksLikeFeedUrl(input);

  /// Remembers [query] as a recent search (never a URL: the repository
  /// refuses those); a storage failure is not worth showing.
  void _remember(String query) {
    if (query.trim().isEmpty) return;
    unawaited(
      ref
          .read(recentSearchesRepositoryProvider)
          .add(query)
          .catchError((Object _) {}),
    );
  }

  void _runRecent(String query) {
    _url.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    _mirror(query);
    _remember(query);
    _expanded.clear();
    _search.submit(query);
  }

  void _clearText() {
    _search.clear();
    _expanded.clear();
    _url.clear();
    _mirror('');
    setState(() {
      _invalidUrl = false;
      _error = null;
      _noFeedOnPage = false;
    });
  }

  void _onChanged(String text) {
    if (_noFeedOnPage) setState(() => _noFeedOnPage = false);
    final query = text.trim();
    if (query != _search.query) _expanded.clear();
    if (query.isEmpty || looksLikeUrl(query)) {
      _search.clear();
    } else {
      _search.setQuery(query);
    }
    setState(() {});
  }

  Future<void> _subscribeResult(SearchResult result) async {
    _remember(_url.text);
    setState(() {
      _subscribing = normalizeFeedUrl(result.feedUrl);
      _error = null;
    });
    try {
      // The same choice as the preview: the candidate with the newest
      // episode, and its fetch is reused by the subscribe.
      final chosen = await chooseFeed(
        ref.read(feedFetcherProvider),
        result,
        resolve: ref.read(feedPageFinderProvider).resolveIvoox,
      );
      final podcast = await ref
          .read(podcastRepositoryProvider)
          .subscribe(chosen.feedUrl, previewFeed: chosen.updated);
      if (mounted) _done(podcast);
    } on FeedFetchException catch (e) {
      if (mounted) {
        setState(() {
          _subscribing = null;
          _error = e.kind;
        });
      }
    }
  }

  Future<void> _openResult(SearchResult result, Podcast? subscribed) async {
    _remember(_url.text);
    final navigator = Navigator.of(context);
    if (subscribed != null) {
      await navigator.push<void>(
        MaterialPageRoute(builder: (_) => PodcastScreen(podcast: subscribed)),
      );
      return;
    }
    final podcast = await navigator.push<Podcast>(
      MaterialPageRoute(
        builder: (_) =>
            PodcastPreviewScreen(result: result, reportFollow: true),
      ),
    );
    if (podcast != null && mounted) _done(podcast);
  }

  void _onSubmitted(String text) {
    if (_working) return;
    final query = text.trim();
    if (query.isNotEmpty && !looksLikeUrl(query)) {
      _remember(query);
      _expanded.clear();
      setState(() => _error = null);
      _search.submit(query);
    } else {
      _subscribe();
    }
  }

  /// Adds `https://` when there is no scheme; null when it cannot be parsed.
  static Uri? _parse(String input) {
    final text = input.trim();
    if (text.isEmpty || text.contains(RegExp(r'\s'))) return null;
    final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
    if (uri == null || uri.host.isEmpty) return null;
    return uri;
  }

  Future<void> _subscribe() async {
    final url = _parse(_url.text);
    if (url == null) {
      setState(() {
        _invalidUrl = true;
        _error = null;
      });
      return;
    }
    setState(() {
      _invalidUrl = false;
      _error = null;
      _noFeedOnPage = false;
      _working = true;
    });
    final credentials = _private
        ? FeedCredentials(username: _username.text, password: _password.text)
        : null;
    try {
      // An iVoox podcast (page or mirror feed URL) moves to the show's real
      // feed when its page names one (S6); other URLs pass through.
      final target = await ref.read(feedPageFinderProvider).resolveIvoox(url);
      if (!mounted) return;
      final podcast = await _subscribeTo(target, credentials);
      _submitToIndex(podcast, withCredentials: credentials != null);
      if (mounted) _done(podcast);
    } on _PageHasNoFeed {
      if (mounted) {
        setState(() {
          _working = false;
          _noFeedOnPage = true;
        });
      }
    } on _Cancelled {
      if (mounted) setState(() => _working = false);
    } on FeedFetchException catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          _error = e.kind;
        });
      }
    }
  }

  /// Fire-and-forget (S5): asks the server to submit a feed added by link to
  /// the open podcast index. Never blocks or fails the subscribe; the thanks
  /// SnackBar only shows when the feed was just submitted and the switch
  /// [showSubmitThanks] is on.
  void _submitToIndex(Podcast podcast, {required bool withCredentials}) {
    final messenger = ScaffoldMessenger.of(context);
    final thanks = AppLocalizations.of(context).submitThanks;
    final enabled = ref.read(submitThanksEnabledProvider);
    unawaited(
      ref
          .read(feedSubmitterProvider)
          .submit(podcast.feedUrl, withCredentials: withCredentials)
          .then((result) {
            if (result == SubmitResult.submitted && enabled) {
              messenger
                ..hideCurrentSnackBar()
                ..showSnackBar(SnackBar(content: Text(thanks)));
            }
          })
          .catchError((Object _) {}),
    );
  }

  /// Subscribes to [url] as a feed; when it is a web page instead, finds its
  /// feed (S2) and subscribes to that, asking when the page names several.
  Future<Podcast> _subscribeTo(Uri url, FeedCredentials? credentials) async {
    final repository = ref.read(podcastRepositoryProvider);
    try {
      return await repository.subscribe(url, credentials: credentials);
    } on FeedFetchException catch (e) {
      if (e.kind != FeedFetchErrorKind.notAFeed) rethrow;
    }
    final feeds = await ref.read(feedPageFinderProvider).find(url);
    if (!mounted) throw const _Cancelled();
    if (feeds.isEmpty) throw const _PageHasNoFeed();
    final feed = feeds.length == 1 ? feeds.first : await _chooseFeed(feeds);
    if (feed == null || !mounted) throw const _Cancelled();
    return repository.subscribe(feed);
  }

  Future<Uri?> _chooseFeed(List<Uri> feeds) {
    final l10n = AppLocalizations.of(context);
    return showModalBottomSheet<Uri>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Column(
          key: const ValueKey('feed-choice'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                BhcSpacing.edge,
                0,
                BhcSpacing.edge,
                BhcSpacing.sm,
              ),
              child: Text(
                l10n.feedChoiceTitle,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            for (final feed in feeds)
              ListTile(
                key: ValueKey('feed-choice-$feed'),
                title: Text(feed.toString(), maxLines: 2),
                onTap: () => Navigator.of(context).pop(feed),
              ),
          ],
        ),
      ),
    );
  }

  Widget _status(
    BuildContext context,
    String message, {
    bool retry = false,
    VoidCallback? onRetry,
  }) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: BhcSpacing.edge,
        vertical: BhcSpacing.xxl,
      ),
      child: Column(
        children: [
          Text(
            message,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: BhcColors.of(context).muted),
          ),
          if (retry)
            TextButton(
              onPressed: onRetry ?? _search.retry,
              child: Text(l10n.searchRetry),
            ),
        ],
      ),
    );
  }

  /// Adds the podcast whose http(s) link is on the clipboard, through the same
  /// flow as a pasted URL; otherwise says what to copy.
  Future<void> _pasteLink() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
    if (!mounted) return;
    final uri = text == null || text.contains(RegExp(r'\s'))
        ? null
        : Uri.tryParse(text);
    final isWebLink =
        uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
    if (!isWebLink) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context).searchPasteLinkFirst),
          ),
        );
      return;
    }
    _search.clear();
    _url.value = TextEditingValue(
      text: text!,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _mirror(text);
    setState(() {});
    unawaited(_subscribe());
  }

  /// Hint card under empty results: where to find a page link, and a shortcut
  /// to paste it.
  Widget _linkHintCard(BuildContext context, AppLocalizations l10n) {
    final colors = BhcColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
      child: Material(
        key: const ValueKey('search-link-hint'),
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        shape: BhcShapes.of(context).border(
          BhcShapes.of(context).card,
          side: BorderSide(color: colors.hairline, width: BhcStroke.hairline),
        ),
        child: Padding(
          padding: const EdgeInsets.all(BhcSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.searchLinkHint,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: BhcSpacing.md),
              Row(
                children: [
                  FilledButton(
                    key: const ValueKey('search-link-hint-paste'),
                    onPressed: _pasteLink,
                    child: Text(l10n.searchLinkHintPaste),
                  ),
                  const SizedBox(width: BhcSpacing.sm),
                  TextButton(
                    key: const ValueKey('search-link-hint-how'),
                    onPressed: () => showLinkGuide(context),
                    child: Text(l10n.searchLinkHintHow),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The quiet last row under results.
  Widget _linkHintRow(BuildContext context, AppLocalizations l10n) {
    return Padding(
      key: const ValueKey('search-link-hint'),
      padding: const EdgeInsetsDirectional.fromSTEB(
        BhcSpacing.edge,
        BhcSpacing.md,
        BhcSpacing.sm,
        0,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              l10n.searchLinkHint,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: BhcColors.of(context).muted),
            ),
          ),
          TextButton(
            key: const ValueKey('search-link-hint-how'),
            onPressed: () => showLinkGuide(context),
            child: Text(l10n.searchLinkHintHow),
          ),
        ],
      ),
    );
  }

  /// The line for a directory that did not answer.
  String _directoryMessage(AppLocalizations l10n, SearchErrorKind? kind) =>
      searchDirectoryMessage(
        l10n,
        kind,
        offline: ref.read(networkTypeProvider).value == NetworkType.none,
      );

  /// The filters and the grouped results (T2): your podcasts, episodes,
  /// bookmarks and Discover; or what stands in for them while there is
  /// nothing to show.
  Widget _resultsSection(BuildContext context, AppLocalizations l10n) {
    final subscribed = {
      for (final p
          in ref.watch(subscriptionsProvider).value ?? const <Podcast>[])
        normalizeFeedUrl(p.feedUrl): p,
    };
    ref.watch(networkTypeProvider); // the failure line says offline
    final filter = ref.watch(searchFilterProvider);
    final results = _search.results;
    final query = _url.text.trim();
    searchActionSources(ref);
    final actions = results == null || results.link != null
        ? const <SearchAction>[]
        : searchActionsFor(ref, l10n, query);
    // The radio stations that match (live radio, S4.1): asked after the
    // debounce; a link or a filter without radio asks nothing.
    final radio = results == null || results.link != null || !filter.showsRadio
        ? null
        : ref.watch(radioSearchProvider(results.query));
    final stations = radio?.value ?? const <RadioStation>[];
    final Widget body;
    if (results == null) {
      body = const SizedBox.shrink();
    } else if (SearchGroupsView.hasRows(results, filter, actions, stations)) {
      body = Column(
        children: [
          SearchGroupsView(
            results: results,
            filter: filter,
            expanded: _expanded,
            onExpand: (group) => setState(() => _expanded.add(group)),
            onRetry: _search.retry,
            directoryMessage: (kind) => _directoryMessage(l10n, kind),
            now: ref.read(homeClockProvider)(),
            actions: actions,
            radio: stations,
            onAction: (a) => runSearchAction(context, ref, a),
            onPodcast: (p) => _opener.podcast(p, query: query),
            onEpisode: (h) => _opener.episode(h, query: query),
            onTranscript: (h) => _opener.transcript(h, query: query),
            onBookmark: (h) => _opener.bookmark(h, query: query),
            bookmarkPlayable: (b) => _opener.resolve(b) != null,
            discoverRow: (result) => SearchResultRow(
              key: ValueKey(result.feedUrl),
              result: result,
              following: subscribed[normalizeFeedUrl(result.feedUrl)] != null,
              busy: _subscribing == normalizeFeedUrl(result.feedUrl),
              enabled: _subscribing == null,
              onOpen: () => _openResult(
                result,
                subscribed[normalizeFeedUrl(result.feedUrl)],
              ),
              onFollow: () => _subscribeResult(result),
            ),
          ),
          _linkHintRow(context, l10n),
        ],
      );
    } else if (filter.showsDiscover &&
        results.directory == DirectoryStatus.loading) {
      body = const SearchSkeleton(key: ValueKey('search-skeleton'));
    } else if (filter.showsDiscover &&
        results.directory == DirectoryStatus.failed) {
      final kind = results.directoryError;
      body = _status(
        context,
        _directoryMessage(l10n, kind),
        retry: kind != SearchErrorKind.invalidQuery,
      );
    } else if (radio != null && radio.isLoading) {
      // Nothing else was found and the stations are still coming: not "no
      // results" yet.
      body = const SearchSkeleton(key: ValueKey('search-skeleton'));
    } else if (filter == SearchFilter.radio &&
        radio != null &&
        radio.hasError) {
      body = _status(
        context,
        radioErrorMessage(
          l10n,
          offline: ref.read(networkTypeProvider).value == NetworkType.none,
        ),
        retry: true,
        onRetry: () => ref.invalidate(radioSearchProvider(results.query)),
      );
    } else {
      body = Column(
        children: [
          _status(context, l10n.searchNoResultsFor(query)),
          _linkHintCard(context, l10n),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: BhcSpacing.md),
          child: SearchFilterChips(),
        ),
        body,
      ],
    );
  }

  Widget _field(BuildContext context, AppLocalizations l10n) {
    if (_barField) {
      // The field is the title bar's; only its error stays here.
      return _invalidUrl
          ? Padding(
              padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
              child: Text(
                l10n.feedUrlInvalid,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            )
          : const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
      child: FilledSearchField(
        fieldKey: const ValueKey('search-field'),
        clearKey: const ValueKey('search-clear'),
        controller: _url,
        hint: l10n.searchFieldHint,
        autofocus: true,
        focusNode: widget.searchFocus,
        // Mostly podcast names: text keyboard with a Search key. No
        // autocorrect or capitalization, so pasted URLs stay intact.
        keyboardType: TextInputType.text,
        enabled: !_working,
        onChanged: _onChanged,
        onSubmitted: _onSubmitted,
        onClearPressed: _clearText,
        errorText: _invalidUrl ? l10n.feedUrlInvalid : null,
      ),
    );
  }

  /// The card of URL mode (S7): the URL, the private-feed switch with its
  /// credentials, and Add.
  Widget _urlCard(BuildContext context, AppLocalizations l10n) {
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.lg,
        BhcSpacing.edge,
        0,
      ),
      child: Material(
        key: const ValueKey('search-url-card'),
        color: theme.colorScheme.surfaceContainerLow,
        shape: BhcShapes.of(context).border(
          BhcShapes.of(context).card,
          side: BorderSide(color: colors.hairline, width: BhcStroke.hairline),
        ),
        child: Padding(
          padding: const EdgeInsets.all(BhcSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.searchAddFeedTitle,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontFamily: BhcTypography.of(context).display,
                  fontWeight: BhcType.medium,
                ),
              ),
              const SizedBox(height: BhcSpacing.xs),
              Text(
                _url.text.trim(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.privateFeedLabel),
                value: _private,
                onChanged: _working
                    ? null
                    : (v) => setState(() => _private = v),
              ),
              if (_private) ...[
                TextField(
                  controller: _username,
                  enabled: !_working,
                  autocorrect: false,
                  decoration: InputDecoration(labelText: l10n.usernameLabel),
                ),
                const SizedBox(height: BhcSpacing.md),
                TextField(
                  controller: _password,
                  enabled: !_working,
                  obscureText: true,
                  autocorrect: false,
                  decoration: InputDecoration(labelText: l10n.passwordLabel),
                ),
              ],
              const SizedBox(height: BhcSpacing.lg),
              FilledButton(
                onPressed: _working ? null : _subscribe,
                child: _working
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(l10n.searchAddButton),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// A row of the Discover shelves: the same open and Follow as a search
  /// result, with the reason it is suggested under the title.
  Widget _discoverShelfRow(
    DiscoverPodcast podcast,
    ForYouReason? reason,
    Map<Uri, Podcast> subscribed,
  ) {
    final result = discoverResult(podcast);
    final feed = normalizeFeedUrl(result.feedUrl);
    final line = reason == null
        ? null
        : discoverReasonLine(AppLocalizations.of(context), reason);
    return SearchResultRow(
      result: result,
      following: subscribed[feed] != null,
      busy: _subscribing == feed,
      enabled: _subscribing == null,
      note: line?.text,
      noteEmphasis: line?.emphasis,
      onOpen: () => _openResult(result, subscribed[feed]),
      onFollow: () => _subscribeResult(result),
    );
  }

  /// Before typing: what to type and the recent searches (OPML import is in
  /// Settings and on the empty Library).
  Widget _start(BuildContext context, AppLocalizations l10n) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: BhcColors.of(context).muted,
    );
    final recents = ref.watch(recentSearchesProvider).value ?? const [];
    final subscribed = {
      for (final p
          in ref.watch(subscriptionsProvider).value ?? const <Podcast>[])
        normalizeFeedUrl(p.feedUrl): p,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            BhcSpacing.edge,
            BhcSpacing.lg,
            BhcSpacing.edge,
            0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.searchHint, style: muted),
              const SizedBox(height: BhcSpacing.xs),
              Text(l10n.searchHelpPrivate, style: muted),
            ],
          ),
        ),
        DiscoverShelves(
          rowBuilder: (podcast, reason) =>
              _discoverShelfRow(podcast, reason, subscribed),
        ),
        if (recents.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(
              BhcSpacing.edge,
              BhcSpacing.lg,
              BhcSpacing.sm,
              0,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      l10n.searchRecentTitle.toUpperCase(),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: BhcColors.of(context).muted,
                        letterSpacing: 1.8,
                      ),
                    ),
                  ),
                ),
                TextButton(
                  key: const ValueKey('recent-clear'),
                  onPressed: () => unawaited(
                    ref.read(recentSearchesRepositoryProvider).clear(),
                  ),
                  child: Text(l10n.searchRecentClear),
                ),
              ],
            ),
          ),
          for (final query in recents)
            InkWell(
              key: ValueKey('recent-$query'),
              onTap: () => _runRecent(query),
              child: Padding(
                padding: const EdgeInsetsDirectional.only(
                  start: BhcSpacing.edge,
                  end: BhcSpacing.sm,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.history,
                      size: 20,
                      color: BhcColors.of(context).muted,
                    ),
                    const SizedBox(width: BhcSpacing.md),
                    Expanded(
                      child: Text(
                        query,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      key: ValueKey('recent-remove-$query'),
                      icon: const Icon(Icons.close, size: 18),
                      tooltip: l10n.searchRecentRemove(query),
                      onPressed: () => unawaited(
                        ref
                            .read(recentSearchesRepositoryProvider)
                            .remove(query),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final error = _error;
    final blank = _url.text.trim().isEmpty;
    final isUrl = looksLikeUrl(_url.text);
    if (_barField) ref.listen(searchInputProvider, _inputChanged);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.only(bottom: BhcSpacing.xl),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: [
            ScreenHeader(
              title: l10n.navSearch,
              titleKey: const ValueKey('search-title'),
            ),
            _field(context, l10n),
            if (error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  BhcSpacing.edge,
                  BhcSpacing.md,
                  BhcSpacing.edge,
                  0,
                ),
                child: Text(
                  feedErrorMessage(l10n, error),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (_noFeedOnPage)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  BhcSpacing.edge,
                  BhcSpacing.md,
                  BhcSpacing.edge,
                  0,
                ),
                child: Text(
                  l10n.feedErrorNoFeedOnPage,
                  key: const ValueKey('no-feed-on-page'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (blank)
              _start(context, l10n)
            else if (isUrl)
              _urlCard(context, l10n)
            else
              _resultsSection(context, l10n),
          ],
        ),
      ),
    );
  }
}

/// The pasted page names no podcast feed (S2).
class _PageHasNoFeed implements Exception {
  const _PageHasNoFeed();
}

/// The user dismissed the feed choice, or the screen went away.
class _Cancelled implements Exception {
  const _Cancelled();
}
