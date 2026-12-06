import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:blackholecast/data/transcription/http_model_manager.dart';
import 'package:blackholecast/domain/network_status.dart';
import 'package:blackholecast/domain/transcription_model.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_device_storage.dart';
import '../../support/fake_model_server.dart';
import '../../support/fake_network_status.dart';

const margin = 1000;

void main() {
  late Directory dir;
  late Uint8List bytes;
  late TranscriptionModel model;
  late FakeModelServer server;
  late FakeNetworkStatus network;
  late FakeDeviceStorage storage;
  var allowMobile = false;
  final managers = <HttpModelManager>[];

  HttpModelManager build({int? window}) {
    final manager = HttpModelManager(
      directory: () async => dir,
      client: server,
      network: network,
      allowMobileData: () async => allowMobile,
      storage: storage,
      models: [model],
      freeSpaceMargin: margin,
      stallTimeout: const Duration(seconds: 5),
      rangeWindow: window ?? 8 * 1024 * 1024,
    );
    managers.add(manager);
    return manager;
  }

  File finalFile() => File('${dir.path}/${model.fileName}');
  File partFile() => File('${dir.path}/${model.fileName}.part');

  setUp(() {
    dir = Directory.systemTemp.createTempSync('bhc_models_test');
    bytes = Uint8List.fromList(
      List.generate(300000, (i) => (i * 31 + 7) & 255),
    );
    model = TranscriptionModel(
      id: TranscriptionModelId.standard,
      fileName: 'ggml-test.bin',
      urlString: 'https://example.test/models/ggml-test.bin',
      bytes: bytes.length,
      sha256: crypto.sha256.convert(bytes).toString(),
      minutesPerHour: 6,
      warmsDevice: false,
      recommendedForCatalan: false,
    );
    server = FakeModelServer(bytes);
    network = FakeNetworkStatus();
    storage = FakeDeviceStorage();
    allowMobile = false;
  });

  tearDown(() async {
    for (final m in managers) {
      await m.dispose();
    }
    managers.clear();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('downloads, verifies and marks ready; only one GET goes out', () async {
    final manager = build();
    await manager.start();
    expect(manager.status(model.id).phase, ModelPhase.absent);
    final seen = <ModelPhase>[];
    final sub = manager.watch().listen((m) => seen.add(m[model.id]!.phase));
    await manager.download(model.id);
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();

    expect(manager.status(model.id), const ModelStatus.ready());
    expect(manager.pathOf(model.id), finalFile().path);
    expect(finalFile().readAsBytesSync(), bytes);
    expect(partFile().existsSync(), isFalse);
    expect(
      seen,
      containsAllInOrder([
        ModelPhase.absent,
        ModelPhase.downloading,
        ModelPhase.verifying,
        ModelPhase.ready,
      ]),
    );
    expect(server.requests, hasLength(1));
    final request = server.requests.single;
    expect(request.method, 'GET');
    expect(request.url, model.url);
    expect(request.headers.containsKey('authorization'), isFalse);
    expect(request.headers.containsKey('cookie'), isFalse);
  });

  test('progress grows with the bytes received', () async {
    final manager = build();
    await manager.start();
    final received = <int>[];
    final sub = manager.watch().listen((m) {
      final status = m[model.id]!;
      if (status.phase == ModelPhase.downloading) {
        received.add(status.receivedBytes);
      }
    });
    await manager.download(model.id);
    await sub.cancel();
    expect(received, isNotEmpty);
    expect(received, orderedEquals([...received]..sort()));
    expect(received.last, bytes.length);
  });

  test('the directory and the model are excluded from backup', () async {
    final manager = build();
    await manager.start();
    await manager.download(model.id);
    expect(storage.excluded, contains(dir.path));
    expect(storage.excluded, contains(finalFile().path));
  });

  test('a ready model is found again after a restart', () async {
    await build().download(model.id);
    final again = build();
    await again.start();
    expect(again.status(model.id), const ModelStatus.ready());
    expect(again.pathOf(model.id), finalFile().path);
  });

  test(
    'an interrupted download pauses with its bytes and resumes with Range',
    () async {
      server.interruptAfter = 100000;
      final manager = build();
      await manager.start();
      await manager.download(model.id);

      var status = manager.status(model.id);
      expect(status.phase, ModelPhase.paused);
      expect(status.failure, ModelFailure.network);
      expect(status.receivedBytes, 100000);
      expect(partFile().lengthSync(), 100000);
      expect(finalFile().existsSync(), isFalse);
      expect(manager.pathOf(model.id), isNull);

      server.interruptAfter = null;
      await manager.download(model.id);
      status = manager.status(model.id);
      expect(status, const ModelStatus.ready());
      expect(server.requests.last.headers['range'], 'bytes=100000-299999');
      expect(finalFile().readAsBytesSync(), bytes);
      expect(partFile().existsSync(), isFalse);
    },
  );

  test('a partial file is picked up by a new manager as paused', () async {
    server.interruptAfter = 100000;
    await build().download(model.id);
    final again = build();
    await again.start();
    final status = again.status(model.id);
    expect(status.phase, ModelPhase.paused);
    expect(status.receivedBytes, 100000);
    expect(status.failure, isNull);
    server.interruptAfter = null;
    await again.download(model.id);
    expect(again.status(model.id), const ModelStatus.ready());
    expect(server.requests.last.headers['range'], 'bytes=100000-299999');
  });

  test('a server that ignores Range restarts from zero', () async {
    server.interruptAfter = 100000;
    final manager = build();
    await manager.start();
    await manager.download(model.id);
    server
      ..interruptAfter = null
      ..ignoreRange = true;
    await manager.download(model.id);
    expect(manager.status(model.id), const ModelStatus.ready());
    expect(finalFile().readAsBytesSync(), bytes);
  });

  test('a 416 on resume drops the partial and starts again', () async {
    partFile()
      ..createSync(recursive: true)
      ..writeAsBytesSync(Uint8List(bytes.length + 10));
    final manager = build();
    await manager.start();
    await manager.download(model.id);
    expect(manager.status(model.id), const ModelStatus.ready());
    expect(finalFile().readAsBytesSync(), bytes);
  });

  test('a body that ends short pauses and keeps what arrived', () async {
    server.endAfter = 150000;
    final manager = build();
    await manager.start();
    await manager.download(model.id);
    final status = manager.status(model.id);
    expect(status.phase, ModelPhase.paused);
    expect(status.failure, ModelFailure.network);
    expect(status.receivedBytes, 150000);
    expect(finalFile().existsSync(), isFalse);
  });

  test('a corrupt file is rejected, deleted and reported', () async {
    final bad = Uint8List.fromList(bytes)..[1234] ^= 0xff;
    server.bytes = bad;
    final manager = build();
    await manager.start();
    await manager.download(model.id);
    final status = manager.status(model.id);
    expect(status.phase, ModelPhase.absent);
    expect(status.failure, ModelFailure.corrupt);
    expect(finalFile().existsSync(), isFalse);
    expect(partFile().existsSync(), isFalse);
    expect(manager.pathOf(model.id), isNull);

    // Trying again against a good server works.
    server.bytes = bytes;
    await manager.download(model.id);
    expect(manager.status(model.id), const ModelStatus.ready());
  });

  test('a server that sends more than the size is corrupt', () async {
    server.bytes = Uint8List.fromList([...bytes, 1, 2, 3]);
    final manager = build();
    await manager.start();
    await manager.download(model.id);
    expect(manager.status(model.id).failure, ModelFailure.corrupt);
    expect(partFile().existsSync(), isFalse);
    expect(finalFile().existsSync(), isFalse);
  });

  test('a final file of the wrong size is never trusted', () async {
    finalFile()
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3]);
    final manager = build();
    await manager.start();
    expect(manager.status(model.id).phase, ModelPhase.absent);
    expect(manager.pathOf(model.id), isNull);
    expect(finalFile().existsSync(), isFalse);
  });

  test('not enough free space: no request, no file, clear failure', () async {
    storage.free = bytes.length + margin - 1;
    final manager = build();
    await manager.start();
    await manager.download(model.id);
    final status = manager.status(model.id);
    expect(status.phase, ModelPhase.absent);
    expect(status.failure, ModelFailure.insufficientSpace);
    expect(status.neededBytes, bytes.length + margin);
    expect(server.requests, isEmpty);
    expect(partFile().existsSync(), isFalse);
  });

  test('exactly size plus margin is enough', () async {
    storage.free = bytes.length + margin;
    final manager = build();
    await manager.start();
    await manager.download(model.id);
    expect(manager.status(model.id), const ModelStatus.ready());
  });

  test('unknown free space does not block', () async {
    storage.free = null;
    final manager = build();
    await manager.start();
    await manager.download(model.id);
    expect(manager.status(model.id), const ModelStatus.ready());
  });

  test('a resume only needs the bytes still missing', () async {
    server.interruptAfter = 100000;
    final manager = build();
    await manager.start();
    await manager.download(model.id);
    server.interruptAfter = null;
    storage.free = (bytes.length - 100000) + margin;
    await manager.download(model.id);
    expect(manager.status(model.id), const ModelStatus.ready());
  });

  test('on mobile data with the switch off: refused, nothing sent', () async {
    network.set(NetworkType.mobile);
    final manager = build();
    await manager.start();
    await manager.download(model.id);
    final status = manager.status(model.id);
    expect(status.phase, ModelPhase.absent);
    expect(status.failure, ModelFailure.wifiRequired);
    expect(server.requests, isEmpty);
  });

  test(
    'on mobile data with "Download using mobile data" on: goes ahead',
    () async {
      network.set(NetworkType.mobile);
      allowMobile = true;
      final manager = build();
      await manager.start();
      await manager.download(model.id);
      expect(manager.status(model.id), const ModelStatus.ready());
    },
  );

  test('no connection: refused, nothing sent', () async {
    network.set(NetworkType.none);
    final manager = build();
    await manager.start();
    await manager.download(model.id);
    expect(manager.status(model.id).failure, ModelFailure.noNetwork);
    expect(server.requests, isEmpty);
  });

  test('switching to mobile data mid-download pauses it', () async {
    server.gate = Completer<void>();
    final manager = build();
    await manager.start();
    final done = manager.download(model.id);
    await server.firstChunk.future;
    network.set(NetworkType.mobile);
    await done;
    final status = manager.status(model.id);
    expect(status.phase, ModelPhase.paused);
    expect(status.failure, ModelFailure.wifiRequired);
    expect(partFile().lengthSync(), status.receivedBytes);
  });

  test('server errors fail without leaving files', () async {
    server.failWith = 404;
    final manager = build();
    await manager.start();
    await manager.download(model.id);
    final status = manager.status(model.id);
    expect(status.phase, ModelPhase.absent);
    expect(status.failure, ModelFailure.server);
    expect(partFile().existsSync(), isFalse);
  });

  test('cancel stops the download and discards the partial file', () async {
    server.gate = Completer<void>();
    final manager = build();
    await manager.start();
    final done = manager.download(model.id);
    await server.firstChunk.future;
    await manager.cancel(model.id);
    await done;
    expect(manager.status(model.id), const ModelStatus.absent());
    expect(partFile().existsSync(), isFalse);
    expect(finalFile().existsSync(), isFalse);
  });

  test('cancel of a paused download discards it too', () async {
    server.interruptAfter = 100000;
    final manager = build();
    await manager.start();
    await manager.download(model.id);
    await manager.cancel(model.id);
    expect(manager.status(model.id), const ModelStatus.absent());
    expect(partFile().existsSync(), isFalse);
  });

  test('delete removes the model; other files stay', () async {
    final other = File('${dir.path}/something-else.txt')
      ..writeAsStringSync('keep');
    final manager = build();
    await manager.start();
    await manager.download(model.id);
    await manager.delete(model.id);
    expect(manager.status(model.id), const ModelStatus.absent());
    expect(manager.pathOf(model.id), isNull);
    expect(finalFile().existsSync(), isFalse);
    expect(other.readAsStringSync(), 'keep');
  });

  test('delete while downloading cancels and removes everything', () async {
    server.gate = Completer<void>();
    final manager = build();
    await manager.start();
    final done = manager.download(model.id);
    await server.firstChunk.future;
    await manager.delete(model.id);
    await done;
    expect(manager.status(model.id), const ModelStatus.absent());
    expect(partFile().existsSync(), isFalse);
  });

  test('a deleted model can be downloaded again', () async {
    final manager = build();
    await manager.start();
    await manager.download(model.id);
    await manager.delete(model.id);
    await manager.download(model.id);
    expect(manager.status(model.id), const ModelStatus.ready());
    expect(server.requests, hasLength(2));
  });

  test('two download calls for one model share one transfer', () async {
    final manager = build();
    await manager.start();
    await Future.wait([manager.download(model.id), manager.download(model.id)]);
    expect(server.requests, hasLength(1));
    expect(manager.status(model.id), const ModelStatus.ready());
  });

  test('downloading a ready model sends nothing', () async {
    final manager = build();
    await manager.start();
    await manager.download(model.id);
    await manager.download(model.id);
    expect(server.requests, hasLength(1));
  });

  group('Range windows', () {
    List<String?> ranges() => [
      for (final r in server.requests) r.headers['range'],
    ];

    test('are requested in order, each with its own range', () async {
      final manager = build(window: 128000);
      await manager.start();
      await manager.download(model.id);
      expect(ranges(), [
        'bytes=0-127999',
        'bytes=128000-255999',
        'bytes=256000-299999',
      ]);
      expect(manager.status(model.id), const ModelStatus.ready());
      expect(finalFile().readAsBytesSync(), bytes);
      expect(partFile().existsSync(), isFalse);
    });

    test('a window is read to its end before the next is asked', () async {
      final manager = build(window: 100000);
      await manager.start();
      server.gate = Completer<void>();
      final done = manager.download(model.id);
      await server.firstChunk.future;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(server.requests, hasLength(1));
      server.gate!.complete();
      await done;
      expect(server.requests, hasLength(3));
    });

    test('resume from a partial file starts at its end', () async {
      partFile()
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes.sublist(0, 100000));
      final manager = build(window: 100000);
      await manager.start();
      await manager.download(model.id);
      expect(ranges(), ['bytes=100000-199999', 'bytes=200000-299999']);
      expect(manager.status(model.id), const ModelStatus.ready());
      expect(finalFile().readAsBytesSync(), bytes);
    });

    test('a server that answers 200 is read as one stream', () async {
      server.ignoreRange = true;
      final manager = build(window: 100000);
      await manager.start();
      await manager.download(model.id);
      expect(server.requests, hasLength(1));
      expect(manager.status(model.id), const ModelStatus.ready());
      expect(finalFile().readAsBytesSync(), bytes);
    });

    test('the checksum is still verified', () async {
      server.bytes = Uint8List.fromList(bytes)..[250000] ^= 0xff;
      final manager = build(window: 100000);
      await manager.start();
      await manager.download(model.id);
      expect(manager.status(model.id).failure, ModelFailure.corrupt);
      expect(finalFile().existsSync(), isFalse);
      expect(partFile().existsSync(), isFalse);
    });

    test('a 416 on resume drops the partial and starts again', () async {
      partFile()
        ..createSync(recursive: true)
        ..writeAsBytesSync(Uint8List(bytes.length - 10));
      server.bytes = Uint8List.fromList(bytes.sublist(0, bytes.length - 20));
      final manager = build(window: 100000);
      await manager.start();
      await manager.download(model.id);
      // The server holds another file: 416, a fresh start, then rejected.
      expect(server.requests.map((r) => r.headers['range']), [
        'bytes=299990-299999',
        'bytes=0-99999',
      ]);
      expect(manager.status(model.id).failure, ModelFailure.corrupt);
      expect(partFile().existsSync(), isFalse);
    });

    test('cancel in the middle of a window discards everything', () async {
      server.gate = Completer<void>();
      final manager = build(window: 100000);
      await manager.start();
      final done = manager.download(model.id);
      await server.firstChunk.future;
      await manager.cancel(model.id);
      await done;
      expect(manager.status(model.id), const ModelStatus.absent());
      expect(partFile().existsSync(), isFalse);
      expect(server.requests, hasLength(1));
    });

    test('an interruption mid-window keeps what arrived and resumes', () async {
      server.interruptAfter = 50000;
      final manager = build(window: 100000);
      await manager.start();
      await manager.download(model.id);
      expect(manager.status(model.id).receivedBytes, 50000);
      server.interruptAfter = null;
      await manager.download(model.id);
      expect(server.requests.last.headers['range'], 'bytes=250000-299999');
      expect(finalFile().readAsBytesSync(), bytes);
    });
  });
}
