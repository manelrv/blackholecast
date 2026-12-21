import 'package:drift/drift.dart';

/// Subscriptions. Keyed by the normalized feed URL; unsubscribing sets
/// [removed] (a tombstone, never row removal).
@DataClassName('PodcastRow')
class Podcasts extends Table {
  TextColumn get feedUrl => text()();
  TextColumn get title => text()();
  TextColumn get author => text().nullable()();
  TextColumn get description => text().nullable()();
  TextColumn get link => text().nullable()();
  TextColumn get imageUrl => text().nullable()();
  TextColumn get language => text().nullable()();

  /// `PodcastType.name`.
  TextColumn get type => text()();
  DateTimeColumn get addedAt => dateTime()();
  BoolColumn get removed => boolean().withDefault(const Constant(false))();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get deviceId => text()();

  /// Feed refresh state (S13, v4). Device-local, never synced: the cache
  /// validators of the last download, the SHA-256 of its body (many hosts
  /// ignore conditional requests), the time of the last successful fetch and
  /// the `FeedFetchErrorKind.name` of the last failed one (null after a
  /// success).
  TextColumn get etag => text().nullable()();
  TextColumn get lastModified => text().nullable()();
  TextColumn get bodyHash => text().nullable()();
  DateTimeColumn get lastRefreshedAt => dateTime().nullable()();
  TextColumn get refreshError => text().nullable()();

  /// Change counter of this row (v4): every write that changes it adds 1.
  /// A refresh remembers the value it started from and writes nothing when it
  /// changed meanwhile (also across isolates). Device-local, never synced.
  IntColumn get revision => integer().withDefault(const Constant(0))();

  /// Whether the current subscription has a login in the keychain (v4): set
  /// when a login was saved by subscribe or sign-in, cleared when a subscribe
  /// succeeds without one and on unsubscribe. A refresh reads the keychain only
  /// when it is true, so a login left behind by a failed delete is never used.
  BoolColumn get usesCredentials =>
      boolean().withDefault(const Constant(false))();

  /// The creator support link of the feed (D23, v15, `podcast:funding`): the
  /// http(s) URL and its text (at most 128 characters). Null when the feed has
  /// none. Device-local: every device reads it from the feed.
  TextColumn get fundingUrl => text().nullable()();
  TextColumn get fundingText => text().nullable()();

  /// How many of the newest episodes are kept when the feed is too large to
  /// read whole (D43, v20): the number the listener raised it to with "Load
  /// more", null for the default ([defaultEpisodeCap]). Device-local, never
  /// synced.
  IntColumn get episodeCap => integer().nullable()();

  /// How many episodes the feed has, set only while the stored episodes are
  /// just the newest of them (D43, v20); null when every episode is stored.
  /// Written with the episodes by every subscribe and refresh.
  IntColumn get feedEpisodeCount => integer().nullable()();

  @override
  Set<Column> get primaryKey => {feedUrl};
}

/// Episodes of a subscribed feed, rewritten on every subscribe and refresh.
@DataClassName('EpisodeRow')
class Episodes extends Table {
  TextColumn get feedUrl => text()();
  TextColumn get guid => text()();

  /// Position in the feed, 0 first.
  IntColumn get feedIndex => integer()();
  TextColumn get title => text()();
  TextColumn get description => text().nullable()();
  TextColumn get link => text().nullable()();
  TextColumn get imageUrl => text().nullable()();
  TextColumn get enclosureUrl => text()();
  IntColumn get enclosureLengthBytes => integer().nullable()();
  TextColumn get enclosureMimeType => text().nullable()();
  DateTimeColumn get publishedAt => dateTime().nullable()();
  IntColumn get durationMs => integer().nullable()();
  IntColumn get season => integer().nullable()();
  TextColumn get seasonName => text().nullable()();
  RealColumn get number => real().nullable()();
  TextColumn get numberDisplay => text().nullable()();

  /// `EpisodeType.name`.
  TextColumn get type => text()();
  BoolColumn get explicit => boolean().nullable()();

  /// JSON list of transcript references.
  TextColumn get transcripts => text().withDefault(const Constant('[]'))();
  TextColumn get chaptersUrl => text().nullable()();
  TextColumn get chaptersMimeType => text().nullable()();

  /// When this device first stored the episode (v4); kept by later refreshes.
  /// Null for episodes stored before v4.
  DateTimeColumn get firstSeenAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {feedUrl, guid};
}

