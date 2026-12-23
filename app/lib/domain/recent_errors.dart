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

  /// One of [recentErrorKinds].
  final String kind;

  /// A short token (see [isValidErrorCode]) from a typed field such as the
  /// code of a `PlayerException`.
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

/// The kinds an entry can have: a fixed list of names chosen by us, so no
/// exception can put its own text in the record. `Error`, `Exception` and
/// `Other` are the catch-alls (see `errorKind` in `data/errors/error_kind.dart`).
const recentErrorKinds = <String>{
  'AudioConnectionLost',
  'AudioStartTimeout',
  'LocalFileUnavailable',
  'PlayerException',
  'PlayerInterruptedException',
  'NativeEngineError',
  'PlatformException',
  'MissingPluginException',
  'FormatException',
  'StateError',
  'ArgumentError',
  'RangeError',
  'TypeError',
  'NoSuchMethodError',
  'UnsupportedError',
  'UnimplementedError',
  'AssertionError',
  'TimeoutException',
  'SocketException',
  'HttpException',
  'HandshakeException',
  'TlsException',
  'FileSystemException',
  'ClientException',
  'OutOfMemoryError',
  'StackOverflowError',
  'ConcurrentModificationError',
  'Error',
  'Exception',
  'Other',
};

/// The kind of anything that is not in [recentErrorKinds].
const otherErrorKind = 'Other';

final _codePattern = RegExp(r'^[A-Za-z0-9_-]{1,16}$');

/// Whether [code] is a short token: 1 to 16 letters, digits, `_` or `-`.
bool isValidErrorCode(String code) => _codePattern.hasMatch(code);
