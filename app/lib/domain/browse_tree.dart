/// The browse tree of the car (Android Auto, S2): what the media browser
/// shows and how an id maps back to an episode.
///
/// Pure Dart, no platform types: `data/player/browse_media_items.dart` turns a
/// [BrowseItem] into the system's media item.
///
/// ```
/// root
/// ├─ tab:library        subscribed podcasts; with radio on, the "Emisoras"
/// │   │                 folder first (D52, S5.2)
/// │   ├─ radios:all     every favourite station, then the Destacadas node
/// │   │   ├─ radio:<id>       a station; plays (live)
/// │   │   └─ radios:featured  the featured stations of the country
/// │   └─ podcast:<key>  its newest 50 episodes, unplayed first
/// ├─ tab:continue       started episodes (continue listening)
/// ├─ tab:up_next        the playing episode, then the queue
/// └─ tab:lists          smart lists
///     └─ list:<id>      the episodes of the list
/// ```
///
/// A node never has more than [browseNodeLimit] items (the car refuses long
/// lists while driving).
///
/// Ids are internal: `podcast:<key>` where the key is a hash of the
/// normalized feed URL ([browseFeedKey]), and
/// `episode:<feed key>:<guid key>`, the guid key being a hash of the feed key
/// and the guid ([browseGuidKey]). A feed URL can carry a login or a token and
/// a guid can be a URL with one, so neither appears in an id (ids are shown
/// to, and logged by, the car and the system). An id is never decoded: it is
/// looked up among the episodes the library, the queue or the player hold.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'continue_listening.dart';
import 'episode_list.dart' show displayEpisodeTitle;
import 'episode_order.dart';
import 'episode_state_repository.dart';
import 'podcast.dart';
import 'podcast_repository.dart' show normalizeFeedUrl;
import 'radio_station.dart';
import 'queue_repository.dart';
import 'smart_list.dart';

/// The id of the browse root (audio_service's `AudioService.browsableRootId`).
const browseRootId = 'root';

/// The most items a node returns.
const browseNodeLimit = 100;

/// The id of the "Emisoras" folder, the first row of the Library tab with radio
/// on (S5.2): every favourite station, then Destacadas. The podcasts keep
/// [browseNodeLimit] - 1 places.
const browseAllStationsId = 'radios:all';

/// The id of the Destacadas node (featured stations).
const browseFeaturedId = 'radios:featured';

/// The most episodes a podcast node lists.
const browsePodcastEpisodeLimit = 50;

/// `android.media.extra.PLAYBACK_STATUS` values: how far the listener is.
const browseNotPlayed = 0;
const browsePartiallyPlayed = 1;
const browseCompleted = 2;

/// The four tabs of the root, in the order the car shows them (S5.3).
enum BrowseTab {
  library('library'),
  continueListening('continue'),
  upNext('up_next'),
  lists('lists');

  const BrowseTab(this.token);

  /// The part of the id after `tab:`.
  final String token;
}

/// The texts the tree shows, already in the listener's language.
class BrowseStrings {
  const BrowseStrings({
    required this.upNext,
    required this.continueListening,
    required this.library,
    required this.lists,
    required this.episodeCount,
    this.emptyTitles = const {},
    this.live = 'Live',
    this.stations = 'Stations',
    this.featured = 'Featured',
    this.episodeDate,
  });

  final String upNext;
  final String continueListening;
  final String library;
  final String lists;

  /// "3 episodes" (an ICU plural).
  final String Function(int count) episodeCount;

  /// What an empty tab says on a car screen (CarPlay); a missing tab has no
  /// text. Android Auto does not use it.
  final Map<BrowseTab, String> emptyTitles;

  /// What a station with no title of its own says it is doing: "Live".
  final String live;

  /// The Emisoras folder and the Destacadas node.
  final String stations;
  final String featured;

  /// An episode's release date as the app writes it elsewhere ("Jan 3,
  /// 2026"), for the Android Auto row subtitle; none, no date label.
  final String Function(DateTime date)? episodeDate;
}

