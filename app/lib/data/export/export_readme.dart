/// The README.md inside the export ZIP (T1 of `odd/tasks/data-export.md`):
/// what every file is, the format version, units, time zone and what is not
/// included. `docs/architecture.md`, "Data export", mirrors it.
library;

import '../../domain/data_export.dart';

String exportReadme({
  required DateTime exportedAt,
  required String appVersion,
}) =>
    '''
# BlackholeCast data export

Your data is yours. This archive holds what BlackholeCast keeps about you, in
open formats any app or script can read.

- formatVersion: $exportFormatVersion
- Exported at: ${exportedAt.toUtc().toIso8601String()}
- Exported by: BlackholeCast $appVersion

## Conventions

- Every `.json` file is UTF-8 and starts with `formatVersion` (a whole number,
  the version of this format) and `exportedAt` (when the archive was made),
  followed by one list per data type. Keys are `camelCase` English names.
- Timestamps are ISO 8601 in UTC with milliseconds, for example
  `2026-11-01T10:00:00.123Z` (time zone: always UTC, `Z`).
- Positions and durations are integers in milliseconds (`positionMs`,
  `durationMs`, `listenedMs`). The only exception is `day` in `stats.json`: a
  local calendar date (`YYYY-MM-DD`) in the time zone of the device when the
  listening happened.
- An episode is identified by its feed URL and its GUID (`feedUrl` + `guid`),
  as in the podcast's RSS feed. Identifiers are copied as the feed provides
  them, except one that is a URL with a password in it (a feed without its own
  identifiers uses the audio URL, which may carry `user:password@`): this
  archive never holds passwords, so such an identifier is written as an opaque
  marker, `redacted:` followed by random characters, the same in every file of
  the archive and different for each episode. An item with such a marker cannot
  be matched to an episode, so an import skips it and its progress is not
  recovered. An import skips ANY identifier that starts with `redacted:`,
  a genuine one included. A queue (`queue.json`) that contains such an entry
  is not imported at all, so it never replaces or shortens the queue on the
  device that imports. Feed URLs are normalized
  (lower-case host, no fragment).
- `updatedAt` and `deviceId` are the stamp of an item: when it last changed and
  on which installation. When the same item exists in two places, the one with
  the newest `updatedAt` wins (ties: the greater `deviceId`). A `null` stamp
  means the item has no record of that kind.
- `removed: true` marks a deletion that is kept so it can be merged; the item
  is not live.

## Files

- `README.md`: this file.
- `subscriptions.opml`: your active subscriptions as OPML 2.0, readable by
  every podcast app.
- `subscriptions.json`: `subscriptions`, one per feed ever subscribed:
  `feedUrl`, `title`, `addedAt`, `removed` (true = unsubscribed), `updatedAt`,
  `deviceId`.
- `episodes.json`: `episodes`, the state of each episode you played, started
  or archived: `feedUrl`, `guid`, `title` (informational, null when the app no
  longer has the episode), `played`, `playedAt`, `positionMs`, `updatedAt`,
  `deviceId` (the stamp of the played state; null when there is none), and
  `archived` (true, false = restored, null = never archived) with its own stamp
  `archivedUpdatedAt` and `archivedDeviceId`.
- `history.json`: `history`, the last listen of each episode: `feedUrl`,
  `guid`, `listenedAt`, `episodeTitle`, `podcastTitle`, `imageUrl`,
  `enclosureUrl`, `durationMs` (0 when unknown), `publishedAt`, `removed`,
  `updatedAt`, `deviceId`.
- `stats.json`: `stats`, listening counters per day, feed and installation:
  `day`, `feedUrl`, `deviceId`, `listenedMs`, `speedSavedMs`, `skipSavedMs`,
  `trimSavedMs`, `updatedAt`. Add the rows up to get totals.
- `bookmarks.json`: `bookmarks`: `id`, `feedUrl`, `guid`, `positionMs`, `note`
  (may be empty), `createdAt`, `removed`, `updatedAt`, `deviceId`.
- `queue.json`: the Up Next queue: `items` in play order (`feedUrl`, `guid`,
  `position` from 0, `addedAt`) and the stamp of the whole queue (`updatedAt`,
  `deviceId`, both null when the queue was never used).
- `lists.json`: `lists`, your smart lists: `id`, `name`, `colour`,
  `definition` (the filter, sort, limit and automation as the app stores it),
  `removed`, `updatedAt`, `deviceId`.
- `folders.json`: `folders` (`id`, `name`, `colour`, `icon`, `position`,
  `removed`, `updatedAt`, `deviceId`) and `podcastFolders`, which folder each
  podcast is in (`feedUrl`, `folderId`, null = outside any folder,
  `updatedAt`, `deviceId`).
- `radio.json`: `radioFavourites`, your favourite radio stations, in your order
  (`position` from 0): `stationId` (a radio-browser station id, or a
  `curated:` id of ours), `name`, `streamUrl`, `favicon` (null when the station
  has no logo), `countryCode` (ISO 3166-1 alpha-2, null when unknown),
  `languages` (codes or names, as radio-browser gives them), `hls` (true when
  the stream is HLS), `position`, `removed`, `updatedAt`, `deviceId`. Each item
  keeps the station's data, so it plays without asking the catalogue. Archives
  made before live radio have no `radio.json`: importing one leaves your
  favourite stations as they are.
- `settings.json`: `settings`, the playback settings that sync between your
  devices (`key`, `value` as text, `updatedAt`, `deviceId`; `updatedAt` is null
  for a value never changed by you), and `podcastSettings`, the settings of
  each podcast (`feedUrl`, `speed` null = general speed, `skipIntroSeconds`,
  `skipOutroSeconds`, `trimLevel`, `voiceBoost`, `skipSponsorChapters`,
  `autoTranscribe`, `updatedAt`, `deviceId`) and `episodeSorts`, the episode
  order of each podcast (`feedUrl`, `sort`: `newest`, `oldest`, `longest`,
  `shortest` or null for the default order, `updatedAt`, `deviceId`).
- `transcripts/`: one WebVTT file (`<id>.vtt`, UTF-8) per transcript generated
  on your devices, and `transcripts/index.json` (`transcripts`) that maps each
  file to its episode: `file`, `feedUrl`, `guid`, `language`, `model`, `size`
  (bytes), `sha256` (of the file), `createdAt`, `updatedAt`, `deviceId`. Only
  transcripts this device holds are included.

## NOT included

- Account data: your sign-in, tokens and password never leave the app.
- Private feed credentials: the usernames and passwords of private feeds stay
  in the system keychain. A private feed URL that carries a token in the link
  itself appears as it is in `subscriptions.opml` and in the files that name a
  feed: keep this archive private.
- Downloaded audio and episode files.
- Device-local caches and preferences: images, discovery cache, download
  settings, feed refresh state, appearance and other settings that belong to one
  device.
- Transcripts that come with the podcast's own feed: the feed provides them.
''';
