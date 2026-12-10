import 'dart:convert';

import 'package:drift/drift.dart' show Value;

import '../../domain/podcast.dart';
import 'app_database.dart';

/// Domain objects from database rows, shared by the repositories.

Podcast podcastFromRow(PodcastRow r, List<Episode> episodes) => Podcast(
  feedUrl: Uri.parse(r.feedUrl),
  title: r.title,
  author: r.author,
  description: r.description,
  link: uriOrNull(r.link),
  imageUrl: uriOrNull(r.imageUrl),
  language: r.language,
  type: PodcastType.values.asNameMap()[r.type] ?? PodcastType.episodic,
  fundingUrl: r.fundingUrl,
  fundingText: r.fundingText,
  addedAt: r.addedAt,
  episodes: episodes,
  totalEpisodes: r.feedEpisodeCount,
  episodeCap: r.feedEpisodeCount == null
      ? null
      : r.episodeCap ?? defaultEpisodeCap,
);

/// The URI in [value], null when absent.
Uri? uriOrNull(String? value) => value == null ? null : Uri.parse(value);

Episode episodeFromRow(EpisodeRow r) {
  final transcripts = (jsonDecode(r.transcripts) as List).cast<Map>();
  final chaptersUrl = r.chaptersUrl;
  return Episode(
    guid: r.guid,
    title: r.title,
    description: r.description,
    link: uriOrNull(r.link),
    imageUrl: uriOrNull(r.imageUrl),
    enclosure: Enclosure(
      url: Uri.parse(r.enclosureUrl),
      lengthBytes: r.enclosureLengthBytes,
      mimeType: r.enclosureMimeType,
    ),
    publishedAt: r.publishedAt?.toUtc(),
    duration: r.durationMs == null
        ? null
        : Duration(milliseconds: r.durationMs!),
    season: r.season,
    seasonName: r.seasonName,
    number: r.number,
    numberDisplay: r.numberDisplay,
    type: EpisodeType.values.asNameMap()[r.type] ?? EpisodeType.full,
    explicit: r.explicit,
    firstSeenAt: r.firstSeenAt?.toUtc(),
    transcripts: [
      for (final t in transcripts)
        TranscriptRef(
          url: Uri.parse(t['url'] as String),
          mimeType: t['mimeType'] as String,
          language: t['language'] as String?,
          rel: t['rel'] as String?,
        ),
    ],
    chapters: chaptersUrl == null
        ? null
        : ChaptersRef(
            url: Uri.parse(chaptersUrl),
            mimeType: r.chaptersMimeType ?? '',
          ),
  );
}

/// The row to store [e] as episode number [index] of the feed [feedKey].
EpisodesCompanion episodeToCompanion(String feedKey, int index, Episode e) =>
    EpisodesCompanion.insert(
      feedUrl: feedKey,
      guid: e.guid,
      feedIndex: index,
      title: e.title,
      description: Value(e.description),
      link: Value(e.link?.toString()),
      imageUrl: Value(e.imageUrl?.toString()),
      enclosureUrl: e.enclosure.url.toString(),
      enclosureLengthBytes: Value(e.enclosure.lengthBytes),
      enclosureMimeType: Value(e.enclosure.mimeType),
      publishedAt: Value(e.publishedAt?.toUtc()),
      durationMs: Value(e.duration?.inMilliseconds),
      season: Value(e.season),
      seasonName: Value(e.seasonName),
      number: Value(e.number),
      numberDisplay: Value(e.numberDisplay),
      type: e.type.name,
      explicit: Value(e.explicit),
      transcripts: Value(
        jsonEncode([
          for (final t in e.transcripts)
            {
              'url': t.url.toString(),
              'mimeType': t.mimeType,
              'language': t.language,
              'rel': t.rel,
            },
        ]),
      ),
      chaptersUrl: Value(e.chapters?.url.toString()),
      chaptersMimeType: Value(e.chapters?.mimeType),
    );
