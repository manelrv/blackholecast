import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/search_repository.dart' show SearchErrorKind;
import '../../domain/search_service.dart';

/// Runs the queries of one search box (the Search screen or the desktop
/// panel) against a [SearchService] and keeps the latest [results].
///
/// Typing: the local groups (your podcasts, episodes, bookmarks; the
/// transcripts arrive after them) are asked at
/// once and shown while [DirectoryStatus.loading]; the directory is asked
/// after [debounce] without typing. [submit] asks everything now. A newer
/// query cancels the older one, whose late answers are dropped.
class UnifiedSearchController extends ChangeNotifier {
  UnifiedSearchController(
    this._service, {
    this.limitPerGroup,
    this.debounce = const Duration(milliseconds: 400),
  });

  final SearchService _service;

  /// Passed to [SearchService.search]; null for the full screen.
  final int? limitPerGroup;
  final Duration debounce;

  Timer? _timer;
  StreamSubscription<SearchResults>? _local;
  StreamSubscription<SearchResults>? _full;
  int _id = 0;
  String _query = '';
  SearchResults? _results;
  bool _disposed = false;

  /// The trimmed text last asked; empty when nothing is searched.
  String get query => _query;

  /// The latest answer; null while nothing was asked or answered yet.
  SearchResults? get results => _results;

  /// Typing: [text] is the whole text of the field.
  void setQuery(String text) {
    final query = text.trim();
    if (query == _query) return;
    _stop();
    _query = query;
    if (query.isEmpty) {
      _results = null;
      _changed();
      return;
    }
    final id = ++_id;
    _local = _service
        .search(query, limitPerGroup: limitPerGroup, includeDirectory: false)
        .listen(
          (r) => _take(id, r, pending: true),
          onError: (Object _) => _take(id, SearchResults(query: query)),
        );
    _timer = Timer(debounce, () => _start(id, query));
  }

  /// The Search key or Enter: asks everything at once, even the same text.
  void submit(String text) {
    final query = text.trim();
    _stop();
    _query = query;
    if (query.isEmpty) {
      _results = null;
      _changed();
      return;
    }
    _start(++_id, query);
  }

  /// Asks the current query again (the Retry button).
  void retry() {
    if (_query.isNotEmpty) submit(_query);
  }

  /// Forgets the query and its results.
  void clear() {
    _stop();
    _query = '';
    _results = null;
    _changed();
  }

  void _start(int id, String query) {
    _timer?.cancel();
    _local?.cancel();
    _local = null;
    _full?.cancel();
    _full = _service
        .search(query, limitPerGroup: limitPerGroup)
        .listen(
          (r) => _take(id, r),
          onError: (Object _) => _take(
            id,
            (_results ?? SearchResults(query: query)).withDirectory(
              status: DirectoryStatus.failed,
              error: SearchErrorKind.network,
            ),
          ),
        );
  }

  void _take(int id, SearchResults r, {bool pending = false}) {
    if (id != _id || _disposed) return;
    // Local only: the directory is still to be asked.
    var next = pending && r.link == null
        ? r.withDirectory(status: DirectoryStatus.loading)
        : r;
    // A new search of the same text starts without the transcripts (they come
    // last): what the previous one found stays until they arrive, so the
    // group does not blink away and back.
    final before = _results;
    if (next.transcriptsPending &&
        before != null &&
        before.query == next.query &&
        before.link == null) {
      next = next.withTranscripts(before.transcripts, pending: true);
    }
    _results = next;
    _changed();
  }

  void _stop() {
    _id++;
    _timer?.cancel();
    unawaited(_local?.cancel());
    unawaited(_full?.cancel());
    _local = null;
    _full = null;
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _stop();
    super.dispose();
  }
}
