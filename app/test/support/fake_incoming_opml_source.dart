import 'package:blackholecast/domain/opml_files.dart';

/// Incoming-file double: [pending] arrives when the app starts listening (a
/// cold start) and is then cleared; [open] is a file opened while running.
class FakeIncomingOpmlSource implements IncomingOpmlSource {
  FakeIncomingOpmlSource({List<OpenedOpmlFile>? pending})
    : pending = pending ?? [];

  final List<OpenedOpmlFile> pending;
  int listenCalls = 0;
  void Function(OpenedOpmlFile)? _onFile;

  @override
  void listen(void Function(OpenedOpmlFile file) onFile) {
    listenCalls++;
    _onFile = onFile;
    final first = List.of(pending);
    pending.clear();
    first.forEach(onFile);
  }

  void open(OpenedOpmlFile file) => _onFile!(file);
}
