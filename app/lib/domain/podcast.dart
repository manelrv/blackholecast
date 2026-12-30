/// Core podcast entities, as read from a feed.
///
/// Pure Dart: no Flutter, I/O or storage concerns.
library;

/// How a podcast intends its episodes to be listened to.
enum PodcastType {
  /// Independent episodes; newest first.
  episodic,

  /// Episodes meant to be heard in order; oldest first by season and number.
  serial,
}

/// Episodes kept per podcast when its feed is too large to read whole (D43).
const defaultEpisodeCap = 1000;

/// How many more episodes "Load more" keeps for a capped podcast (D43).
const episodeCapStep = 1000;

/// `first_seen_at` of an episode that "Load more" brought back (D43): an older
/// episode the feed always had, never new. Both the auto-download (which
/// looks at `first_seen_at`) and the New episodes list (see
/// [Episode.loadedBack]) leave it out.
final loadedBackSeenAt = DateTime.utc(1970);

/// Kind of episode, as declared by the feed.
enum EpisodeType { full, trailer, bonus }

class Podcast {
  const Podcast({
    required this.feedUrl,
    required this.title,
    this.author,
    this.description,
    this.link,
    this.imageUrl,
    this.language,
    this.type = PodcastType.episodic,
    this.fundingUrl,
    this.fundingText,
    this.podroll = const [],
    this.people = const [],
    this.categories = const [],
    this.addedAt,
    this.episodes = const [],
    this.totalEpisodes,
    this.episodeCap,
    this.partial = false,
  });

  /// Feed URL the podcast was read from. Sync key for subscriptions.
  final Uri feedUrl;
  final String title;
  final String? author;
  final String? description;

  /// Website of the podcast.
  final Uri? link;
  final Uri? imageUrl;

  /// Language code as written in the feed, e.g. `en-us`.
  final String? language;
  final PodcastType type;

  /// The creator's support link (`podcast:funding` of the channel, D23): an
  /// absolute http(s) URL and its text (at most 128 characters), null when
  /// the feed has none.
  final String? fundingUrl;
  final String? fundingText;

  /// The shows the creator recommends (`podcast:podroll` of the channel), in
  /// feed order. Empty when the feed has none.
  final List<PodrollItem> podroll;

  /// The people of the show (`podcast:person` of the channel), in feed order.
  final List<Person> people;

  /// The category names of the feed (`itunes:category`, nested ones after
  /// their parent), at most ten, without repeats; empty when it has none.
  final List<String> categories;

  /// When the user subscribed, as stored; null when unknown (a podcast read
  /// from a feed and not yet stored).
  final DateTime? addedAt;

  /// Episodes in feed order.
  final List<Episode> episodes;

  /// How many episodes the feed has, set only when [episodes] holds just the
  /// [episodeCap] newest of them (a feed too large to read whole, D43); null
  /// when every episode is kept.
  final int? totalEpisodes;

  /// How many of the newest episodes are kept; set exactly when
  /// [totalEpisodes] is.
  final int? episodeCap;

  /// [episodes] is only what Home shows (see
  /// `PodcastRepository.watchHomePodcasts`), not the stored list. Such a
  /// podcast is never a stand-in for the stored one: a screen or action that
  /// needs every episode (the podcast screen, bulk actions, selection) must
  /// resolve the stored podcast from `subscriptionsProvider` first.
  final bool partial;

  /// This podcast marked [partial].
  Podcast asPartial() => Podcast(
    feedUrl: feedUrl,
    title: title,
    author: author,
    description: description,
    link: link,
    imageUrl: imageUrl,
    language: language,
    type: type,
    fundingUrl: fundingUrl,
    fundingText: fundingText,
    podroll: podroll,
    people: people,
    categories: categories,
    addedAt: addedAt,
    episodes: episodes,
    totalEpisodes: totalEpisodes,
    episodeCap: episodeCap,
    partial: true,
  );
}