/// Listening state per episode. Survives unsubscribing.
@DataClassName('EpisodeStateRow')
class EpisodeStates extends Table {
  TextColumn get feedUrl => text()();
  TextColumn get guid => text()();
  IntColumn get positionMs => integer().withDefault(const Constant(0))();
  BoolColumn get played => boolean().withDefault(const Constant(false))();
  DateTimeColumn get playedAt => dateTime().nullable()();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get deviceId => text()();

  @override
  Set<Column> get primaryKey => {feedUrl, guid};
}

/// Whether the listener hid an episode without marking it played (v10, S24).
/// Its own row, never part of [EpisodeStates], so archiving never writes the
/// position or played state and playing never writes archived. A row with
/// `archived` false keeps the stamp of the unarchive (last writer wins).
@DataClassName('EpisodeArchiveRow')
class EpisodeArchive extends Table {
  TextColumn get feedUrl => text()();
  TextColumn get guid => text()();
  BoolColumn get archived => boolean().withDefault(const Constant(true))();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get deviceId => text()();

  @override
  Set<Column> get primaryKey => {feedUrl, guid};
}

/// Smart lists (S2, S3, v11), synced as the `smart_list` kind (whole item
/// last-writer-wins). One row per list, keyed by its UUID. [definitionJson] is
/// the definition in the wire shape (`SmartListDefinition.toJson`); the
/// evaluation is local and nothing about the episodes is stored here.
/// [removed] is the tombstone of a deleted list; rows are never deleted.
/// [updatedAt] and [deviceId] are the item's stamp.
@DataClassName('SmartListRow')
class SmartLists extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();

  /// A colour token (`SmartListColour.name`).
  TextColumn get colour => text()();
  TextColumn get definitionJson => text()();
  BoolColumn get removed => boolean().withDefault(const Constant(false))();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get deviceId => text()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Bookmarks (S4, v12), synced as the `bookmark` kind (whole item
/// last-writer-wins). One row per bookmark, keyed by its client-made UUID. The
/// episode is named by the normalized [feedUrl] and [guid] with no foreign
/// key, so a bookmark survives unsubscribing and exists on a device that never
/// stored the episode. [positionMs] is the moment, [note] may be empty and is
/// at most 1000 characters. [createdAt] is when it was made. [removed] is the
/// tombstone of a deleted bookmark; rows are never deleted. [updatedAt] and
/// [deviceId] are the item's stamp.
@DataClassName('BookmarkRow')
class Bookmarks extends Table {
  TextColumn get id => text()();
  TextColumn get feedUrl => text()();
  TextColumn get guid => text()();
  IntColumn get positionMs => integer()();
  TextColumn get note => text().withDefault(const Constant(''))();
  DateTimeColumn get createdAt => dateTime()();
  BoolColumn get removed => boolean().withDefault(const Constant(false))();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get deviceId => text()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Metadata of the transcripts a device generated (D35, v18), synced as the
/// `generated_transcript` kind (whole item last-writer-wins). One row per
/// episode, keyed by [id]: the lower-case hex SHA-256 of the normalized feed
/// URL, a line feed and the GUID. The bytes are not here: they are the files
/// of the generated transcript store and, on the server, a blob with this id.
/// [sha256] and [size] describe the decompressed WebVTT. [removed] is the
/// tombstone of a deleted transcript; rows are never deleted. [updatedAt] and
/// [deviceId] are the item's stamp. Device-local, never synced: [originDeviceId]
/// (the device that generated the text) and [downloaded] (true when this
/// device holds the file for [sha256]; false is the lazy download queue) and
/// [originPlatform] (`macos`, `ios`, `android`, `windows` or `linux`, the
/// platform of the device that generated the text; null when unknown).
@DataClassName('GeneratedTranscriptRow')
class GeneratedTranscripts extends Table {
  TextColumn get id => text()();
  TextColumn get feedUrl => text()();
  TextColumn get guid => text()();
  TextColumn get language => text().withDefault(const Constant(''))();
  TextColumn get model => text().withDefault(const Constant(''))();
  IntColumn get size => integer()();
  TextColumn get sha256 => text()();
  DateTimeColumn get createdAt => dateTime()();
  BoolColumn get removed => boolean().withDefault(const Constant(false))();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get deviceId => text()();
  TextColumn get originDeviceId => text().withDefault(const Constant(''))();
  BoolColumn get downloaded => boolean().withDefault(const Constant(false))();
  TextColumn get originPlatform => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Folders (D24, v14), synced as the `folder` kind (whole item
/// last-writer-wins). One row per folder, keyed by its client-made UUID.
/// [colour] is a smart list colour token and [icon] a `FolderIcon` token;
/// [position] is the place in the manual order (ties: name, id). [removed] is
/// the tombstone of a deleted folder; rows are never deleted. [updatedAt] and
/// [deviceId] are the item's stamp. Which podcasts are in a folder lives in
/// [PodcastFolders], so moving a podcast never rewrites the folder.
@DataClassName('FolderRow')
class Folders extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get colour => text()();
  TextColumn get icon => text()();
  IntColumn get position => integer()();
  BoolColumn get removed => boolean().withDefault(const Constant(false))();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get deviceId => text()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Which folder a podcast is in (D24, v14), synced as the `podcast_folder`
/// kind (whole item last-writer-wins). One row per normalized feed URL, so a
/// podcast is in one folder at most; no foreign key to either side (a row
/// survives unsubscribing and may name a folder this device has not received
/// or that was deleted: that reads as loose). [folderId] null is a podcast
/// outside any folder; there is no tombstone, rows are never deleted.
/// [updatedAt] and [deviceId] are the item's stamp.
@DataClassName('PodcastFolderRow')
class PodcastFolders extends Table {
  TextColumn get feedUrl => text()();
  TextColumn get folderId => text().nullable()();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get deviceId => text()();

  @override
  Set<Column> get primaryKey => {feedUrl};
}

/// The episode order of a podcast (D45, v21), synced as the `episode_sort` kind
/// (whole item last-writer-wins) with a stamp of its own, apart from
/// [PodcastPlaybackSettings]: apps and servers from before it write that item
/// whole with their own stamp and cannot erase the order. One row per
/// normalized feed URL; no foreign key (a row survives unsubscribing).
/// [sort] is `newest`, `oldest`, `longest` or `shortest`; null follows the
/// default order (a row with null is the stamped "back to the default", rows
/// are never deleted). [updatedAt] and [deviceId] are the item's stamp.
@DataClassName('PodcastEpisodeSortRow')
class PodcastEpisodeSorts extends Table {
  TextColumn get feedUrl => text()();
  TextColumn get sort => text().nullable()();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get deviceId => text()();

  @override
  Set<Column> get primaryKey => {feedUrl};
}

/// Favourite radio stations (live radio D52, v23), synced as the
/// `radio_favourite` kind (whole item last-writer-wins). One row per
/// [stationId] (a radio-browser `stationuuid` or a `curated:<slug>` id). The row
/// keeps a snapshot of the station (name, stream URL, logo, country, languages,
/// HLS flag) so a favourite survives the station leaving radio-browser; no
/// foreign key. [languages] is a JSON list of strings. [position] is the place
/// in the user's list (0 first; gaps allowed, ties by station id). [removed] is
/// the tombstone of a removed favourite; rows are never deleted. [updatedAt] and
/// [deviceId] are the item's stamp.
@DataClassName('RadioFavouriteRow')
class RadioFavourites extends Table {
  TextColumn get stationId => text()();
  TextColumn get name => text()();
  TextColumn get streamUrl => text()();
  TextColumn get favicon => text().nullable()();
  TextColumn get countryCode => text().nullable()();
  TextColumn get languages => text().withDefault(const Constant('[]'))();
  BoolColumn get hls => boolean().withDefault(const Constant(false))();
  IntColumn get position => integer()();
  BoolColumn get removed => boolean().withDefault(const Constant(false))();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get deviceId => text()();

  @override
  Set<Column> get primaryKey => {stationId};
}

/// "My files" (I42, S1, S3, S6, v24): audio files the user added, copied into
/// the app's own storage. Device-local and never synced (S4): nothing about
/// these rows or their listening ever reaches the sync outbox.
///
/// [id] is a random 128-bit id (32 hex digits), the item's identity: it is the
/// episode GUID under the reserved feed URL (`localFilesFeedUrl`), so the
/// listening state lives in `episode_states` like any episode's (position,
/// played, `played_at` for the auto-delete of S9) with no row in `podcasts` or
/// `episodes`. [fileName] is the bare name of the copy inside the "my_files"
/// folder of the app data directory, [coverFileName] that of the embedded
/// cover saved beside it (null when the tags have none): only names are
/// stored, because the container path can change between launches on iOS.
/// [title] is what the tags said, else the file name without its extension;
/// [renamedTitle] is the user's own title, which wins when set. [durationMs]
/// comes from the tags (null when they do not say; the player learns it
/// when it plays the file). [originalName] is the source file's name, [sizeBytes]
/// the copy's size and [mimeType] the type chosen from its content. [addedAt]
/// is when it was imported (UTC; the age rule of S9).
@DataClassName('LocalFileRow')
class LocalFiles extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get artist => text().nullable()();
  TextColumn get album => text().nullable()();
  IntColumn get durationMs => integer().nullable()();
  TextColumn get fileName => text()();
  TextColumn get coverFileName => text().nullable()();
  TextColumn get originalName => text()();
  IntColumn get sizeBytes => integer()();
  TextColumn get mimeType => text()();
  DateTimeColumn get addedAt => dateTime()();
  TextColumn get renamedTitle => text().nullable()();

  /// Whether [title] is settled (v25, S6/S15): true when a tag gave it or a
  /// followed podcast's episode completed it; false only for the file-name
  /// fallback that may still be completed. A settled title is never replaced.
  BoolColumn get titleFinal => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Key/value store; holds `device_id`.
@DataClassName('SettingRow')
class Settings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

/// The Up Next queue (S9): episodes that play after the current one, in
/// [position] order (0 first). Keyed like `episodes` but with no foreign key:
/// episodes are replaced on every subscribe. An episode appears at most once.
@DataClassName('QueueItemRow')
class QueueItems extends Table {
  TextColumn get feedUrl => text()();
  TextColumn get guid => text()();
  IntColumn get position => integer()();
  DateTimeColumn get addedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {feedUrl, guid};
}

/// Last-writer-wins stamp of the whole queue (sync model): one row, `id` 1,
/// written with every change of `queue_items`. Absent until the first change.
@DataClassName('QueueMetaRow')
class QueueMeta extends Table {
  IntColumn get id => integer()();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get deviceId => text()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Offline copies of episodes (S11). Keyed like `episodes` but with no foreign
/// key: episodes are replaced on every subscribe. A row exists from the
/// moment a download is requested until it is cancelled or deleted; no row
/// means "not downloaded".
@DataClassName('DownloadRow')
class Downloads extends Table {
  TextColumn get feedUrl => text()();
  TextColumn get guid => text()();

  /// File name (hash of feed URL and GUID plus the extension) inside the
  /// downloads directory. Relative, because the app container path can change
  /// between launches on iOS.
  TextColumn get localPath => text()();

  /// Bytes received so far (the file size once downloaded).
  IntColumn get bytes => integer().withDefault(const Constant(0))();

  /// Expected size in bytes; null while unknown.
  IntColumn get total => integer().nullable()();

  /// `DownloadStatus.name`.
  TextColumn get state => text()();

  /// `DownloadFailure.name` while the state is `failed`.
  TextColumn get error => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get completedAt => dateTime().nullable()();

  /// Whether the auto-downloader requested this download (S11, v5). Only
  /// automatic downloads count against the keep limit; manual ones are never
  /// pruned.
  BoolColumn get auto => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {feedUrl, guid};
}

/// Per-podcast download settings (S10, v5). Device-local, never synced. Keyed
/// by the normalized feed URL with no foreign key: like episode states, a row
/// survives unsubscribing. No row means the defaults (auto-download off, keep
/// 3).
@DataClassName('PodcastDownloadSettingsRow')
class PodcastDownloadSettings extends Table {
  TextColumn get feedUrl => text()();
  BoolColumn get autoDownload => boolean().withDefault(const Constant(false))();
  IntColumn get keepLimit => integer().withDefault(const Constant(3))();

  /// When auto-download was last turned on: only episodes first seen at or
  /// after it are candidates ("nothing retroactive"). Null until first on.
  DateTimeColumn get enabledAt => dateTime().nullable()();

  /// Incremented every time auto-download is turned on or off, so a pass that
  /// started under one setting cannot act under another.
  IntColumn get generation => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {feedUrl};
}

/// What the auto-downloader decided about an episode (S11, v5): a row exists
/// once the episode was accepted (its download was requested, whatever
/// happened to it later) or permanently skipped (played, too old, outside the
/// newest few). An episode with a row is never looked at again, so a deleted
/// or failed download is not replayed and a GUID that leaves the feed and
/// returns is not new. Keyed like `episodes`, no foreign key; device-local.
@DataClassName('AutoDownloadDecisionRow')
class AutoDownloadDecisions extends Table {
  TextColumn get feedUrl => text()();
  TextColumn get guid => text()();
  DateTimeColumn get decidedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {feedUrl, guid};
}

/// Local changes not yet acknowledged by the sync server (S18, v6). One row
/// per changed item: [kind] is a `SyncKind`, [itemKey] identifies the item
/// (feed URL, `feedUrl\nguid`, empty for the queue, the setting key). The
/// row is written in the same transaction as the change; the payload is built
/// from the current rows of the item, so one row per item is enough.
/// [enqueuedAt] is a generation from a counter in `settings` that only grows
/// (`AppDatabase.allocateOutboxGenerations`), so a row written while a sync
/// runs never equals one it saw, even after a clean-up.
/// Device-local, never synced.
@DataClassName('SyncOutboxRow')
class SyncOutbox extends Table {
  TextColumn get kind => text()();
  TextColumn get itemKey => text()();
  IntColumn get enqueuedAt => integer()();

  @override
  Set<Column> get primaryKey => {kind, itemKey};
}

/// Queue entries that never left this device (v6): the ones the server would
/// refuse and the overflow tail, kept while a remote queue replaces the rest.
/// A key leaves when an acknowledged push carried it, when the entry is
/// removed locally, or when a tombstone prunes it. Device-local.
@DataClassName('SyncQueueRetainedRow')
class SyncQueueRetained extends Table {
  TextColumn get feedUrl => text()();
  TextColumn get guid => text()();

  @override
  Set<Column> get primaryKey => {feedUrl, guid};
}

/// Last-writer-wins stamp of each synced playback setting (v6): `settings`
/// holds only the value. A setting without a stamp was written before v6 or
/// never set by the user. Device-local, never synced as such.
@DataClassName('SettingStampRow')
class SettingStamps extends Table {
  TextColumn get key => text()();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get deviceId => text()();

  @override
  Set<Column> get primaryKey => {key};
}

/// Per-podcast playback settings (S10, v7), synced as the `podcast_settings`
/// kind (S18, whole item last-writer-wins). Keyed by the normalized feed URL
/// with no foreign key: like episode states, a row survives unsubscribing.
/// No row means the defaults (the global speed, no intro skip, no outro).
/// [speed] null means "use the global speed"; [skipIntroSeconds] and
/// [skipOutroSeconds] are 0 (off) to 180 in steps of 5. [trimLevel] (v13: `off`,
/// `light`, `medium` or `strong`) and [voiceBoost] null mean "use the global
/// setting". [updatedAt] and
/// [deviceId] are the item's stamp. The device-local download settings live
/// in their own table.
@DataClassName('PodcastPlaybackSettingsRow')
class PodcastPlaybackSettings extends Table {
  TextColumn get feedUrl => text()();
  RealColumn get speed => real().nullable()();
  IntColumn get skipIntroSeconds => integer().withDefault(const Constant(0))();
  IntColumn get skipOutroSeconds => integer().withDefault(const Constant(0))();
  TextColumn get trimLevel => text().nullable()();
  BoolColumn get voiceBoost => boolean().nullable()();

  /// Skip sponsor chapters (D23, v15): null is off.
  BoolColumn get skipSponsorChapters => boolean().nullable()();

  /// Automatic transcription of new episodes (D35, v18): `always` or `never`;
  /// null follows the general setting.
  TextColumn get autoTranscribe => text().nullable()();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get deviceId => text()();

  @override
  Set<Column> get primaryKey => {feedUrl};
}

/// Listening history (S2, S3, v8), synced as the `history` kind (whole item
/// last-writer-wins). One row per episode, keyed by the normalized feed URL and
/// GUID with no foreign key: the row is the *last* listen ([listenedAt], moved
/// to now by every later listen) plus a snapshot of what the listener saw, so
/// it stays meaningful after the feed drops the episode, after unsubscribing,
/// and on a device that never stored the episode. [removed] is the tombstone of
/// an entry the user removed (or cleared); rows are never deleted. [updatedAt]
/// and [deviceId] are the item's stamp. Recording a listen never touches the
/// position, played state or downloads, and neither does removing an entry.
@DataClassName('ListeningHistoryRow')
class ListeningHistory extends Table {
  TextColumn get feedUrl => text()();
  TextColumn get guid => text()();
  DateTimeColumn get listenedAt => dateTime()();
  TextColumn get episodeTitle => text()();
  TextColumn get podcastTitle => text()();

  /// The episode image, else the podcast cover; empty when there is none.
  TextColumn get imageUrl => text().withDefault(const Constant(''))();
  TextColumn get enclosureUrl => text()();

  /// Episode length in milliseconds; 0 when unknown.
  IntColumn get durationMs => integer().withDefault(const Constant(0))();
  DateTimeColumn get publishedAt => dateTime().nullable()();
  BoolColumn get removed => boolean().withDefault(const Constant(false))();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get deviceId => text()();

  @override
  Set<Column> get primaryKey => {feedUrl, guid};
}

/// Listening statistics (S3, v9), synced as the `listening_stats` kind (each
/// row merged whole, last-writer-wins). One row per local calendar [day]
/// (`YYYY-MM-DD`, the device's local time when the listening happened), normalized
/// feed URL and installation: only the installation in [deviceId] ever writes
/// its rows, so the merge never has to combine two writers, and the other
/// devices' rows are only read. The counters only grow: [listenedMs] is the
/// wall-clock time of actual playback, [speedSavedMs] the time playing faster
/// than 1x saved, [skipSavedMs] the time the per-podcast intro and outro skip
/// passed over, [trimSavedMs] the silence trimming removed. No foreign key: a row survives unsubscribing. [updatedAt] and
/// [deviceId] are the item's stamp.
@DataClassName('ListeningStatRow')
class ListeningStats extends Table {
  TextColumn get day => text()();
  TextColumn get feedUrl => text()();
  TextColumn get deviceId => text()();
  IntColumn get listenedMs => integer().withDefault(const Constant(0))();
  IntColumn get speedSavedMs => integer().withDefault(const Constant(0))();
  IntColumn get skipSavedMs => integer().withDefault(const Constant(0))();

  /// The time silence trimming saved (v13), counted like [skipSavedMs].
  IntColumn get trimSavedMs => integer().withDefault(const Constant(0))();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {day, feedUrl, deviceId};
}

/// The shows the creator recommends (v19, `podcast:podroll`): one row per
/// `podcast:remoteItem` of a feed, in feed order. Rewritten with the feed on
/// every subscribe and refresh, deleted with nothing else. Device-local, never
/// synced: every device reads it from the feed.
@DataClassName('PodrollItemRow')
class PodcastPodroll extends Table {
  TextColumn get feedUrl => text()();
  IntColumn get position => integer()();
  TextColumn get feedGuid => text().nullable()();

  /// The recommended feed's URL (http or https); null for a GUID-only item.
  TextColumn get remoteFeedUrl => text().nullable()();
  TextColumn get title => text().nullable()();
  TextColumn get medium => text().nullable()();

  @override
  Set<Column> get primaryKey => {feedUrl, position};
}

/// The people of a podcast or an episode (v19, `podcast:person`), in feed
/// order. [guid] is the episode's, or the empty string for the people of the
/// whole show (an episode GUID is never empty). [nameKey] is the name as
/// `personNameKey` spells it and [href] the link as `personLinkKey` spells it:
/// the keys people are matched by, indexed. Rewritten with the feed; people of
/// an episode the feed dropped go with it. Device-local, never synced.
@DataClassName('PersonRow')
@TableIndex(name: 'person_name_key', columns: {#nameKey})
@TableIndex(name: 'person_href', columns: {#href})
class PodcastPeople extends Table {
  TextColumn get feedUrl => text()();
  TextColumn get guid => text().withDefault(const Constant(''))();
  IntColumn get position => integer()();
  TextColumn get name => text()();
  TextColumn get nameKey => text()();
  TextColumn get role => text()();
  TextColumn get personGroup => text()();
  TextColumn get imageUrl => text().nullable()();
  TextColumn get href => text().nullable()();

  @override
  Set<Column> get primaryKey => {feedUrl, guid, position};
}

/// The category names a feed gives (v19, `itunes:category`), in feed order, at
/// most ten per feed. Rewritten with the feed. Device-local, never synced: the
/// "Because you follow" suggestions of Discover read them.
@DataClassName('FeedCategoryRow')
class PodcastCategories extends Table {
  TextColumn get feedUrl => text()();
  IntColumn get position => integer()();
  TextColumn get name => text()();

  @override
  Set<Column> get primaryKey => {feedUrl, position};
}

/// The highlight clips of an episode (v19, `podcast:soundbite`), in feed
/// order, already within the bounds the parser keeps. Rewritten with the
/// feed. Device-local, never synced.
@DataClassName('SoundbiteRow')
class EpisodeSoundbites extends Table {
  TextColumn get feedUrl => text()();
  TextColumn get guid => text()();
  IntColumn get position => integer()();
  IntColumn get startMs => integer()();
  IntColumn get durationMs => integer()();
  TextColumn get title => text().nullable()();

  @override
  Set<Column> get primaryKey => {feedUrl, guid, position};
}
