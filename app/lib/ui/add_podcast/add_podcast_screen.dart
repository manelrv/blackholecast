import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/feed/feed_fetcher.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/search_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../podcast/podcast_preview_screen.dart';
import '../podcast/podcast_screen.dart';
import '../widgets/cover_image.dart';
import '../widgets/feed_error_message.dart';

/// One screen to find a podcast: text that looks like a URL subscribes to that
/// feed (with optional credentials); any other text searches (debounced).
/// Pops with the subscribed `Podcast` on success, or, when it is a tab root
/// (nothing to pop), calls [onSubscribed] instead.
class AddPodcastScreen extends ConsumerStatefulWidget {
  const AddPodcastScreen({super.key, this.onSubscribed});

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

  static const _debounce = Duration(milliseconds: 400);
  Timer? _timer;
  int _searchId = 0;
  _SearchState _search = const _Idle();
  Uri? _subscribing; // normalized feed URL of the row being subscribed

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
    _timer?.cancel();
    _url.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  /// True when [input] has a scheme, or looks like `host.tld/path` (a dot, no
  /// spaces); anything else is a search.
  static bool looksLikeUrl(String input) {
    final text = input.trim();
    if (text.isEmpty || text.contains(RegExp(r'\s'))) return false;
    return RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(text) ||
        RegExp(r'^[^/.]+(\.[^/.]+)+(/|$)').hasMatch(text);
  }

  void _onChanged(String text) {
    _timer?.cancel();
    final query = text.trim();
    if (query.isEmpty || looksLikeUrl(query)) {
      _searchId++;
      setState(() => _search = const _Idle());
      return;
    }
    setState(() {});
    _timer = Timer(_debounce, () => _runSearch(query));
  }

  Future<void> _runSearch(String query) async {
    final id = ++_searchId;
    setState(() {
      _search = const _Loading();
      _error = null;
    });
    _SearchState next;
    try {
      final results = dedupeByFeed(
        await ref.read(searchRepositoryProvider).search(query),
      );
      next = results.isEmpty ? const _Empty() : _Results(results);
    } on SearchException catch (e) {
      next = _Failed(e.kind == SearchErrorKind.invalidQuery);
    }
    if (mounted && id == _searchId) setState(() => _search = next);
  }

