/// A podcast found in (or written to) an OPML file.
///
/// Pure Dart: no Flutter, I/O or storage concerns.
library;

class OpmlFeed {
  const OpmlFeed({required this.feedUrl, required this.title, this.htmlUrl});

  /// Feed address exactly as the file wrote it (trimmed); private tokens in
  /// the query are kept.
  final Uri feedUrl;

  /// Never empty: the outline's `title`, else `text`, else the feed's host.
  final String title;

  /// Website of the podcast, when the file has one.
  final Uri? htmlUrl;
}
