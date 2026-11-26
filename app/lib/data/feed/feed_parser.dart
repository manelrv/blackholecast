import 'package:xml/xml.dart';

import '../../domain/podcast.dart';
import 'feed_values.dart';

/// Thrown when a document is not an RSS feed.
class FeedFormatException implements Exception {
  const FeedFormatException(this.message);

  final String message;

  @override
  String toString() => 'FeedFormatException: $message';
}

/// Parses RSS 2.0 podcast feeds with the iTunes, content and Podcasting 2.0
/// namespaces.
///
/// Lenient by design, because real feeds are messy:
/// - items without a playable `http(s)` enclosure are skipped;
/// - a missing `guid` falls back to the enclosure URL;
/// - repeated guids keep the first item;
/// - namespaces are matched by URI, or by their usual prefix when the feed
///   forgets to declare them;
/// - relative URLs are resolved against the feed URL;
/// - invalid optional values become null.
///
/// DTD entities are never expanded, so a feed cannot read local files.
class FeedParser {
  const FeedParser();

  /// Parses [xml], downloaded from [feedUrl].
  ///
  /// Throws [FeedFormatException] when [xml] is not an RSS feed.
  Podcast parse(String xml, {required Uri feedUrl}) {
    final XmlDocument document;
    try {
      document = XmlDocument.parse(
        xml.startsWith('\uFEFF') ? xml.substring(1) : xml,
      );
    } on XmlException catch (e) {
      throw FeedFormatException('not well-formed XML: ${e.message}');
    }

    final root = document.rootElement;
    if (root.name.local != 'rss') {
      throw FeedFormatException(
        'expected <rss>, found <${root.name.qualified}>',
      );
    }
    final channel = _child(root, _Ns.none, 'channel');
    if (channel == null) {
      throw const FeedFormatException('<rss> has no <channel>');
    }

    return _ChannelReader(feedUrl).read(channel);
  }
}

/// Longest `podcast:funding` text kept, in characters.
const _maxFundingText = 128;

class _ChannelReader {
  _ChannelReader(this.feedUrl);

  final Uri feedUrl;

  Podcast read(XmlElement channel) {
    final episodes = <Episode>[];
    final seenGuids = <String>{};
    for (final item in _children(channel, _Ns.none, 'item')) {
      final episode = _readItem(item);
      if (episode != null && seenGuids.add(episode.guid)) episodes.add(episode);
    }

    final funding = _readFunding(channel);
    return Podcast(
      feedUrl: feedUrl,
      title: _text(channel, _Ns.none, 'title') ?? feedUrl.host,
      author:
          _text(channel, _Ns.itunes, 'author') ??
          _text(channel, _Ns.none, 'managingEditor'),
      description:
          _text(channel, _Ns.none, 'description') ??
          _text(channel, _Ns.itunes, 'summary'),
      link: _url(_text(channel, _Ns.none, 'link')),
      imageUrl:
          _url(_child(channel, _Ns.itunes, 'image')?.getAttribute('href')) ??
          _url(_text(_child(channel, _Ns.none, 'image'), _Ns.none, 'url')),
      language: _text(channel, _Ns.none, 'language'),
      type: _text(channel, _Ns.itunes, 'type')?.toLowerCase() == 'serial'
          ? PodcastType.serial
          : PodcastType.episodic,
      fundingUrl: funding?.$1,
      fundingText: funding?.$2,
      episodes: episodes,
    );
  }

  /// The first `podcast:funding` of the channel with an absolute http(s) URL:
  /// its URL (validated, then kept as the feed wrote it: a parsed [Uri] would
  /// re-spell it, e.g. `%2f` as `%2F`) and its text (trimmed, cut at
  /// [_maxFundingText] characters).
  (String, String?)? _readFunding(XmlElement channel) {
    for (final element in _children(channel, _Ns.podcast, 'funding')) {
      final raw = _nonEmpty(element.getAttribute('url'));
      final url = raw == null ? null : Uri.tryParse(raw);
      if (url == null ||
          !(url.isScheme('http') || url.isScheme('https')) ||
          url.host.isEmpty) {
        continue;
      }
      final label = _nonEmpty(element.innerText);
      return (
        raw!,
        label == null
            ? null
            : String.fromCharCodes(label.runes.take(_maxFundingText)),
      );
    }
    return null;
  }