  Future<void> _subscribeResult(SearchResult result) async {
    setState(() {
      _subscribing = normalizeFeedUrl(result.feedUrl);
      _error = null;
    });
    try {
      final podcast = await ref
          .read(podcastRepositoryProvider)
          .subscribe(result.feedUrl);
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
    final navigator = Navigator.of(context);
    if (subscribed != null) {
      await navigator.push<void>(
        MaterialPageRoute(builder: (_) => PodcastScreen(podcast: subscribed)),
      );
      return;
    }
    final podcast = await navigator.push<Podcast>(
      MaterialPageRoute(builder: (_) => PodcastPreviewScreen(result: result)),
    );
    if (podcast != null && mounted) _done(podcast);
  }

  void _onSubmitted(String text) {
    if (_working) return;
    final query = text.trim();
    if (query.isNotEmpty && !looksLikeUrl(query)) {
      _timer?.cancel();
      _runSearch(query);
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
      _working = true;
    });
    final repository = ref.read(podcastRepositoryProvider);
    try {
      final podcast = await repository.subscribe(
        url,
        credentials: _private
            ? FeedCredentials(
                username: _username.text,
                password: _password.text,
              )
            : null,
      );
      if (mounted) _done(podcast);
    } on FeedFetchException catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          _error = e.kind;
        });
      }
    }
  }

  List<Widget> _resultsSection(BuildContext context, AppLocalizations l10n) {
    final subscribed = {
      for (final p
          in ref.watch(subscriptionsProvider).value ?? const <Podcast>[])
        normalizeFeedUrl(p.feedUrl): p,
    };
    return switch (_search) {
      _Idle() => const [],
      _Loading() => const [
        Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        ),
      ],
      _Empty() => [
        Padding(
          padding: const EdgeInsets.all(24),
          child: Center(child: Text(l10n.searchNoResults)),
        ),
      ],
      _Failed(:final invalid) => [
        Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              Text(
                invalid ? l10n.searchErrorInvalid : l10n.searchErrorNetwork,
                textAlign: TextAlign.center,
              ),
              if (!invalid)
                TextButton(
                  onPressed: () => _runSearch(_url.text.trim()),
                  child: Text(l10n.searchRetry),
                ),
            ],
          ),
        ),
      ],
      _Results(:final results) => [
        const SizedBox(height: 8),
        for (final result in results)
          _resultTile(
            l10n,
            result,
            subscribed[normalizeFeedUrl(result.feedUrl)],
          ),
      ],
    };
  }

  Widget _resultTile(
    AppLocalizations l10n,
    SearchResult result,
    Podcast? subscribed,
  ) {
    final busy = _subscribing == normalizeFeedUrl(result.feedUrl);
    final Widget trailing;
    if (subscribed != null) {
      trailing = Text(l10n.subscribedLabel);
    } else if (busy) {
      trailing = const SizedBox.square(
        dimension: 24,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    } else {
      trailing = OutlinedButton(
        onPressed: _subscribing != null ? null : () => _subscribeResult(result),
        child: Text(l10n.subscribeButton),
      );
    }
    return ListTile(
      key: ValueKey(result.feedUrl),
      leading: CoverImage(url: result.imageUrl, size: 48),
      title: Text(result.title),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (result.author != null) Text(result.author!),
          if (result.episodeCount != null)
            Text(l10n.episodeCount(result.episodeCount!)),
        ],
      ),
      trailing: trailing,
      onTap: _subscribing != null
          ? null
          : () => _openResult(result, subscribed),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final error = _error;
    final blank = _url.text.trim().isEmpty;
    final isUrl = looksLikeUrl(_url.text);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.searchOrPasteUrl)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _url,
            autofocus: true,
            // Mostly podcast names: text keyboard with a Search key. No
            // autocorrect or capitalization, so pasted URLs stay intact.
            keyboardType: TextInputType.text,
            autocorrect: false,
            textCapitalization: TextCapitalization.none,
            enabled: !_working,
            textInputAction: TextInputAction.search,
            onChanged: _onChanged,
            onSubmitted: _onSubmitted,
            decoration: InputDecoration(
              labelText: l10n.searchOrPasteUrl,
              errorText: _invalidUrl ? l10n.feedUrlInvalid : null,
            ),
          ),
          if (isUrl) ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.privateFeedLabel),
              value: _private,
              onChanged: _working ? null : (v) => setState(() => _private = v),
            ),
            if (_private) ...[
              TextField(
                controller: _username,
                enabled: !_working,
                autocorrect: false,
                decoration: InputDecoration(labelText: l10n.usernameLabel),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _password,
                enabled: !_working,
                obscureText: true,
                autocorrect: false,
                decoration: InputDecoration(labelText: l10n.passwordLabel),
              ),
            ],
          ],
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                feedErrorMessage(l10n, error),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (isUrl) ...[
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _working ? null : _subscribe,
              child: _working
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(l10n.subscribeButton),
            ),
          ],
          if (blank)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(l10n.searchHint, textAlign: TextAlign.center),
            ),
          ..._resultsSection(context, l10n),
        ],
      ),
    );
  }
}

sealed class _SearchState {
  const _SearchState();
}

class _Idle extends _SearchState {
  const _Idle();
}

class _Loading extends _SearchState {
  const _Loading();
}

class _Empty extends _SearchState {
  const _Empty();
}

class _Failed extends _SearchState {
  const _Failed(this.invalid);

  /// The text was rejected (not a connectivity problem).
  final bool invalid;
}

class _Results extends _SearchState {
  const _Results(this.results);

  final List<SearchResult> results;
}
