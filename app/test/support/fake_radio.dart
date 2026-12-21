import 'dart:async';

import 'package:blackholecast/data/radio/radio_api.dart';
import 'package:blackholecast/data/radio/last_station_store.dart';
import 'package:blackholecast/data/radio/library_section_store.dart';
import 'package:blackholecast/data/radio/radio_country_store.dart';
import 'package:blackholecast/domain/last_station.dart';
import 'package:blackholecast/domain/radio_favourites.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/domain/search_repository.dart';

/// A scripted [RadioApi]: answers from the maps and records the calls. Set
/// [failure] to make every call throw it; [featuredGate] holds the featured
/// answer back.
class FakeRadioApi implements RadioApi {
  /// Featured stations by country code.
  final featuredBy = <String, List<RadioStation>>{};

  /// Search answers by query (a query not listed finds nothing).
  final searchBy = <String, List<RadioStation>>{};

  SearchException? failure;
  Future<void>? featuredGate;

  /// Holds the search answer back.
  Future<void>? searchGate;

  final featuredCalls = <({String country, String? language})>[];
  final searchCalls = <String>[];

  @override
  Future<List<RadioStation>> featured({
    required String country,
    String? language,
    int limit = 50,
  }) async {
    featuredCalls.add((country: country, language: language));
    await featuredGate;
    if (failure != null) throw failure!;
    return featuredBy[country] ?? const [];
  }

  @override
  Future<List<RadioStation>> search(
    String query, {
    String? country,
    String? language,
    int limit = 20,
  }) async {
    searchCalls.add(query);
    await searchGate;
    if (failure != null) throw failure!;
    return searchBy[query] ?? const [];
  }

  /// Stations by id for [station] (an id not listed is unknown).
  final stationsById = <String, RadioStation>{};

  @override
  Future<RadioStation?> station(String id) async {
    if (failure != null) throw failure!;
    return stationsById[id];
  }
}

/// In-memory [RadioCountryStore].
class MemoryRadioCountryStore implements RadioCountryStore {
  MemoryRadioCountryStore([this.value]);

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String code) async => value = code;
}

/// In-memory [LastStationStore].
class MemoryLastStationStore implements LastStationStore {
  MemoryLastStationStore([this.value]);

  LastStation? value;
  final _changes = StreamController<void>.broadcast();

  /// What a sync that pulled another device's value does: stores [last] (null
  /// for a clear) and announces it, as the real store's [changes] does.
  void changedElsewhere(LastStation? last) {
    value = last;
    _changes.add(null);
  }

  @override
  Future<LastStation?> read() async => value;

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<void> write(LastStation last) async => value = last;

  @override
  Future<void> clear() async => value = null;
}

/// In-memory [LibrarySectionStore]; [value] is the stored text.
class MemoryLibrarySectionStore implements LibrarySectionStore {
  MemoryLibrarySectionStore([this.value]);

  String? value;
  final writes = <LibrarySection>[];

  @override
  Future<LibrarySection?> read() async => parseLibrarySection(value);

  @override
  Future<void> write(LibrarySection section) async {
    writes.add(section);
    value = section.name;
  }
}

/// In-memory [RadioFavouritesRepository] with the rules of the real one that
/// the UI relies on: a new favourite goes last, a removed one is gone, `move`
/// renumbers.
class FakeRadioFavouritesRepository implements RadioFavouritesRepository {
  FakeRadioFavouritesRepository([List<FavouriteStation> initial = const []]) {
    for (final (i, f) in initial.indexed) {
      _items.add(f.copyWith(position: i));
    }
  }

  final _items = <FavouriteStation>[];
  final _changes = StreamController<void>.broadcast();

  /// Makes [add] throw (a station the server would refuse).
  Set<FavouriteIssue>? refuseAdd;

  List<FavouriteStation> get current => List.unmodifiable(_items);

  @override
  Stream<List<FavouriteStation>> watchAll() async* {
    yield current;
    await for (final _ in _changes.stream) {
      yield current;
    }
  }

  @override
  Stream<Set<String>> watchIds() =>
      watchAll().map((list) => {for (final f in list) f.id});

  @override
  Future<void> add(FavouriteStation station) async {
    final issues = refuseAdd;
    if (issues != null) throw InvalidFavouriteException(issues);
    if (_items.any((f) => f.id == station.id)) return;
    _items.add(station.copyWith(position: _items.length));
    _changes.add(null);
  }

  @override
  Future<void> remove(String id) async {
    _items.removeWhere((f) => f.id == id);
    for (final (i, f) in _items.indexed.toList()) {
      _items[i] = f.copyWith(position: i);
    }
    _changes.add(null);
  }

  @override
  Future<void> move(String id, int toIndex) async {
    final from = _items.indexWhere((f) => f.id == id);
    if (from < 0) return;
    final item = _items.removeAt(from);
    _items.insert(toIndex.clamp(0, _items.length), item);
    for (final (i, f) in _items.indexed.toList()) {
      _items[i] = f.copyWith(position: i);
    }
    _changes.add(null);
  }
}

/// A station with a name and, by default, a Spanish country and Catalan.
RadioStation stationOf(
  String id, {
  String? name,
  String? favicon,
  String? countryCode = 'ES',
  List<String> languages = const ['ca'],
}) => RadioStation(
  id: id,
  name: name ?? 'Radio $id',
  streamUrl: 'https://live.test/$id',
  favicon: favicon,
  countryCode: countryCode,
  languages: languages,
);
