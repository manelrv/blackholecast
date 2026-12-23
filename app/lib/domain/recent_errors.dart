/// Recent errors (S15 and S16 of `odd/tasks/launch-fixes.md`): what went wrong
/// on this device lately, as a type name and a short code only, so "Report a
/// problem" can list it. Nothing here ever holds a message, URL, title or
/// path, and nothing leaves the device except in the email the user reads and
/// sends (S21).
library;

/// Most entries kept.
const maxRecentErrors = 20;

/// Entries older than this are dropped.
const recentErrorsMaxAge = Duration(days: 7);

/// Where an error came from: the app's own code or the audio player.
enum ErrorSource { app, player }

/// One recorded error.
class RecentError {
  const RecentError({
    required this.time,
    required this.source,
    required this.kind,
    this.code,
  });

  /// UTC.
  final DateTime time;
  final ErrorSource source;

  /// A type name, see [errorKind].
  final String kind;

  /// A short token such as a platform error code, see [errorCode].
  final String? code;

  @override
  bool operator ==(Object other) =>
      other is RecentError &&
      other.time == time &&
      other.source == source &&
      other.kind == kind &&
      other.code == code;

  @override
  int get hashCode => Object.hash(time, source, kind, code);

  @override
  String toString() => 'RecentError($time, ${source.name}, $kind, $code)';
}

/// The local record of recent errors. Implementations never throw: a
/// failure to record or read is not worth a second error.
abstract interface class RecentErrorStore {
  /// Adds an error stamped with the current time.
  Future<void> record({
    required ErrorSource source,
    required String kind,
    String? code,
  });

  /// The kept errors, newest first.
  Future<List<RecentError>> recent();
}

/// The type name of [error], safe to store: letters, digits, `_` and `$`
/// only (no generic arguments), at most 64 characters.
String errorKind(Object error) =>
    sanitizeErrorKind(error.runtimeType.toString());

/// [kind] reduced to what [errorKind] allows; `Unknown` when nothing is left.
String sanitizeErrorKind(String kind) {
  final base = kind.split('<').first;
  final clean = base.replaceAll(RegExp(r'[^A-Za-z0-9_$]'), '');
  if (clean.isEmpty) return 'Unknown';
  return clean.length > 64 ? clean.substring(0, 64) : clean;
}

/// [code] reduced to letters, digits, `_` and `-`, at most 16 characters;
/// null when nothing is left.
String? sanitizeErrorCode(String? code) {
  if (code == null) return null;
  final clean = code.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');
  if (clean.isEmpty) return null;
  return clean.length > 16 ? clean.substring(0, 16) : clean;
}
