import 'package:blackholecast/domain/file_drop.dart';

/// File-drop double: the test calls [hover] and [drop] as the native side
/// would. Each path gets the next delivery token, kept in [delivered].
class FakeFileDropSource implements FileDropSource {
  /// Delivered to `onEarly` inside [listen], as a drop that waited for Dart
  /// is on a cold start: before the shell has had its first frame.
  List<String>? earlyOnListen;

  int listenCalls = 0;

  /// The tokens [release] was called with, in order.
  final released = <int>[];

  /// Every file handed over, in order, with its token.
  final delivered = <DroppedFile>[];

  var _nextToken = 1;
  void Function(bool over)? _onHover;
  void Function(List<DroppedFile> files)? _onDrop;
  void Function(List<DroppedFile> files)? _onEarly;
  void Function(DropIssue issue, int count)? _onIssue;

  List<DroppedFile> _deliver(List<String> paths) {
    final files = [
      for (final path in paths) DroppedFile(path: path, token: _nextToken++),
    ];
    delivered.addAll(files);
    return files;
  }

  /// The token of the [n]th (from 0) delivery of [path].
  int tokenOf(String path, [int n = 0]) =>
      delivered.where((f) => f.path == path).elementAt(n).token;

  @override
  void listen({
    required void Function(bool over) onHover,
    required void Function(List<DroppedFile> files) onDrop,
    void Function(List<DroppedFile> files)? onEarly,
    void Function(DropIssue issue, int count)? onIssue,
  }) {
    listenCalls++;
    _onIssue = onIssue;
    _onHover = onHover;
    _onDrop = onDrop;
    _onEarly = onEarly;
    final early = earlyOnListen;
    if (early != null) onEarly!(_deliver(early));
  }

  @override
  void release(int token) => released.add(token);

  void hover(bool over) => _onHover!(over);

  void drop(List<String> paths) => _onDrop!(_deliver(paths));

  /// Native code could not hand over (all of) a drop.
  void issue(DropIssue issue, [int count = 0]) => _onIssue!(issue, count);

  /// A drop that happened while the app was starting.
  void dropEarly(List<String> paths) => _onEarly!(_deliver(paths));
}
