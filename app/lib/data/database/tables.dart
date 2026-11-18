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
