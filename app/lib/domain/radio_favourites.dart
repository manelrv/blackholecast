import 'radio_station.dart';
import 'smart_list.dart' show hasControlCharacter, isSyncableFeedUrl;

/// Limits of a favourite station: the ones the server checks (`radio_favourite`
/// of POST /v1/sync), so what is stored here can always be sent.
const maxFavouriteIdLength = 128;
const maxFavouriteNameLength = 200;
const maxFavouriteLanguages = 10;
const maxFavouriteLanguageLength = 32;
const maxFavouritePosition = 9007199254740991;

/// What is wrong with a [FavouriteStation].
enum FavouriteIssue {
  id,
  name,
  streamUrl,
  favicon,
  countryCode,
  languages,
  position,
}

/// A favourite radio station with a snapshot of the station, so it still plays
/// (and shows) when the station is gone from radio-browser. [id] is the
/// station's id (a radio-browser `stationuuid` or a `curated:<slug>` id).
/// [position] is the place in the user's list, 0 first; the repository sets it
/// (what [FavouriteStation.new] is given on [RadioFavouritesRepository.add] is
/// ignored: a new favourite goes last).
class FavouriteStation {
  const FavouriteStation({
    required this.id,
    required this.name,
    required this.streamUrl,
    this.favicon,
    this.countryCode,
    this.languages = const [],
    this.hls = false,
    this.position = 0,
  });

  /// The snapshot of [station] to keep as a favourite (the position is set by
  /// the repository on add).
  factory FavouriteStation.of(RadioStation station) => FavouriteStation(
    id: station.id,
    name: station.name,
    streamUrl: station.streamUrl,
    favicon: station.favicon,
    countryCode: station.countryCode,
    languages: station.languages,
    hls: station.hls,
  );

  final String id;
  final String name;
  final String streamUrl;
  final String? favicon;

  /// ISO 3166-1 alpha-2, upper case; null when unknown.
  final String? countryCode;
  final List<String> languages;
  final bool hls;
  final int position;

  /// What the server would refuse; empty when the station can be stored and
  /// synced. Nothing is repaired: the values are checked as given.
  Set<FavouriteIssue> get issues => {
    if (!_text(id, maxFavouriteIdLength)) FavouriteIssue.id,
    if (!_text(name, maxFavouriteNameLength)) FavouriteIssue.name,
    if (!isSyncableFeedUrl(streamUrl, plain: true)) FavouriteIssue.streamUrl,
    if (favicon != null && !isSyncableFeedUrl(favicon!, plain: true))
      FavouriteIssue.favicon,
    if (countryCode != null && !_countryCode.hasMatch(countryCode!))
      FavouriteIssue.countryCode,
    if (languages.length > maxFavouriteLanguages ||
        languages.any((l) => !_text(l, maxFavouriteLanguageLength)))
      FavouriteIssue.languages,
    if (position < 0 || position > maxFavouritePosition)
      FavouriteIssue.position,
  };

  bool get isValid => issues.isEmpty;

  /// The station this snapshot plays as: what the snapshot keeps (a station
  /// from the curated list has a `curated:` id).
  RadioStation toStation() => RadioStation(
    id: id,
    name: name,
    streamUrl: streamUrl,
    favicon: favicon,
    countryCode: countryCode,
    languages: languages,
    hls: hls,
    curated: id.startsWith('curated:'),
  );

  FavouriteStation copyWith({int? position}) => FavouriteStation(
    id: id,
    name: name,
    streamUrl: streamUrl,
    favicon: favicon,
    countryCode: countryCode,
    languages: languages,
    hls: hls,
    position: position ?? this.position,
  );

  @override
  bool operator ==(Object other) =>
      other is FavouriteStation &&
      other.id == id &&
      other.name == name &&
      other.streamUrl == streamUrl &&
      other.favicon == favicon &&
      other.countryCode == countryCode &&
      _sameList(other.languages, languages) &&
      other.hls == hls &&
      other.position == position;

  @override
  int get hashCode => Object.hash(
    id,
    name,
    streamUrl,
    favicon,
    countryCode,
    Object.hashAll(languages),
    hls,
    position,
  );

  @override
  String toString() => 'FavouriteStation($id, $name, #$position)';
}

bool _text(String s, int max) =>
    s.isNotEmpty && s.runes.length <= max && !hasControlCharacter(s);

bool _sameList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

final _countryCode = RegExp(r'^[A-Z]{2}$');

/// Thrown by [RadioFavouritesRepository.add] for a station the server would
/// refuse; nothing is stored.
class InvalidFavouriteException implements Exception {
  const InvalidFavouriteException(this.issues);

  final Set<FavouriteIssue> issues;

  @override
  String toString() => 'InvalidFavouriteException($issues)';
}

/// The user's favourite radio stations, in their own order, synced as the
/// `radio_favourite` kind. Removing a favourite keeps a tombstone (so the
/// removal reaches the other devices); no row is ever deleted.
abstract interface class RadioFavouritesRepository {
  /// The favourites in order (position, then id); emits on listen and after
  /// every change.
  Stream<List<FavouriteStation>> watchAll();

  /// The ids of the favourites, for a favourite toggle; emits on listen and
  /// after every change.
  Stream<Set<String>> watchIds();

  /// Adds [station] at the end of the list. Nothing happens when it is
  /// already a favourite (its place and snapshot stay); a favourite removed
  /// before comes back at the end with this snapshot. Throws
  /// [InvalidFavouriteException] for a station the server would refuse.
  Future<void> add(FavouriteStation station);

  /// Removes the favourite [id]; nothing happens when it is not one.
  Future<void> remove(String id);

  /// Moves the favourite [id] to place [toIndex] of the list (clamped to the
  /// list), renumbering the places of the ones it passes; nothing happens for
  /// an unknown id or an unchanged place.
  Future<void> move(String id, int toIndex);
}
