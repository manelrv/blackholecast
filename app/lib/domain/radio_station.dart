/// A live radio station (D52): what the player needs to play one.
///
/// Pure Dart. The fields are the server's station contract (`openapi.yaml`),
/// so the generated DTO maps one to one.
library;

import 'podcast.dart';

/// How long a live stream waits before each automatic reconnect, in order.
/// The number of entries is the bound: after the last wait fails too, the
/// player shows its error state (S4.6).
const liveReconnectDelays = [
  Duration(seconds: 1),
  Duration(seconds: 2),
  Duration(seconds: 4),
  Duration(seconds: 8),
  Duration(seconds: 15),
  Duration(seconds: 30),
];

/// A connection that plays this long counts as recovered: the next drop starts
/// again from the first of [liveReconnectDelays]. A stream that flaps faster
/// keeps using up the attempts.
const liveStableAfter = Duration(seconds: 30);

/// The longest now-playing title kept (characters): the text comes from the
/// stream, which nobody vouches for.
const liveTitleMaxLength = 200;

class RadioStation {
  const RadioStation({
    required this.id,
    required this.name,
    required this.streamUrl,
    this.homepage,
    this.favicon,
    this.countryCode,
    this.languages = const [],
    this.tags = const [],
    this.codec,
    this.bitrate,
    this.hls = false,
    this.curated = false,
  });

  /// The radio-browser `stationuuid`, or a `curated:` id.
  final String id;
  final String name;

  /// The stream or a `.pls` / `.m3u` playlist that names it.
  final String streamUrl;
  final String? homepage;
  final String? favicon;
  final String? countryCode;
  final List<String> languages;
  final List<String> tags;
  final String? codec;
  final int? bitrate;

  /// The stream is HLS (plays as HLS whatever its URL looks like).
  final bool hls;

  /// The station comes from the curated list rather than radio-browser.
  final bool curated;

  @override
  bool operator ==(Object other) =>
      other is RadioStation &&
      other.id == id &&
      other.name == name &&
      other.streamUrl == streamUrl &&
      other.homepage == homepage &&
      other.favicon == favicon &&
      other.countryCode == countryCode &&
      _sameList(other.languages, languages) &&
      _sameList(other.tags, tags) &&
      other.codec == codec &&
      other.bitrate == bitrate &&
      other.hls == hls &&
      other.curated == curated;

  @override
  int get hashCode => Object.hash(
    id,
    name,
    streamUrl,
    homepage,
    favicon,
    countryCode,
    Object.hashAll(languages),
    Object.hashAll(tags),
    codec,
    bitrate,
    hls,
    curated,
  );

  @override
  String toString() => 'RadioStation($id, $name)';
}

bool _sameList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// The podcast and episode a playing [station] stands for in
/// `PlaybackState`, so the code that shows what is loaded (the player, the
/// mini player, the system media item) works for a station too. They carry
/// the station's name and logo and nothing else: the feed URL has the
/// `radio` scheme, no duration, no chapters. `PlaybackState.station` is what
/// tells a live item apart.
(Podcast, Episode) liveItemOf(RadioStation station) {
  final favicon = Uri.tryParse(station.favicon ?? '');
  final image = favicon != null && favicon.hasScheme && favicon.hasAuthority
      ? favicon
      : null;
  return (
    Podcast(
      feedUrl: Uri(scheme: 'radio', pathSegments: [station.id]),
      title: station.name,
      imageUrl: image,
    ),
    Episode(
      guid: station.id,
      title: station.name,
      enclosure: Enclosure(url: Uri.tryParse(station.streamUrl) ?? Uri()),
      imageUrl: image,
    ),
  );
}

/// The system media id of a playing station (`MediaItem.id`): no URL, so no
/// token reaches the system.
String radioMediaId(String stationId) => 'radio:$stationId';

/// Whether [url] names a `.pls` or `.m3u` playlist rather than a stream
/// (`.m3u8` is HLS and plays as it is).
bool isPlaylistUrl(Uri url) {
  final path = url.path.toLowerCase();
  return path.endsWith('.pls') || path.endsWith('.m3u');
}

/// The first stream a playlist body names, resolved against [base]; null when
/// it names none. Reads PLS (`File1=...`) and M3U (the first line that is not
/// blank or a `#` comment). Only http and https streams count.
Uri? firstStreamOfPlaylist(String body, Uri base) {
  final lines = body.split(RegExp(r'\r\n|\r|\n')).map((l) => l.trim());
  final isPls = lines.any((l) => l.toLowerCase() == '[playlist]');
  for (final line in lines) {
    String? candidate;
    if (isPls) {
      final match = RegExp(
        r'^file\d+\s*=\s*(.+)$',
        caseSensitive: false,
      ).firstMatch(line);
      candidate = match?.group(1)?.trim();
    } else if (line.isNotEmpty && !line.startsWith('#')) {
      candidate = line;
    }
    if (candidate == null) continue;
    final uri = Uri.tryParse(candidate);
    if (uri == null) continue;
    final resolved = base.resolveUri(uri);
    if (resolved.scheme == 'http' || resolved.scheme == 'https') {
      return resolved;
    }
  }
  return null;
}
