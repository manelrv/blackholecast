import 'package:blackholecast/domain/file_drop.dart';

/// File-drop double: the test calls [hover] and [drop] as the native side
/// would.
class FakeFileDropSource implements FileDropSource {
  int listenCalls = 0;

  /// The paths [release] was called with, in order.
  final released = <String>[];
  void Function(bool over)? _onHover;
  void Function(List<String> paths)? _onDrop;
  void Function(List<String> paths)? _onEarly;

  @override
  void listen({
    required void Function(bool over) onHover,
    required void Function(List<String> paths) onDrop,
    void Function(List<String> paths)? onEarly,
  }) {
    listenCalls++;
    _onHover = onHover;
    _onDrop = onDrop;
    _onEarly = onEarly;
  }

  @override
  void release(String path) => released.add(path);

  void hover(bool over) => _onHover!(over);

  void drop(List<String> paths) => _onDrop!(paths);

  /// A drop that happened while the app was starting.
  void dropEarly(List<String> paths) => _onEarly!(paths);
}
