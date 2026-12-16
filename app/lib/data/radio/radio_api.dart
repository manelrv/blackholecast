import '../../domain/radio_station.dart';
import '../../domain/search_repository.dart';

/// The radio catalogue behind our server (`/v1/radio/*`, live radio D52).
///
/// Failures are [SearchException]s, like the Podcast Index proxy's: the text
/// of a query never appears in one.
abstract interface class RadioApi {
  /// Stations whose name matches [query], most popular first, at most
  /// [limit] (1..50). [country] is an ISO 3166-1 alpha-2 code, [language] a
  /// code or name.
  Future<List<RadioStation>> search(
    String query, {
    String? country,
    String? language,
    int limit = 20,
  });

  /// The featured stations of [country]: the curated ones first, then the
  /// popular ones; stations in [language] first inside each part.
  Future<List<RadioStation>> featured({
    required String country,
    String? language,
    int limit = 30,
  });

  /// One station by id; null when the server does not know it.
  Future<RadioStation?> station(String id);
}

/// [RadioApi] for a build without a server: every call fails as not
/// configured.
class UnconfiguredRadioApi implements RadioApi {
  const UnconfiguredRadioApi();

  static Never _fail() => throw const SearchException(
    SearchErrorKind.notConfigured,
    'no server is configured',
  );

  @override
  Future<List<RadioStation>> search(
    String query, {
    String? country,
    String? language,
    int limit = 20,
  }) async => _fail();

  @override
  Future<List<RadioStation>> featured({
    required String country,
    String? language,
    int limit = 30,
  }) async => _fail();

  @override
  Future<RadioStation?> station(String id) async => _fail();
}
