/// Username and password for HTTP basic authentication.
class FeedCredentials {
  const FeedCredentials({required this.username, required this.password});

  final String username;
  final String password;

  /// Never prints the username or the password: tokens are often passed as
  /// the username.
  @override
  String toString() => 'FeedCredentials(username: ***, password: ***)';
}

/// The credentials written in the userinfo of [url]
/// (`https://user:password@host/feed`), percent-decoded; null when [url] has
/// none, or when its percent escapes are not valid UTF-8 (`%FF`; it never throws; the
/// fetcher turns that case into an `invalidUrl` error). A userinfo without
/// `:` is a username with an empty password.
FeedCredentials? credentialsFromUserInfo(Uri url) {
  final info = url.userInfo;
  if (info.isEmpty) return null;
  final separator = info.indexOf(':');
  final user = separator < 0 ? info : info.substring(0, separator);
  final password = separator < 0 ? '' : info.substring(separator + 1);
  try {
    return FeedCredentials(
      username: Uri.decodeComponent(user),
      password: Uri.decodeComponent(password),
    );
  } on ArgumentError {
    return null;
  } on FormatException {
    return null;
  }
}