  Episode? _readItem(XmlElement item) {
    final enclosureElement = _child(item, _Ns.none, 'enclosure');
    final enclosureUrl = _url(enclosureElement?.getAttribute('url'));
    if (enclosureElement == null || enclosureUrl == null) return null;

    final podcastSeason = _child(item, _Ns.podcast, 'season');
    final podcastEpisode = _child(item, _Ns.podcast, 'episode');

    return Episode(
      guid: _text(item, _Ns.none, 'guid') ?? enclosureUrl.toString(),
      title:
          _text(item, _Ns.none, 'title') ??
          _text(item, _Ns.itunes, 'title') ??
          '',
      description:
          _text(item, _Ns.content, 'encoded') ??
          _text(item, _Ns.none, 'description') ??
          _text(item, _Ns.itunes, 'summary'),
      link: _url(_text(item, _Ns.none, 'link')),
      imageUrl: _url(_child(item, _Ns.itunes, 'image')?.getAttribute('href')),
      enclosure: Enclosure(
        url: enclosureUrl,
        lengthBytes: int.tryParse(
          enclosureElement.getAttribute('length')?.trim() ?? '',
        ),
        mimeType: _nonEmpty(enclosureElement.getAttribute('type')),
      ),
      publishedAt: _map(_text(item, _Ns.none, 'pubDate'), parseFeedDate),
      duration: _map(_text(item, _Ns.itunes, 'duration'), parseFeedDuration),
      season:
          _map(_nonEmpty(podcastSeason?.innerText), int.tryParse) ??
          _map(_text(item, _Ns.itunes, 'season'), int.tryParse),
      seasonName: _nonEmpty(podcastSeason?.getAttribute('name')),
      number:
          _map(_nonEmpty(podcastEpisode?.innerText), double.tryParse) ??
          _map(_text(item, _Ns.itunes, 'episode'), double.tryParse),
      numberDisplay: _nonEmpty(podcastEpisode?.getAttribute('display')),
      type: switch (_text(item, _Ns.itunes, 'episodeType')?.toLowerCase()) {
        'trailer' => EpisodeType.trailer,
        'bonus' => EpisodeType.bonus,
        _ => EpisodeType.full,
      },
      explicit: switch (_text(item, _Ns.itunes, 'explicit')?.toLowerCase()) {
        'yes' || 'true' || 'explicit' => true,
        'no' || 'false' || 'clean' => false,
        _ => null,
      },
      transcripts: [
        for (final element in _children(item, _Ns.podcast, 'transcript'))
          ?_readTranscript(element),
      ],
      chapters: _children(
        item,
        _Ns.podcast,
        'chapters',
      ).map(_readChapters).nonNulls.firstOrNull,
    );
  }

  TranscriptRef? _readTranscript(XmlElement element) {
    final url = _url(element.getAttribute('url'));
    final type = _nonEmpty(element.getAttribute('type'));
    if (url == null || type == null) return null;
    return TranscriptRef(
      url: url,
      mimeType: type,
      language: _nonEmpty(element.getAttribute('language')),
      rel: _nonEmpty(element.getAttribute('rel')),
    );
  }

  ChaptersRef? _readChapters(XmlElement element) {
    final url = _url(element.getAttribute('url'));
    final type = _nonEmpty(element.getAttribute('type'));
    if (url == null || type == null) return null;
    return ChaptersRef(url: url, mimeType: type);
  }

  /// Resolves [value] against the feed URL; only `http` and `https` pass.
  Uri? _url(String? value) {
    final text = _nonEmpty(value);
    if (text == null) return null;
    final parsed = Uri.tryParse(text);
    if (parsed == null) return null;
    final resolved = feedUrl.resolveUri(parsed);
    return resolved.isScheme('http') || resolved.isScheme('https')
        ? resolved
        : null;
  }
}

/// Namespaces we read, with the URIs feeds use for them in practice.
enum _Ns {
  none(null, {}),
  itunes('itunes', {'www.itunes.com/dtds/podcast-1.0.dtd'}),
  content('content', {'purl.org/rss/1.0/modules/content'}),
  podcast('podcast', {
    'podcastindex.org/namespace/1.0',
    'github.com/podcastindex-org/podcast-namespace/blob/main/docs/1.0.md',
  });

  const _Ns(this.prefix, this.uris);

  /// Usual prefix, accepted when the feed does not declare the namespace.
  final String? prefix;

  /// URIs without scheme or trailing slash, lower case.
  final Set<String> uris;

  bool matches(XmlName name) {
    final uri = name.namespaceUri;
    if (this == none) return uri == null && name.prefix == null;
    if (uri == null) return name.prefix == prefix;
    final normalized = uri
        .toLowerCase()
        .replaceFirst(RegExp(r'^https?://'), '')
        .replaceFirst(RegExp(r'/+$'), '');
    return uris.contains(normalized);
  }
}

Iterable<XmlElement> _children(XmlElement parent, _Ns ns, String local) =>
    parent.childElements.where(
      (e) => e.name.local == local && ns.matches(e.name),
    );

XmlElement? _child(XmlElement? parent, _Ns ns, String local) =>
    parent == null ? null : _children(parent, ns, local).firstOrNull;

String? _text(XmlElement? parent, _Ns ns, String local) =>
    _nonEmpty(_child(parent, ns, local)?.innerText);

String? _nonEmpty(String? value) {
  final trimmed = value?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

R? _map<R>(String? value, R? Function(String) parse) =>
    value == null ? null : parse(value);
