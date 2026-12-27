import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:blackholecast/data/opml/opened_file_reader.dart';
import 'package:blackholecast/data/opml/opml_parser.dart';
import 'package:blackholecast/domain/data_import.dart';
import 'package:blackholecast/domain/opml_files.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('opened_file_'));
  tearDown(() => dir.deleteSync(recursive: true));

  File sparse(String name, int length) {
    final file = File('${dir.path}/$name')..createSync();
    final raf = file.openSync(mode: FileMode.write);
    raf.truncateSync(length);
    raf.closeSync();
    return file;
  }

  test('reads the bytes and names the file by its base name', () async {
    final file = File('${dir.path}/Podcasts.opml')
      ..writeAsStringSync('<opml/>');
    final opened = await readOpenedFile(file.path);
    expect(opened.fileName, 'Podcasts.opml');
    expect(opened.bytes, '<opml/>'.codeUnits);
    expect(opened.failure, isNull);
    expect(opened.audio, isFalse);
  });

  test('an .opml over the OPML limit is tooLarge and is not read', () async {
    final opened = await readOpenedFile(
      sparse('big.opml', opmlMaxBytes + 1).path,
    );
    expect(opened.bytes, isNull);
    expect(opened.failure, OpenedOpmlFailure.tooLarge);
  });

  test('a .zip is held to the archive limit, not the OPML one', () async {
    final ok = await readOpenedFile(sparse('a.zip', opmlMaxBytes + 1).path);
    expect(ok.failure, isNull);
    expect(ok.bytes, hasLength(opmlMaxBytes + 1));
    final big = await readOpenedFile(
      sparse('b.zip', dataImportMaxArchiveBytes + 1).path,
    );
    expect(big.bytes, isNull);
    expect(big.failure, OpenedOpmlFailure.tooLarge);
  });

  test('a missing file is unreadable, with its name', () async {
    final opened = await readOpenedFile('${dir.path}/gone.opml');
    expect(opened.fileName, 'gone.opml');
    expect(opened.bytes, isNull);
    expect(opened.failure, OpenedOpmlFailure.unreadable);
  });

  test('a directory is unreadable, not read', () async {
    final sub = Directory('${dir.path}/folder.opml')..createSync();
    final opened = await readOpenedFile(sub.path);
    expect(opened.bytes, isNull);
    expect(opened.failure, OpenedOpmlFailure.unreadable);
  });

  test('a file that keeps growing is cut at the limit plus one byte, '
      'whatever its size said', () async {
    final handle = _EndlessHandle();
    final opened = await readOpenedFile('big.opml', open: (_) async => handle);
    expect(opened.failure, OpenedOpmlFailure.tooLarge);
    expect(handle.served, opmlMaxBytes + 1);
    expect(handle.closed, isTrue);
  });

  test('a file replaced by a non-file at open time is unreadable', () async {
    final opened = await readOpenedFile('x.opml', open: (_) async => null);
    expect(opened.failure, OpenedOpmlFailure.unreadable);
  });

  test('a read that throws is unreadable and the handle is closed', () async {
    final handle = _FailingHandle();
    final opened = await readOpenedFile('x.opml', open: (_) async => handle);
    expect(opened.failure, OpenedOpmlFailure.unreadable);
    expect(handle.closed, isTrue);
  });

  test('at most two files are read at the same time', () async {
    var running = 0;
    var peak = 0;
    final gates = <Completer<void>>[];
    Future<OpenedFileHandle?> open(String path) async => _SlowHandle(() async {
      running++;
      peak = peak < running ? running : peak;
      final gate = Completer<void>();
      gates.add(gate);
      await gate.future;
      running--;
    });
    final results = [
      for (var i = 0; i < 5; i++) readOpenedFile('f$i.opml', open: open),
    ];
    for (var i = 0; i < 20 && gates.length < 5; i++) {
      await pumpEventQueue();
      for (final gate in gates.where((g) => !g.isCompleted)) {
        gate.complete();
      }
    }
    final opened = await Future.wait(results);
    expect(opened.every((o) => o.failure == null), isTrue);
    expect(peak, lessThanOrEqualTo(maxConcurrentOpenedReads));
  });
}

class _EndlessHandle implements OpenedFileHandle {
  int served = 0;
  bool closed = false;

  @override
  Future<Uint8List> read(int count) async {
    served += count;
    return Uint8List(count);
  }

  @override
  Future<void> close() async => closed = true;
}

class _FailingHandle implements OpenedFileHandle {
  bool closed = false;

  @override
  Future<Uint8List> read(int count) => throw const FileSystemException('x');

  @override
  Future<void> close() async => closed = true;
}

/// One short read after [_onRead] finishes, then the end.
class _SlowHandle implements OpenedFileHandle {
  _SlowHandle(this._onRead);

  final Future<void> Function() _onRead;
  bool _done = false;

  @override
  Future<Uint8List> read(int count) async {
    if (_done) return Uint8List(0);
    _done = true;
    await _onRead();
    return Uint8List.fromList([1]);
  }

  @override
  Future<void> close() async {}
}
