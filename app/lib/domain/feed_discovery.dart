import 'dart:convert';

/// Turns the URL of a web page into feed URLs. Pure: no network.
///
/// Three sources, in this order:
/// 1. Known iVoox URL shapes (a podcast page names its feed, no fetch needed).
/// 2. An iVoox episode page: the episode's own podcast, read from the page's
///    structured data (never from the related podcasts the page also links).
/// 3. Standard RSS / Atom autodiscovery (`<link rel="alternate">`).
class FeedDiscovery {
  const FeedDiscovery._();

  static final _podcastPage = RegExp(r'_sq_f1(\d+)_1\.html$');
  static final _episodePage = RegExp(r'_rf_\d+_1\.html$');
  static final _podcastId = RegExp(r'_sq_f1(\d+)_1\.html');

  /// iVoox's short link to a podcast: `go.ivoox.com/sq/<ID>`.
  static final _shortPodcast = RegExp(r'^/sq/(\d+)/?$');

  /// The podcast id of an iVoox page URL or short link, or null.
  static String? _pageId(Uri url) {
    if (!_isIvoox(url)) return null;
    if (url.host.toLowerCase() == 'go.ivoox.com') {
      return _shortPodcast.firstMatch(url.path)?.group(1);
    }
    return _podcastPage.firstMatch(url.path)?.group(1);
  }

  static bool _isIvoox(Uri url) {
    final host = url.host.toLowerCase();
    return host == 'ivoox.com' || host.endsWith('.ivoox.com');
  }

  /// The feed of an iVoox podcast page (`…_sq_f1<ID>_1.html`, with or without
  /// a language prefix, query or fragment) or short link
  /// (`go.ivoox.com/sq/<ID>`), or null for any other URL.
  static Uri? knownFeed(Uri page) {
    final id = _pageId(page);
    return id == null ? null : _ivooxFeed(id);
  }

  static final _feedId = RegExp(r'^/feed_fg_f1(\d+)_');

  /// The id of an iVoox podcast named by a page URL (`…_sq_f1<ID>_1.html`) or
  /// by an iVoox mirror feed URL (`feed_fg_f1<ID>_…`); null for anything else.
  static String? ivooxPodcastId(Uri url) {
    if (!_isIvoox(url)) return null;
    return _pageId(url) ?? _feedId.firstMatch(url.path)?.group(1);
  }

  /// The page of iVoox podcast [id]; it redirects to the page with the slug.
  static Uri ivooxPage(String id) =>
      Uri.parse('https://www.ivoox.com/podcast_sq_f1${id}_1.html');

  /// The `webFeed` of the schema.org data of an iVoox podcast page when it is
  /// an http(s) URL outside iVoox (the show's real feed, which iVoox only
  /// mirrors); null when there is none.
  static Uri? webFeed(String html) {
    final url = declaredWebFeed(html);
    return url != null && !_isIvoox(url) ? url : null;
  }

  /// The `webFeed` of the schema.org data of an iVoox podcast page whatever
  /// its host (an http(s) URL with a host), or null when the page declares
  /// none. [webFeed] leaves out the iVoox ones.
  static Uri? declaredWebFeed(String html) {
    for (final block in _jsonLd(html)) {
      final node = _find(block, (m) => m.containsKey('webFeed'));
      final value = node?['webFeed'];
      final url = value is String ? Uri.tryParse(value.trim()) : null;
      if (url != null &&
          (url.scheme == 'http' || url.scheme == 'https') &&
          url.host.isNotEmpty) {
        return url;
      }
    }
    return null;
  }

  /// True for an iVoox episode page (`…_rf_<ID>_1.html`).
  static bool isIvooxEpisode(Uri page) =>
      _isIvoox(page) && _episodePage.hasMatch(page.path);

  static Uri _ivooxFeed(String id) =>
      Uri.parse('https://feeds.ivoox.com/feed_fg_f1${id}_filtro_1.xml');

  /// The feeds [html] (the page at [page], after redirects) points to, best
  /// first; empty when there is none.
  static List<Uri> fromHtml(Uri page, String html) {
    // A link that redirected to an iVoox podcast page (its pages carry no
    // RSS autodiscovery link).
    final known = knownFeed(page);
    if (known != null) return [known];
    if (isIvooxEpisode(page)) {
      final id = _episodePodcastId(html);
      return id == null ? const [] : [_ivooxFeed(id)];
    }
    return _autodiscover(page, html);
  }

