import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../domain/data_import.dart';
import '../../domain/opml_files.dart';
import 'opml_parser.dart';

/// One opened file: reads at most [count] bytes (fewer at the end, none at
/// the end of the file), then is closed.
abstract interface class OpenedFileHandle {
  Future<Uint8List> read(int count);
  Future<void> close();
}

/// Opens [path] for reading, or returns null when it is not a regular file
/// (a directory, a device, a FIFO, a missing path). May throw.
typedef FileOpener = Future<OpenedFileHandle?> Function(String path);

Future<OpenedFileHandle?> _openRegularFile(String path) async {
  // Checked before opening: opening a FIFO for reading would wait for a
  // writer. FileStat follows links, so a link to a regular file is accepted.
  final stat = await FileStat.stat(path);
  if (stat.type != FileSystemEntityType.file) return null;
  return _RandomAccessHandle(await File(path).open());
}

class _RandomAccessHandle implements OpenedFileHandle {
  _RandomAccessHandle(this._file);

  final RandomAccessFile _file;

  @override
  Future<Uint8List> read(int count) => _file.read(count);

  @override
  Future<void> close() => _file.close();
}

/// At most this many files are read at the same time: an archive can be
/// 256 MiB, and a drop or a burst of launches must not hold many in memory.
const maxConcurrentOpenedReads = 2;

int _running = 0;
final _waiting = <Completer<void>>[];

Future<void> _acquire() {
  if (_running < maxConcurrentOpenedReads) {
    _running++;
    return Future<void>.value();
  }
  final turn = Completer<void>();
  _waiting.add(turn);
  return turn.future;
}

void _release() {
  if (_waiting.isEmpty) {
    _running--;
  } else {
    // The place passes to the next reader.
    _waiting.removeAt(0).complete();
  }
}

const _chunk = 64 * 1024;

/// Reads a file the OS gave the app by path (Windows and Linux: a
/// command-line argument or a drop) like the native bridges of the other
/// platforms: its base name and bytes, or `tooLarge` or `unreadable`. Never
/// throws.
///
/// Only a regular file is read (not a directory, device or FIFO), through one
/// opened handle and never more than the limit plus one byte (20 MiB for an
/// `.opml`, 256 MiB for a `.zip`), whatever the file does while it is read: a
/// file that grows or is replaced after being looked at cannot make the app
/// hold more. At most [maxConcurrentOpenedReads] files are read at once.
/// [open] is for tests.
Future<OpenedOpmlFile> readOpenedFile(String path, {FileOpener? open}) async {
  final name = path.substring(path.lastIndexOf(RegExp(r'[/\\]')) + 1);
  final limit = name.toLowerCase().endsWith('.zip')
      ? dataImportMaxArchiveBytes
      : opmlMaxBytes;
  await _acquire();
  try {
    final handle = await (open ?? _openRegularFile)(path);
    if (handle == null) {
      return OpenedOpmlFile(
        fileName: name,
        failure: OpenedOpmlFailure.unreadable,
      );
    }
    try {
      final bytes = BytesBuilder(copy: false);
      while (bytes.length <= limit) {
        final part = await handle.read(
          (limit + 1 - bytes.length).clamp(1, _chunk),
        );
        if (part.isEmpty) {
          return OpenedOpmlFile(fileName: name, bytes: bytes.takeBytes());
        }
        bytes.add(part);
      }
      return OpenedOpmlFile(
        fileName: name,
        failure: OpenedOpmlFailure.tooLarge,
      );
    } finally {
      try {
        await handle.close();
      } on Object {
        // Nothing to do about a failed close.
      }
    }
  } on Object {
    return OpenedOpmlFile(
      fileName: name,
      failure: OpenedOpmlFailure.unreadable,
    );
  } finally {
    _release();
  }
}
