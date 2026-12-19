import 'package:blackholecast/domain/file_drop.dart';

/// File-drop double: the test calls [hover] and [drop] as the native side
/// would.
class FakeFileDropSource implements FileDropSource {
  int listenCalls = 0;

  /// The paths [release] was called with, in order.
  final released = <String>[];
  void Function(bool over)? _onHover;
  void Function(List<String> paths)? _onDrop;

  @override
  void listen({
    required void Function(bool over) onHover,
    required void Function(List<String> paths) onDrop,
  }) {
    listenCalls++;
    _onHover = onHover;
    _onDrop = onDrop;
  }

  @override
  void release(String path) => released.add(path);

  void hover(bool over) => _onHover!(over);

  void drop(List<String> paths) => _onDrop!(paths);
}
