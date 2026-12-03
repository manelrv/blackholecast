import 'package:background_downloader/background_downloader.dart';
import 'package:blackholecast/data/downloads/background_downloader.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/downloader.dart';
import 'package:flutter_test/flutter_test.dart';

/// The mapping from `background_downloader` reports to the domain; nothing
/// here touches a platform channel.
void main() {
  final task = DownloadTask(taskId: 't1', url: 'https://x.example.com/a.mp3');

  group('status updates', () {
    DownloaderUpdate? map(TaskStatus s, [TaskException? e]) =>
        downloaderUpdateFor(TaskStatusUpdate(task, s, e));

    test('plain statuses', () {
      expect(map(TaskStatus.enqueued)!.status, DownloaderStatus.enqueued);
      expect(map(TaskStatus.running)!.status, DownloaderStatus.running);
      expect(map(TaskStatus.paused)!.status, DownloaderStatus.paused);
      expect(map(TaskStatus.complete)!.status, DownloaderStatus.complete);
      expect(map(TaskStatus.canceled)!.status, DownloaderStatus.canceled);
      expect(map(TaskStatus.enqueued)!.taskId, 't1');
    });

    test('waiting to retry counts as running', () {
      expect(map(TaskStatus.waitingToRetry)!.status, DownloaderStatus.running);
    });

    test('not found fails with notFound', () {
      final u = map(TaskStatus.notFound)!;
      expect(u.status, DownloaderStatus.failed);
      expect(u.failure, DownloadFailure.notFound);
    });

    test('desktop engine: a network error is not a storage error', () {
      // On desktop the engine reports every dart:io IOException as a file
      // system one; the text starts with the exception's type. A TLS
      // handshake that fails (a root certificate Windows has not installed
      // yet) or a socket that drops is the network, not the disk.
      DownloadFailure? of(String text) =>
          map(TaskStatus.failed, TaskFileSystemException(text))!.failure;
      expect(
        of(
          'HandshakeException: Handshake error in client (OS Error: '
          'CERTIFICATE_VERIFY_FAILED: self signed certificate in certificate '
          'chain)',
        ),
        DownloadFailure.network,
      );
      expect(
        of('SocketException: Connection reset by peer'),
        DownloadFailure.network,
      );
      expect(
        of('TlsException: Failure trusting builtin roots'),
        DownloadFailure.network,
      );
      expect(
        of('PathAccessException: Cannot open file, path = x'),
        DownloadFailure.storage,
      );
      expect(
        of('FileSystemException: No space left on device'),
        DownloadFailure.storage,
      );
    });

    test('failures keep a reason', () {
      DownloadFailure? of(TaskException e) =>
          map(TaskStatus.failed, e)!.failure;
      expect(of(TaskConnectionException('x')), DownloadFailure.network);
      expect(of(TaskFileSystemException('x')), DownloadFailure.storage);
      expect(of(TaskHttpException('x', 500)), DownloadFailure.server);
      expect(of(TaskHttpException('x', 404)), DownloadFailure.notFound);
      expect(of(TaskUrlException('x')), DownloadFailure.unknown);
      expect(map(TaskStatus.failed)!.failure, DownloadFailure.unknown);
    });
  });

  group('the final response is kept', () {
    test('status code and Content-Range of a completion', () {
      final u = downloaderUpdateFor(
        TaskStatusUpdate(task, TaskStatus.complete, null, null, {
          'Content-Range': 'bytes 0-99/1000',
          'content-type': 'audio/mpeg',
        }, 206),
      )!;
      expect(u.status, DownloaderStatus.complete);
      expect(u.httpStatus, 206);
      expect(u.contentRange, 'bytes 0-99/1000');
    });

    test('the header name is case-insensitive', () {
      final u = downloaderUpdateFor(
        TaskStatusUpdate(task, TaskStatus.complete, null, null, {
          'content-range': 'bytes 5-9/10',
        }, 206),
      )!;
      expect(u.contentRange, 'bytes 5-9/10');
    });

    test('a plain 200 has no range', () {
      final u = downloaderUpdateFor(
        TaskStatusUpdate(task, TaskStatus.complete, null, null, {}, 200),
      )!;
      expect(u.httpStatus, 200);
      expect(u.contentRange, isNull);
    });

    test('an update without a response leaves both null', () {
      final u = downloaderUpdateFor(
        TaskStatusUpdate(task, TaskStatus.complete),
      )!;
      expect(u.httpStatus, isNull);
      expect(u.contentRange, isNull);
    });
  });

  group('Content-Length of the final response', () {
    DownloaderUpdate map(Map<String, String> headers) => downloaderUpdateFor(
      TaskStatusUpdate(task, TaskStatus.complete, null, null, headers, 200),
    )!;

    test('a numeric Content-Length is kept, any header case', () {
      expect(map({'Content-Length': '1000'}).contentLength, 1000);
      expect(map({'content-length': '0'}).contentLength, 0);
      expect(map({'CONTENT-LENGTH': ' 42 '}).contentLength, 42);
    });

    test('absent, malformed, negative or huge values are null', () {
      expect(map({}).contentLength, isNull);
      for (final bad in [
        'abc',
        '-5',
        '10x',
        '',
        '1e3',
        '1,000',
        '99999999999999999999999',
      ]) {
        expect(map({'content-length': bad}).contentLength, isNull, reason: bad);
      }
    });

    test('it comes with the status code and the range', () {
      final u = map({'Content-Length': '10', 'Content-Range': 'bytes 0-9/10'});
      expect(u.httpStatus, 200);
      expect(u.contentRange, 'bytes 0-9/10');
      expect(u.contentLength, 10);
    });
  });

  group('progress updates', () {
    test('progress and expected size', () {
      final u = downloaderUpdateFor(TaskProgressUpdate(task, 0.5, 2000))!;
      expect(u.status, DownloaderStatus.running);
      expect(u.progress, 0.5);
      expect(u.expectedBytes, 2000);
    });

    test('unknown size is null', () {
      expect(
        downloaderUpdateFor(TaskProgressUpdate(task, 0.2))!.expectedBytes,
        isNull,
      );
    });

    test('negative markers are not progress', () {
      for (final p in [
        progressFailed,
        progressCanceled,
        progressWaitingToRetry,
        progressPaused,
      ]) {
        expect(downloaderUpdateFor(TaskProgressUpdate(task, p)), isNull);
      }
    });
  });

  test('records map like updates', () {
    final r = downloaderRecordFor(
      TaskRecord(task, TaskStatus.running, 0.4, 500),
    );
    expect(r.taskId, 't1');
    expect(r.status, DownloaderStatus.running);
    expect(r.progress, 0.4);
    expect(r.expectedBytes, 500);
    final failed = downloaderRecordFor(
      TaskRecord(
        task,
        TaskStatus.failed,
        progressFailed,
        -1,
        TaskConnectionException('x'),
      ),
    );
    expect(failed.status, DownloaderStatus.failed);
    expect(failed.failure, DownloadFailure.network);
    expect(failed.progress, isNull);
  });

  group('live tasks (the dependency no longer reschedules killed ones)', () {
    TaskRecord record(String id, TaskStatus status) => TaskRecord(
      DownloadTask(taskId: id, url: 'https://x.example.com/$id'),
      status,
      0,
      -1,
    );

    test('a pending record with a native task is alive', () {
      final live = liveTaskUpdates(
        [record('a', TaskStatus.running), record('b', TaskStatus.enqueued)],
        {'a', 'b'},
      );
      expect(live.map((u) => u.taskId), ['a', 'b']);
    });

    test('a pending record the OS killed is not listed', () {
      final live = liveTaskUpdates(
        [
          record('a', TaskStatus.running),
          record('b', TaskStatus.enqueued),
          record('c', TaskStatus.waitingToRetry),
        ],
        {'a'},
      );
      expect(live.map((u) => u.taskId), ['a']);
    });

    test(
      'an id the native queue lists without a record counts as enqueued',
      () {
        final live = liveTaskUpdates(
          [record('a', TaskStatus.running)],
          {'a', 'n'},
        );
        expect(live.map((u) => u.taskId), ['a', 'n']);
        final n = live.last;
        expect(n.status, DownloaderStatus.enqueued);
      },
    );

    test('a paused record is alive only if the native queue lists it', () {
      final listed = liveTaskUpdates([record('p', TaskStatus.paused)], {'p'});
      expect(listed.single.status, DownloaderStatus.paused);
      final unlisted = liveTaskUpdates([
        record('p', TaskStatus.paused),
      ], <String>{});
      expect(unlisted, isEmpty);
    });

    test('finished records are always listed', () {
      final live = liveTaskUpdates([
        record('c', TaskStatus.complete),
        record('f', TaskStatus.failed),
        record('n', TaskStatus.notFound),
        record('x', TaskStatus.canceled),
      ], <String>{});
      expect(live.map((u) => u.status), [
        DownloaderStatus.complete,
        DownloaderStatus.failed,
        DownloaderStatus.failed,
        DownloaderStatus.canceled,
      ]);
    });
  });
}
