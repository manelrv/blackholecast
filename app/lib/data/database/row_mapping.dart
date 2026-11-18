import 'dart:convert';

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
  episodes: episodes,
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
