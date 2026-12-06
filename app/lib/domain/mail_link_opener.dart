/// Opening an email draft (S2 of `odd/tasks/error-visibility.md`).
///
/// Pure Dart: the platform implementation lives in `data/`.
library;

abstract interface class MailLinkOpener {
  /// Opens the `mailto:` link [mailto] in the user's mail app. Completes with
  /// whether a mail app took it; never throws.
  Future<bool> open(String mailto);
}
