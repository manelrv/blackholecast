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
    this.addedAt,
    this.episodes = const [],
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

  /// When the user subscribed, as stored; null when unknown (a podcast read
  /// from a feed and not yet stored).
  final DateTime? addedAt;

  /// Episodes in feed order.
  final List<Episode> episodes;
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
}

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