/// A smart list with its evaluated episodes, in list order.
class BrowseList {
  const BrowseList(this.list, this.episodes);

  final SmartList list;
  final List<SmartListEpisode> episodes;
}

/// Everything the tree is built from.
class BrowseData {
  const BrowseData({
    this.subscriptions = const [],
    this.queue = const [],
    this.started = const [],
    this.states = const {},
    this.smartLists = const [],
    this.nowPlaying,
    this.radio = false,
    this.stations = const [],
    this.featured = const [],
    this.playingStation,
    this.liveTitle,
    this.lastStation,
  });

  /// Subscribed podcasts with their episodes.
  final List<Podcast> subscriptions;

  /// The Up Next queue, first to play first.
  final List<QueueEntry> queue;

  /// Started episodes, most recently played first (see [continueListening]).
  final List<StartedEpisode> started;

  /// Listening state by episode, with the archive flag.
  final Map<EpisodeRef, EpisodeState> states;
  final List<BrowseList> smartLists;

  /// The loaded episode, if any.
  final (Podcast, Episode)? nowPlaying;

  /// Radio is on (D52): the Library tab starts with the Emisoras folder
  /// (S5.2). Off, the tab is the podcasts alone, as before radio.
  final bool radio;

  /// The favourite stations in the user's order, and the featured ones of the
  /// country (empty until asked for).
  final List<RadioStation> stations;
  final List<RadioStation> featured;

  /// The station that plays now and the title its stream sends, if any.
  final RadioStation? playingStation;
  final String? liveTitle;

  /// The station that played last (D49, S4.8), when a station was the last
  /// item played; it need not be a favourite.
  final RadioStation? lastStation;

  /// This data with [lastStation] set.
  BrowseData withLastStation(RadioStation? lastStation) => BrowseData(
    subscriptions: subscriptions,
    queue: queue,
    started: started,
    states: states,
    smartLists: smartLists,
    nowPlaying: nowPlaying,
    radio: radio,
    stations: stations,
    featured: featured,
    playingStation: playingStation,
    liveTitle: liveTitle,
    lastStation: lastStation,
  );

  /// This data with [nowPlaying] set.
  BrowseData withNowPlaying((Podcast, Episode)? nowPlaying) => BrowseData(
    subscriptions: subscriptions,
    queue: queue,
    started: started,
    states: states,
    smartLists: smartLists,
    nowPlaying: nowPlaying,
    radio: radio,
    stations: stations,
    featured: featured,
    playingStation: playingStation,
    liveTitle: liveTitle,
    lastStation: lastStation,
  );

  /// This data with radio on.
  BrowseData withRadio({
    required List<RadioStation> stations,
    List<RadioStation> featured = const [],
    RadioStation? playing,
    String? liveTitle,
  }) => BrowseData(
    subscriptions: subscriptions,
    queue: queue,
    started: started,
    states: states,
    smartLists: smartLists,
    nowPlaying: nowPlaying,
    radio: true,
    stations: stations,
    featured: featured,
    playingStation: playing,
    liveTitle: liveTitle,
    lastStation: lastStation,
  );
}

/// One entry of a node.
class BrowseItem {
  const BrowseItem({
    required this.id,
    required this.title,
    this.subtitle,
    this.podcastTitle,
    this.dateLabel,
    required this.playable,
    this.artUri,
    this.duration,
    this.playbackStatus,
    this.completion,
  });

  final String id;
  final String title;
  final String? subtitle;

  /// The podcast of an episode.
  final String? podcastTitle;

  /// The release date of an episode, formatted; null without a date.
  final String? dateLabel;

  /// An episode (plays) as opposed to a node (opens).
  final bool playable;

  /// An http(s) URL the car can load; see [browseArtUri].
  final Uri? artUri;
  final Duration? duration;

