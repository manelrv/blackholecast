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

  @override
  Set<Column> get primaryKey => {feedUrl};
}

/// Episodes of a subscribed feed, replaced on every subscribe.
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

  /// File name of the attempt that start-up recovery replaced with the one in
  /// [localPath], while a completion of it may still arrive; null otherwise.
  /// Kept (with [replacedTotal]) in the same write that rotates the attempt, so
  /// it survives any number of relaunches.
  TextColumn get replacedPath => text().nullable()();

  /// The expected size of the replaced attempt when it was replaced; its
  /// completion is validated against this, not against [total], which later
  /// progress of the replacement overwrites.
  IntColumn get replacedTotal => integer().nullable()();

  @override
  Set<Column> get primaryKey => {feedUrl, guid};
}
