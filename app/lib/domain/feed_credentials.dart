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