  /// [browseNotPlayed], [browsePartiallyPlayed] or [browseCompleted]; only
  /// for episodes.
  final int? playbackStatus;

  /// 0 to 1 once started and the length is known; 1 when completed.
  final double? completion;
}

/// What a media id points at.
sealed class BrowseRef {
  const BrowseRef();
}

class BrowseRootRef extends BrowseRef {
  const BrowseRootRef();
}

class BrowseTabRef extends BrowseRef {
  const BrowseTabRef(this.tab);

  final BrowseTab tab;
}

class BrowsePodcastRef extends BrowseRef {
  const BrowsePodcastRef(this.feedKey);

  final String feedKey;
}

class BrowseListRef extends BrowseRef {
  const BrowseListRef(this.listId);

  final String listId;
}

class BrowseStationRef extends BrowseRef {
  const BrowseStationRef(this.stationId);

  final String stationId;
}

class BrowseAllStationsRef extends BrowseRef {
  const BrowseAllStationsRef();
}

class BrowseFeaturedRef extends BrowseRef {
  const BrowseFeaturedRef();
}

class BrowseEpisodeRef extends BrowseRef {
  const BrowseEpisodeRef(this.feedKey, this.guidKey);

  final String feedKey;
  final String guidKey;
}

String _hex12(String text) => sha256
    .convert(utf8.encode(text))
    .bytes
    .take(12)
    .map((b) => b.toRadixString(16).padLeft(2, '0'))
    .join();

/// A stable, opaque key of a feed: the first 12 bytes of the SHA-256 of the
/// normalized feed URL without login (`normalizeFeedUrl` drops it), in hex.
String browseFeedKey(Uri feedUrl) =>
    _hex12(normalizeFeedUrl(feedUrl).toString());

/// A stable, opaque key of an episode within a feed: the first 12 bytes (96
/// bits, so a collision among the episodes of one feed is not a practical
/// concern) of the SHA-256 of the feed key and the guid, in hex.
String browseGuidKey(String feedKey, String guid) => _hex12('$feedKey\n$guid');

String browsePodcastId(Uri feedUrl) => 'podcast:${browseFeedKey(feedUrl)}';

String browseListId(String listId) => 'list:${Uri.encodeComponent(listId)}';

String browseTabId(BrowseTab tab) => 'tab:${tab.token}';

/// The id of an episode: two hashes, nothing of the guid (it may be a URL
/// with a token).
String browseEpisodeId(Uri feedUrl, String guid) {
  final feedKey = browseFeedKey(feedUrl);
  return 'episode:$feedKey:${browseGuidKey(feedKey, guid)}';
}

final _key = RegExp(r'^[0-9a-f]{24}$');

