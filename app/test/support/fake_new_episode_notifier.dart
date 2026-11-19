import 'package:blackholecast/domain/background_refresh.dart';

/// Records what would be shown; the permission answer is configurable.
class FakeNewEpisodeNotifier implements NewEpisodeNotifier {
  FakeNewEpisodeNotifier({this.permission = true});

  /// What [requestPermission] answers.
  bool permission;

  /// Error thrown by [requestPermission], when set.
  Object? permissionFailure;

  /// Error thrown by [show], when set.
  Object? showFailure;

  int permissionRequests = 0;
  final shown = <NewEpisodeNotification>[];

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    final failure = permissionFailure;
    if (failure != null) throw failure;
    return permission;
  }

  @override
  Future<void> show(NewEpisodeNotification notification) async {
    final failure = showFailure;
    if (failure != null) throw failure;
    shown.add(notification);
  }
}
