/// Opening a web address outside the app (D23, S3: the creator support link).
///
/// Pure Dart: the platform implementation lives outside `domain/`.
library;

abstract interface class ExternalLinkOpener {
  /// Opens [url] in the system browser, character for character as given (no
  /// parsing and re-writing that could change its spelling). Completes with
  /// whether it was opened; never throws.
  Future<bool> open(String url);
}

/// Where no opener is wired: nothing opens.
class UnavailableExternalLinkOpener implements ExternalLinkOpener {
  const UnavailableExternalLinkOpener();

  @override
  Future<bool> open(String url) async => false;
}
