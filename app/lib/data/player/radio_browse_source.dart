import 'dart:async';

import '../../domain/radio_station.dart';

/// Where the car's browse tree gets its stations (D52, S5): the favourites
/// and the featured stations of the country. Separate from `BrowseSource`
/// (podcasts) so a handler without radio browses exactly as before.
abstract interface class RadioBrowseSource {
  /// The favourite stations in the user's order.
  Future<List<RadioStation>> favourites();

  /// The featured stations of the country, in the app language first. Never
  /// throws: a failed ask is an empty list (the node shows nothing).
  Future<List<RadioStation>> featured();

  /// Fires when the favourites changed.
  Stream<void> get changes;
}

/// [RadioBrowseSource] over the favourites and a featured lookup. The featured
/// stations are kept for [featuredTtl] (the car opens the node, then plays one
/// of its stations: two asks in a row) and an empty answer is not kept.
class DefaultRadioBrowseSource implements RadioBrowseSource {
  DefaultRadioBrowseSource({
    required this._favourites,
    required this._featured,
    required this._changes,
    DateTime Function()? now,
    this.featuredTtl = const Duration(minutes: 15),
    this.featuredTimeout = const Duration(seconds: 5),
  }) : _now = now ?? DateTime.now;

  final Future<List<RadioStation>> Function() _favourites;
  final Future<List<RadioStation>> Function() _featured;
  final Stream<void> _changes;
  final DateTime Function() _now;
  final Duration featuredTtl;

  /// A slow server must not hold the car's list.
  final Duration featuredTimeout;

  List<RadioStation> _kept = const [];
  DateTime? _keptAt;

  @override
  Future<List<RadioStation>> favourites() => _favourites();

  /// The lookup in flight, shared by every caller meanwhile.
  Future<List<RadioStation>>? _lookup;

  @override
  Future<List<RadioStation>> featured() {
    final at = _keptAt;
    if (at != null && _now().difference(at) < featuredTtl) {
      return Future.value(_kept);
    }
    return _lookup ??= _fetchFeatured().whenComplete(() => _lookup = null);
  }

  Future<List<RadioStation>> _fetchFeatured() async {
    try {
      final stations = await _featured().timeout(featuredTimeout);
      if (stations.isNotEmpty) {
        _kept = stations;
        _keptAt = _now();
      }
      return stations;
    } catch (_) {
      return const [];
    }
  }

  @override
  Stream<void> get changes => _changes;
}