  /// The id of the podcast an episode page belongs to: the schema.org
  /// `partOfSeries` of the episode, else the last item of the breadcrumb.
  static String? _episodePodcastId(String html) {
    final blocks = _jsonLd(html).toList();
    for (final block in blocks) {
      final id = _idIn(
        _find(block, (m) => m.containsKey('partOfSeries')),
        'partOfSeries',
      );
      if (id != null) return id;
    }
    for (final block in blocks) {
      final list = _find(block, (m) => m['@type'] == 'BreadcrumbList');
      final items = list?['itemListElement'];
      if (items is List && items.isNotEmpty) {
        final last = items.last;
        final id = last is Map ? _idOfValue(last['item']) : null;
        if (id != null) return id;
      }
    }
    return null;
  }

  static String? _idIn(Map<String, Object?>? node, String key) =>
      node == null ? null : _idOfValue(node[key]);

  /// A podcast id from a string, or from a map's `@id` / `url` / `item`.
  static String? _idOfValue(Object? value) {
    if (value is String) return _podcastId.firstMatch(value)?.group(1);
    if (value is Map) {
      for (final key in const ['@id', 'url', 'item']) {
        final id = _idOfValue(value[key]);
        if (id != null) return id;
      }
    }
    return null;
  }

  /// First map in [node] (depth first) that satisfies [test].
  static Map<String, Object?>? _find(
    Object? node,
    bool Function(Map<String, Object?>) test,
  ) {
    if (node is Map) {
      final map = node.cast<String, Object?>();
      if (test(map)) return map;
      for (final child in map.values) {
        final found = _find(child, test);
        if (found != null) return found;
      }
    } else if (node is List) {
      for (final child in node) {
        final found = _find(child, test);
        if (found != null) return found;
      }
    }
    return null;
  }

  static Iterable<Object?> _jsonLd(String html) sync* {
    final scripts = RegExp(
      r'<script\b([^>]*)>(.*?)</script\s*>',
      caseSensitive: false,
      dotAll: true,
    );
    for (final m in scripts.allMatches(html)) {
      if (!RegExp(r'ld\+json', caseSensitive: false).hasMatch(m.group(1)!)) {
        continue;
      }
      try {
        yield jsonDecode(m.group(2)!);
      } on FormatException {
        continue;
      }
    }
  }

  static List<Uri> _autodiscover(Uri page, String html) {
    final feeds = <Uri>[];
    final titles = <Uri, String>{};
    for (final tag in RegExp(
      r'<link\b[^>]*>',
      caseSensitive: false,
    ).allMatches(html)) {
      final attrs = _attributes(tag.group(0)!);
      final rel = (attrs['rel'] ?? '').toLowerCase().split(RegExp(r'\s+'));
      final type = (attrs['type'] ?? '').toLowerCase().split(';').first.trim();
      final href = attrs['href']?.trim();
      if (!rel.contains('alternate') ||
          href == null ||
          href.isEmpty ||
          (type != 'application/rss+xml' && type != 'application/atom+xml')) {
        continue;
      }
      final Uri url;
      try {
        url = page.resolve(href).removeFragment();
      } on FormatException {
        continue;
      }
      final scheme = url.scheme.toLowerCase();
      if ((scheme != 'http' && scheme != 'https') || url.host.isEmpty) {
        continue;
      }
      if (feeds.contains(url)) continue;
      feeds.add(url);
      titles[url] = attrs['title'] ?? '';
    }
    final main = [
      for (final url in feeds)
        if (!_isComments(url, titles[url]!)) url,
    ];
    return main.isEmpty ? feeds : main;
  }

  static bool _isComments(Uri url, String title) =>
      title.toLowerCase().contains('comment') ||
      url.path.toLowerCase().contains('comment');

  static final _attribute = RegExp(
    r'''([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))''',
  );

  static Map<String, String> _attributes(String tag) => {
    for (final m in _attribute.allMatches(tag))
      m.group(1)!.toLowerCase(): _unescape(
        m.group(2) ?? m.group(3) ?? m.group(4) ?? '',
      ),
  };

  static String _unescape(String value) => value
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');
}