/// What [id] points at; null when it is not one of ours (an old id, a URL, a
/// malformed escape).
BrowseRef? parseBrowseId(String id) {
  if (id == browseRootId) return const BrowseRootRef();
  final colon = id.indexOf(':');
  if (colon < 0) return null;
  final kind = id.substring(0, colon);
  final rest = id.substring(colon + 1);
  try {
    switch (kind) {
      case 'tab':
        for (final t in BrowseTab.values) {
          if (t.token == rest) return BrowseTabRef(t);
        }
        return null;
      case 'podcast':
        return _key.hasMatch(rest) ? BrowsePodcastRef(rest) : null;
      case 'radio':
        return rest.isEmpty ? null : BrowseStationRef(rest);
      case 'radios':
        return switch (rest) {
          'featured' => const BrowseFeaturedRef(),
          'all' => const BrowseAllStationsRef(),
          _ => null,
        };
      case 'list':
        return rest.isEmpty ? null : BrowseListRef(Uri.decodeComponent(rest));
      case 'episode':
        final split = rest.indexOf(':');
        if (split < 0) return null;
        final key = rest.substring(0, split);
        final guidKey = rest.substring(split + 1);
        if (!_key.hasMatch(key) || !_key.hasMatch(guidKey)) return null;
        return BrowseEpisodeRef(key, guidKey);
    }
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
  return null;
}

/// Query parameter names that carry a secret or sign a URL (tokens, keys,
/// logins, presigned S3, CloudFront and Google Cloud Storage URLs), compared
/// ignoring case: a name that is one of [secretQueryNames], holds one of
/// [secretQueryWords] as a word (`api_key`, `client-secret`), or starts with
/// one of [secretQueryPrefixes].
const secretQueryNames = {
  'token',
  'key',
  'auth',
  'secret',
  'sig',
  'signature',
  'password',
  'pass',
  'user',
  'uid',
  'id_token',
  'awsaccesskeyid',
  'key-pair-id',
  'policy',
  'googleaccessid',
};
const secretQueryWords = {
  'token',
  'key',
  'auth',
  'secret',
  'sig',
  'signature',
  'password',
  'pass',
};
const secretQueryPrefixes = ['x-amz-', 'x-goog-'];

/// Whether the query parameter [name] looks like a secret or a signature.
bool isSecretQueryName(String name) {
  final lower = name.toLowerCase();
  if (secretQueryNames.contains(lower)) return true;
  if (secretQueryPrefixes.any(lower.startsWith)) return true;
  return lower.split(RegExp(r'[^a-z0-9]+')).any(secretQueryWords.contains);
}

/// [url] if the car can load it: an http(s) URL with a host, no login and no
/// secret-like or presigned query parameter. `file://` is never loadable by
/// the car (another process), and a URL with user info or a token is dropped
/// rather than handed to it (the car and the system may log it).
Uri? browseArtUri(Uri? url) {
  if (url == null) return null;
  final scheme = url.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  if (url.host.isEmpty || url.userInfo.isNotEmpty) return null;
  if (url.hasQuery) {
    for (final part in url.query.split('&')) {
      final name = part.split('=').first;
      String decoded;
      try {
        decoded = Uri.decodeQueryComponent(name);
      } on ArgumentError {
        decoded = name;
      }
      if (isSecretQueryName(decoded)) return null;
    }
  }
  return url;
}

/// The tree for one snapshot of [data].
class BrowseTree {
  BrowseTree(this.data, this.strings)
    : _byKey = {
        for (final p in data.subscriptions) browseFeedKey(p.feedUrl): p,
      };

  final BrowseData data;
  final BrowseStrings strings;
  final Map<String, Podcast> _byKey;

  EpisodeState _state(Podcast p, Episode e) =>
      data.states[EpisodeRef(p.feedUrl, e.guid)] ?? const EpisodeState();

  BrowseItem _episode(Podcast p, Episode e, [EpisodeState? override]) {
    final state = override ?? _state(p, e);
    final duration = e.duration;
    final published = e.publishedAt;
    final formatDate = strings.episodeDate;
    final started = !state.played && state.position > Duration.zero;
    double? completion;
    if (state.played) {
      completion = 1.0;
    } else if (started && duration != null && duration > Duration.zero) {
      completion = (state.position.inMilliseconds / duration.inMilliseconds)
          .clamp(0.0, 1.0);
    }
    return BrowseItem(
      id: browseEpisodeId(p.feedUrl, e.guid),
      title: displayEpisodeTitle(p.title, e.title),
      subtitle: p.title,
      podcastTitle: p.title,
      dateLabel: published == null || formatDate == null
          ? null
          : formatDate(published),
      playable: true,
      artUri: browseArtUri(e.imageUrl ?? p.imageUrl),
      duration: duration,
      playbackStatus: state.played
          ? browseCompleted
          : started
          ? browsePartiallyPlayed
          : browseNotPlayed,
      completion: completion,
    );
  }

  BrowseItem _podcast(Podcast p) => BrowseItem(
    id: browsePodcastId(p.feedUrl),
    title: p.title,
    subtitle: strings.episodeCount(p.episodes.length),
    playable: false,
    artUri: browseArtUri(p.imageUrl),
  );

  BrowseItem _tab(BrowseTab tab) => BrowseItem(
    id: browseTabId(tab),
    title: switch (tab) {
      BrowseTab.upNext => strings.upNext,
      BrowseTab.continueListening => strings.continueListening,
      BrowseTab.library => strings.library,
      BrowseTab.lists => strings.lists,
    },
    playable: false,
  );

  /// A station: plays; says "En directo" or, for the playing one, the title
  /// its stream sends.
  BrowseItem _station(RadioStation s) {
    final playing = data.playingStation?.id == s.id;
    final favicon = Uri.tryParse(s.favicon ?? '');
    return BrowseItem(
      id: radioMediaId(s.id),
      title: s.name,
      subtitle: playing ? (data.liveTitle ?? strings.live) : strings.live,
      playable: true,
      artUri: browseArtUri(favicon),
    );
  }

  BrowseItem _allStationsNode() => BrowseItem(
    id: browseAllStationsId,
    title: strings.stations,
    playable: false,
  );

  BrowseItem _featuredNode() => BrowseItem(
    id: browseFeaturedId,
    title: strings.featured,
    playable: false,
  );

  /// The station with [id]: a favourite, a featured one or the playing one.
  RadioStation? station(String id) {
    final ref = parseBrowseId(id);
    if (!data.radio || ref is! BrowseStationRef) return null;
    for (final s in [
      ...data.stations,
      ...data.featured,
      ?data.playingStation,
      ?data.lastStation,
    ]) {
      if (s.id == ref.stationId) return s;
    }
    return null;
  }

  /// The one item the recent root offers (Android's playback resumption,
  /// I58): what played last, as D49's open-ready-to-resume does. A station
  /// that plays, else the loaded episode, else the station recorded as the
  /// last item played, else the first Continue listening episode (which holds
  /// no finished or archived one). Null when nothing was ever played.
  BrowseItem? recent() {
    final playing = data.playingStation;
    if (data.radio && playing != null) return _station(playing);
    final now = data.nowPlaying;
    if (now != null) return _episode(now.$1, now.$2);
    final last = data.lastStation;
    if (data.radio && last != null) return _station(last);
    return children(browseTabId(BrowseTab.continueListening))?.firstOrNull;
  }

  /// Where [episode] of [podcast] was left: its saved state, else the started
  /// list; zero for a finished or never started one.
  Duration savedPosition(Podcast podcast, Episode episode) {
    final ref = EpisodeRef(podcast.feedUrl, episode.guid);
    final state = data.states[ref];
    if (state != null) return state.played ? Duration.zero : state.position;
    for (final s in data.started) {
      if (s.ref == ref) return s.position;
    }
    return Duration.zero;
  }

  BrowseItem _list(BrowseList l) => BrowseItem(
    id: browseListId(l.list.id),
    title: l.list.name,
    subtitle: strings.episodeCount(l.episodes.length),
    playable: false,
  );

  /// The newest [browsePodcastEpisodeLimit] episodes of [p], not archived,
  /// the unplayed ones first (each group newest first).
  List<Episode> _podcastEpisodes(Podcast p) {
    final listed = [
      for (final e in sortEpisodes(p.episodes, PodcastType.episodic))
        if (!_state(p, e).archived) e,
    ];
    final unplayed = [
      for (final e in listed)
        if (!_state(p, e).played) e,
    ];
    final played = [
      for (final e in listed)
        if (_state(p, e).played) e,
    ];
    return [...unplayed, ...played].take(browsePodcastEpisodeLimit).toList();
  }

  List<Podcast> get _library {
    final sorted = [...data.subscriptions]
      ..sort((a, b) {
        final byTitle = a.title.toLowerCase().compareTo(b.title.toLowerCase());
        return byTitle != 0
            ? byTitle
            : a.feedUrl.toString().compareTo(b.feedUrl.toString());
      });
    return sorted;
  }

  List<BrowseList> get _lists {
    final valid =
        [
          for (final l in data.smartLists)
            if (!l.list.removed) l,
        ]..sort((a, b) {
          final byName = a.list.name.toLowerCase().compareTo(
            b.list.name.toLowerCase(),
          );
          return byName != 0 ? byName : a.list.id.compareTo(b.list.id);
        });
    return valid;
  }

  /// The (podcast, episode) pairs of the Up Next node: the loaded episode
  /// first, then the queue without it.
  List<(Podcast, Episode)> get _upNext {
    final now = data.nowPlaying;
    bool isNow(Podcast p, Episode e) =>
        now != null &&
        now.$2.guid == e.guid &&
        browseFeedKey(now.$1.feedUrl) == browseFeedKey(p.feedUrl);
    return [
      ?now,
      for (final q in data.queue)
        if (!isNow(q.podcast, q.episode)) (q.podcast, q.episode),
    ];
  }

  /// The items of the node [parentId]; null when there is no such node.
  List<BrowseItem>? children(String parentId) {
    final ref = parseBrowseId(parentId);
    final List<BrowseItem>? items = switch (ref) {
      BrowseRootRef() => [for (final t in BrowseTab.values) _tab(t)],
      BrowseTabRef(:final tab) => switch (tab) {
        BrowseTab.upNext => [for (final (p, e) in _upNext) _episode(p, e)],
        BrowseTab.continueListening => [
          for (final c in continueListening(data.started, data.subscriptions))
            _episode(
              c.podcast,
              c.episode,
              data.states[EpisodeRef(c.podcast.feedUrl, c.episode.guid)] ??
                  EpisodeState(position: c.position),
            ),
        ],
        BrowseTab.library => [
          if (data.radio) _allStationsNode(),
          for (final p in _library) _podcast(p),
        ],
        BrowseTab.lists => [for (final l in _lists) _list(l)],
      },
      BrowsePodcastRef(:final feedKey) => switch (_byKey[feedKey]) {
        final p? => [for (final e in _podcastEpisodes(p)) _episode(p, e)],
        null => null,
      },
      BrowseListRef(:final listId) => _listItems(listId),
      BrowseAllStationsRef() when data.radio => [
        for (final s in data.stations.take(browseNodeLimit - 1)) _station(s),
        _featuredNode(),
      ],
      BrowseFeaturedRef() when data.radio => [
        for (final s in data.featured) _station(s),
      ],
      BrowseAllStationsRef() ||
      BrowseFeaturedRef() ||
      BrowseStationRef() => null,
      BrowseEpisodeRef() || null => null,
    };
    return items?.take(browseNodeLimit).toList();
  }

  List<BrowseItem>? _listItems(String listId) {
    for (final l in _lists) {
      if (l.list.id == listId) {
        return [
          for (final e in l.episodes) _episode(_stored(e.podcast), e.episode),
        ];
      }
    }
    return null;
  }

  Podcast _stored(Podcast p) => _byKey[browseFeedKey(p.feedUrl)] ?? p;

  /// The item with [id] (a tab, podcast, list or episode); null when unknown
  /// and for the root.
  BrowseItem? item(String id) {
    switch (parseBrowseId(id)) {
      case BrowseRootRef():
        return null;
      case BrowseTabRef(:final tab):
        return _tab(tab);
      case BrowsePodcastRef(:final feedKey):
        final p = _byKey[feedKey];
        return p == null ? null : _podcast(p);
      case BrowseListRef(:final listId):
        for (final l in _lists) {
          if (l.list.id == listId) return _list(l);
        }
        return null;
      case BrowseAllStationsRef():
        return data.radio ? _allStationsNode() : null;
      case BrowseFeaturedRef():
        return data.radio ? _featuredNode() : null;
      case BrowseStationRef():
        final s = station(id);
        return s == null ? null : _station(s);
      case BrowseEpisodeRef():
        final found = resolve(id);
        return found == null ? null : _episode(found.$1, found.$2);
      case null:
        return null;
    }
  }

  /// The podcast and episode an episode id points at: from the subscriptions,
  /// else the queue or the loaded episode (an episode of a podcast that was
  /// unsubscribed can still be queued). Null for any other id or an unknown
  /// episode.
  (Podcast, Episode)? resolve(String id) {
    final ref = parseBrowseId(id);
    if (ref is! BrowseEpisodeRef) return null;
    final podcast = _byKey[ref.feedKey];
    if (podcast != null) {
      for (final e in podcast.episodes) {
        if (browseGuidKey(ref.feedKey, e.guid) == ref.guidKey) {
          return (podcast, e);
        }
      }
    }
    for (final (p, e) in _upNext) {
      if (browseFeedKey(p.feedUrl) == ref.feedKey &&
          browseGuidKey(ref.feedKey, e.guid) == ref.guidKey) {
        return (_stored(p), e);
      }
    }
    return null;
  }

  /// The first episode of a node that plays when the node itself is chosen
  /// (a voice command for a podcast, a list): its first listed episode.
  (Podcast, Episode)? firstOf(String nodeId) {
    final first = children(nodeId)?.where((i) => i.playable).firstOrNull;
    return first == null ? null : resolve(first.id);
  }

  List<(int, BrowseItem)> _matches(String query) {
    final words = foldForMatching(query).split(RegExp(r'\s+'))
      ..removeWhere((w) => w.isEmpty);
    if (words.isEmpty) return const [];
    final whole = words.join(' ');
    int score(String title) {
      final folded = foldForMatching(title).split(RegExp(r'\s+')).join(' ');
      if (!words.every(folded.contains)) return 0;
      if (folded == whole) return 3;
      if (folded.startsWith(whole)) return 2;
      return 1;
    }

    final podcasts = <(int, BrowseItem)>[];
    final episodes = <(int, DateTime, BrowseItem)>[];
    for (final p in _library) {
      final s = score(p.title);
      if (s > 0) podcasts.add((s, _podcast(p)));
      for (final e in p.episodes) {
        final es = score(displayEpisodeTitle(p.title, e.title));
        if (es > 0) {
          episodes.add((
            es,
            e.publishedAt ??
                DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
            _episode(p, e),
          ));
        }
      }
    }
    // Best score first; a podcast before an episode of the same score; the
    // newest episode first.
    podcasts.sort((a, b) => b.$1.compareTo(a.$1));
    episodes.sort((a, b) {
      final byScore = b.$1.compareTo(a.$1);
      return byScore != 0 ? byScore : b.$2.compareTo(a.$2);
    });
    final merged = <(int, BrowseItem)>[];
    var pi = 0;
    var ei = 0;
    while (pi < podcasts.length || ei < episodes.length) {
      final takePodcast =
          pi < podcasts.length &&
          (ei >= episodes.length || podcasts[pi].$1 >= episodes[ei].$1);
      if (takePodcast) {
        merged.add(podcasts[pi++]);
      } else {
        merged.add((episodes[ei].$1, episodes[ei].$3));
        ei++;
      }
    }
    return merged;
  }

  /// Subscribed podcasts and episodes whose title holds every word of
  /// [query] (case and accents ignored), best first, at most
  /// [browseNodeLimit]. Local only; a blank query matches nothing.
  List<BrowseItem> search(String query) => [
    for (final (_, item) in _matches(query).take(browseNodeLimit)) item,
  ];

  /// What a voice request plays: the best match (an exact title, then one that
  /// starts with the words, then any; a podcast before an episode; the newest
  /// episode first). A podcast plays its first listed episode ([firstOf]).
  /// Null when nothing matches.
  (Podcast, Episode)? bestMatch(String query) {
    final matches = _matches(query);
    if (matches.isEmpty) return null;
    final best = matches.first.$2;
    return best.playable ? resolve(best.id) : firstOf(best.id);
  }
}