class Episode {
  const Episode({
    required this.guid,
    required this.title,
    required this.enclosure,
    this.description,
    this.link,
    this.imageUrl,
    this.publishedAt,
    this.duration,
    this.season,
    this.seasonName,
    this.number,
    this.numberDisplay,
    this.type = EpisodeType.full,
    this.explicit,
    this.transcripts = const [],
    this.chapters,
    this.people = const [],
    this.soundbites = const [],
    this.firstSeenAt,
  });

  /// Identifier unique within its feed. With the feed URL, the sync key
  /// for episode state.
  final String guid;
  final String title;
  final String? description;
  final Uri? link;
  final Uri? imageUrl;
  final Enclosure enclosure;

  /// Publication time in UTC.
  final DateTime? publishedAt;
  final Duration? duration;

  final int? season;

  /// Season name from `podcast:season`, e.g. "Volume One".
  final String? seasonName;

  /// Episode number; `podcast:episode` allows decimals.
  final double? number;

  /// Label from `podcast:episode display`, shown instead of [number].
  final String? numberDisplay;
  final EpisodeType type;
  final bool? explicit;

  final List<TranscriptRef> transcripts;
  final ChaptersRef? chapters;

  /// The people of this episode (`podcast:person` of the item), in feed order.
  final List<Person> people;

  /// The highlight clips of the episode (`podcast:soundbite`), in feed order.
  final List<Soundbite> soundbites;

  /// When the app first stored the episode; null for one just read from a
  /// feed.
  final DateTime? firstSeenAt;

  /// Brought back by "Load more": old, so never new (see [loadedBackSeenAt]).
  bool get loadedBack => firstSeenAt == loadedBackSeenAt;
}

/// A show the creator recommends: a `podcast:remoteItem` of the channel's
/// `podcast:podroll`. At least one of [feedGuid] and [feedUrl] is set. An item
/// with only a GUID cannot be opened without a directory lookup.
class PodrollItem {
  const PodrollItem({this.feedGuid, this.feedUrl, this.title, this.medium});

  final String? feedGuid;

  /// Always http or https.
  final Uri? feedUrl;
  final String? title;

  /// As written (`podcast`, `music`...); null when the feed does not say.
  final String? medium;
}

/// A person of a podcast or an episode (`podcast:person`).
class Person {
  const Person({
    required this.name,
    this.role = 'host',
    this.group = 'cast',
    this.imageUrl,
    this.href,
  });

  final String name;

  /// Lower case, as the feed wrote it (`host`, `guest`, `co-host`...).
  final String role;

  /// Lower case; `cast` unless the feed says otherwise.
  final String group;
  final Uri? imageUrl;

  /// The person's own page, as the feed gives it (always http or https).
  final Uri? href;

  @override
  bool operator ==(Object other) =>
      other is Person &&
      other.name == name &&
      other.role == role &&
      other.group == group &&
      other.imageUrl == imageUrl &&
      other.href == href;

  @override
  int get hashCode => Object.hash(name, role, group, imageUrl, href);
}

/// A highlight clip of an episode (`podcast:soundbite`): [duration] of the
/// episode's own audio from [start]. Never longer than [maxSoundbite].
class Soundbite {
  const Soundbite({required this.start, required this.duration, this.title});

  final Duration start;
  final Duration duration;
  final String? title;
}

/// The longest soundbite kept (the Podcasting 2.0 guidance is 30 to 120 s).
const maxSoundbite = Duration(seconds: 120);

/// The media file of an episode.
class Enclosure {
  const Enclosure({required this.url, this.lengthBytes, this.mimeType});

  final Uri url;
  final int? lengthBytes;
  final String? mimeType;
}

/// A transcript file declared with `podcast:transcript`. Not downloaded yet.
class TranscriptRef {
  const TranscriptRef({
    required this.url,
    required this.mimeType,
    this.language,
    this.rel,
  });

  final Uri url;

  /// e.g. `text/vtt`, `application/x-subrip`, `application/json`.
  final String mimeType;
  final String? language;

  /// `captions` when the file is timed captions.
  final String? rel;
}

/// A chapters file declared with `podcast:chapters`. Not downloaded yet.
class ChaptersRef {
  const ChaptersRef({required this.url, required this.mimeType});

  final Uri url;
  final String mimeType;
}
