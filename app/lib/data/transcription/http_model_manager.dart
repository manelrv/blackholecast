import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart' as crypto;
import 'package:http/http.dart' as http;

import '../../domain/network_status.dart';
import '../../domain/transcription_model.dart';
import 'device_storage.dart';

/// Why a transfer ended.
enum _End { done, network, wifi, cancel, shutdown, overflow, storage, server }

/// One running attempt for a model.
class _Transfer {
  late Future<void> done;

  /// Set by cancel / delete: discard the partial file when it ends.
  bool discard = false;

  /// Set by [HttpModelManager.dispose]: stop, keep the partial file.
  bool shutdown = false;

  Completer<_End>? _end;

  void abort(_End reason) {
    final end = _end;
    if (end != null && !end.isCompleted) end.complete(reason);
  }
}

/// [ModelManager] that downloads the models over HTTPS.
///
/// - Files live in one directory (the app support directory in the app), named
///   as upstream; the transfer goes to `<name>.part`, which is resumed with a
///   `Range` request, and is renamed only after its size and SHA-256 match the
///   catalogue.
/// - It sends one GET per `Range` window, nothing else: no body, no cookies, no
///   credentials, no identifiers.
/// - Wi-Fi only unless [allowMobileData] says otherwise (the app's "Download
///   using mobile data" setting); a switch to mobile data mid-transfer pauses it.
/// - It needs the model's remaining size plus [freeSpaceMargin] free before it
///   starts.
/// - It never touches a file whose name is not one of the catalogue's.
class HttpModelManager implements ModelManager {
  HttpModelManager({
    required this._directory,
    required this._client,
    required this._network,
    required this._allowMobileData,
    required this._storage,
    List<TranscriptionModel> models = transcriptionModels,
    this.freeSpaceMargin = 100 * 1024 * 1024,
    this.stallTimeout = const Duration(seconds: 30),
    this.rangeWindow = 8 * 1024 * 1024,
    this.userAgent,
  }) : _models = {for (final m in models) m.id: m} {
    for (final id in _models.keys) {
      _status[id] = const ModelStatus.absent();
    }
  }

  /// Free space kept beyond the file itself.
  final int freeSpaceMargin;

  /// A transfer that receives nothing for this long is interrupted.
  final Duration stallTimeout;

  /// Size of each `Range` request. A window is read and written before the
  /// next is asked, which bounds the memory a client that keeps producing
  /// while the subscription is paused can fill.
  final int rangeWindow;

  final String? userAgent;

  final Future<Directory> Function() _directory;
  final http.Client _client;
  final NetworkStatus _network;
  final Future<bool> Function() _allowMobileData;
  final DeviceStorage _storage;
  final Map<TranscriptionModelId, TranscriptionModel> _models;

  final _status = <TranscriptionModelId, ModelStatus>{};
  final _active = <TranscriptionModelId, _Transfer>{};
  final _changes =
      StreamController<Map<TranscriptionModelId, ModelStatus>>.broadcast();
  String? _dirPath;
  var _disposed = false;

  Map<TranscriptionModelId, ModelStatus> get _snapshot =>
      Map.unmodifiable(_status);

  @override
  Stream<Map<TranscriptionModelId, ModelStatus>> watch() {
    late final StreamController<Map<TranscriptionModelId, ModelStatus>> out;
    StreamSubscription<Map<TranscriptionModelId, ModelStatus>>? sub;
    out = StreamController(
      onListen: () {
        out.add(_snapshot);
        sub = _changes.stream.listen(out.add);
      },
      onCancel: () => sub?.cancel(),
    );
    return out.stream;
  }

  @override
  ModelStatus status(TranscriptionModelId id) =>
      _status[id] ?? const ModelStatus.absent();

  void _set(TranscriptionModelId id, ModelStatus status) {
    if (_status[id] == status) return;
    _status[id] = status;
    if (!_changes.isClosed) _changes.add(_snapshot);
  }

  TranscriptionModel _model(TranscriptionModelId id) => _models[id]!;

  File _final(Directory dir, TranscriptionModel m) =>
      File('${dir.path}${Platform.pathSeparator}${m.fileName}');

  File _part(Directory dir, TranscriptionModel m) =>
      File('${dir.path}${Platform.pathSeparator}${m.fileName}.part');

  @override
  String? pathOf(TranscriptionModelId id) {
    final dir = _dirPath;
    final model = _models[id];
    if (dir == null || model == null) return null;
    if (status(id).phase != ModelPhase.ready) return null;
    return '$dir${Platform.pathSeparator}${model.fileName}';
  }

  @override
  Future<void> start() async {
    try {
      final dir = await _directory();
      _dirPath = dir.path;
      for (final model in _models.values) {
        if (_active.containsKey(model.id)) continue;
        final done = _final(dir, model);
        final part = _part(dir, model);
        if (done.existsSync()) {
          // Only a verified file is ever renamed to its final name, so the
          // size is enough here; any other size is not ours to trust.
          if (done.lengthSync() == model.bytes) {
            if (part.existsSync()) part.deleteSync();
            _set(model.id, const ModelStatus.ready());
            continue;
          }
          done.deleteSync();
        }
        if (part.existsSync()) {
          final length = part.lengthSync();
          if (length > 0 && length < model.bytes) {
            _set(
              model.id,
              ModelStatus.paused(received: length, total: model.bytes),
            );
            continue;
          }
          part.deleteSync();
        }
        _set(model.id, const ModelStatus.absent());
      }
    } on Object {
      // An unreadable directory: every model stays as it was.
    }
  }

  @override
  Future<void> download(TranscriptionModelId id) {
    if (_disposed || !_models.containsKey(id)) return Future<void>.value();
    if (status(id).phase == ModelPhase.ready) return Future<void>.value();
    final running = _active[id];
    if (running != null) return running.done;
    final transfer = _Transfer();
    _active[id] = transfer;
    transfer.done = _run(_model(id), transfer).whenComplete(() {
      _active.remove(id);
    });
    return transfer.done;
  }

  @override
  Future<void> cancel(TranscriptionModelId id) async {
    final transfer = _active[id];
    if (transfer != null) {
      transfer.discard = true;
      transfer.abort(_End.cancel);
      await transfer.done;
      return;
    }
    await _removeFiles(_model(id), includeFinal: false);
    _set(id, const ModelStatus.absent());
  }

  @override
  Future<void> delete(TranscriptionModelId id) async {
    final transfer = _active[id];
    if (transfer != null) {
      transfer.discard = true;
      transfer.abort(_End.cancel);
      await transfer.done;
    }
    await _removeFiles(_model(id), includeFinal: true);
    _set(id, const ModelStatus.absent());
  }

  /// Stops every transfer, keeping its partial file, and closes [watch].
  Future<void> dispose() async {
    _disposed = true;
    for (final transfer in _active.values.toList()) {
      transfer.shutdown = true;
      transfer.abort(_End.shutdown);
    }
    await Future.wait([for (final t in _active.values.toList()) t.done]);
    await _changes.close();
  }

  Future<void> _removeFiles(
    TranscriptionModel model, {
    required bool includeFinal,
  }) async {
    try {
      final dir = await _directory();
      _dirPath = dir.path;
      final part = _part(dir, model);
      if (part.existsSync()) await part.delete();
      final done = _final(dir, model);
      if (includeFinal && done.existsSync()) await done.delete();
    } on Object {
      // Nothing more can be done; the status below is what the disk says as
      // far as we know.
    }
  }

  Future<NetworkType> _networkType() async {
    try {
      return await _network.watch().first.timeout(const Duration(seconds: 3));
    } on Object {
      return NetworkType.other;
    }
  }

  /// Where a failed attempt leaves the model: paused when a partial file is
  /// kept, absent otherwise.
  void _fail(
    TranscriptionModel model,
    File part,
    ModelFailure failure, {
    int? needed,
  }) {
    var kept = 0;
    try {
      if (part.existsSync()) kept = part.lengthSync();
    } on Object {
      kept = 0;
    }
    if (kept > 0 && kept < model.bytes) {
      _set(
        model.id,
        ModelStatus.paused(
          received: kept,
          total: model.bytes,
          failure: failure,
          neededBytes: needed,
        ),
      );
    } else {
      _set(model.id, ModelStatus.absent(failure: failure, neededBytes: needed));
    }
  }

  Future<void> _discard(TranscriptionModel model, File part) async {
    try {
      if (part.existsSync()) await part.delete();
    } on Object {
      // Left for start-up, which drops an unusable partial file.
    }
  }

  /// A user cancel ends everything: no partial file, no failure.
  Future<void> _cancelled(TranscriptionModel model, File part) async {
    await _discard(model, part);
    _set(model.id, const ModelStatus.absent());
  }

  Future<void> _run(TranscriptionModel model, _Transfer transfer) async {
    final id = model.id;
    late final File part;
    try {
      final dir = await _directory();
      _dirPath = dir.path;
      if (!dir.existsSync()) await dir.create(recursive: true);
      await _storage.excludeFromBackup(dir.path);
      part = _part(dir, model);
      var existing = part.existsSync() ? part.lengthSync() : 0;
      if (existing >= model.bytes) {
        await _discard(model, part);
        existing = 0;
      }
      _set(id, ModelStatus.downloading(received: existing, total: model.bytes));

      // Connection rules.
      final type = await _networkType();
      if (transfer.discard) return await _cancelled(model, part);
      if (type == NetworkType.none) {
        return _fail(model, part, ModelFailure.noNetwork);
      }
      if (type == NetworkType.mobile && !await _allowMobileData()) {
        if (transfer.discard) return await _cancelled(model, part);
        return _fail(model, part, ModelFailure.wifiRequired);
      }

      // Space for what is still to download.
      final needed = model.bytes - existing + freeSpaceMargin;
      final free = await _storage.freeSpace(dir.path);
      if (transfer.discard) return await _cancelled(model, part);
      if (free != null && free < needed) {
        return _fail(
          model,
          part,
          ModelFailure.insufficientSpace,
          needed: needed,
        );
      }

      final end = await _transfer(model, part, transfer, existing);
      switch (end) {
        case _End.cancel:
          return await _cancelled(model, part);
        case _End.shutdown:
          return _fail(model, part, ModelFailure.network);
        case _End.wifi:
          return _fail(model, part, ModelFailure.wifiRequired);
        case _End.network:
          return _fail(model, part, ModelFailure.network);
        case _End.storage:
          return _fail(model, part, ModelFailure.storage);
        case _End.server:
          return _fail(model, part, ModelFailure.server);
        case _End.overflow:
          await _discard(model, part);
          return _set(
            id,
            const ModelStatus.absent(failure: ModelFailure.corrupt),
          );
        case _End.done:
          break;
      }
      await _finish(model, dir, part, transfer);
    } on Object {
      // Anything unexpected (a file system error): report it, keep nothing
      // that cannot be trusted.
      if (transfer.discard) {
        _set(id, const ModelStatus.absent());
      } else {
        _set(id, const ModelStatus.absent(failure: ModelFailure.storage));
      }
    }
  }

  /// Verifies size and checksum, then makes the file ready.
  Future<void> _finish(
    TranscriptionModel model,
    Directory dir,
    File part,
    _Transfer transfer,
  ) async {
    final id = model.id;
    final length = part.lengthSync();
    if (length < model.bytes) {
      return _fail(model, part, ModelFailure.network);
    }
    if (length > model.bytes) {
      await _discard(model, part);
      return _set(id, const ModelStatus.absent(failure: ModelFailure.corrupt));
    }
    _set(id, const ModelStatus.verifying());
    final digest = await Isolate.run(() => _sha256Of(part.path));
    if (transfer.discard) return await _cancelled(model, part);
    if (digest != model.sha256) {
      await _discard(model, part);
      return _set(id, const ModelStatus.absent(failure: ModelFailure.corrupt));
    }
    final done = _final(dir, model);
    await part.rename(done.path);
    await _storage.excludeFromBackup(done.path);
    _set(id, const ModelStatus.ready());
  }

  /// The model written to [part] in `Range` windows of [rangeWindow] bytes:
  /// each window is read to its end and written before the next is asked, so
  /// the memory in use stays bounded whatever the HTTP client does while the
  /// subscription is paused (the platform clients keep producing). A server
  /// that answers 200 (no range support) is read as one stream.
  Future<_End> _transfer(
    TranscriptionModel model,
    File part,
    _Transfer transfer,
    int existing,
  ) async {
    final id = model.id;
    var pos = existing;
    var restarted = false;
    while (pos < model.bytes) {
      if (transfer.shutdown) return _End.shutdown;
      if (transfer.discard) return _End.cancel;
      final last = (pos + rangeWindow).clamp(1, model.bytes) - 1;
      final request = http.Request('GET', model.url);
      if (userAgent != null) request.headers['user-agent'] = userAgent!;
      request.headers['range'] = 'bytes=$pos-$last';
      final http.StreamedResponse answer;
      try {
        answer = await _client.send(request).timeout(stallTimeout);
      } on Object {
        return transfer.discard ? _End.cancel : _End.network;
      }
      if (transfer.discard) {
        _drain(answer);
        return _End.cancel;
      }
      if (answer.statusCode == 416 && pos > 0 && !restarted) {
        // The partial file does not fit what the server has: start again.
        _drain(answer);
        await _discard(model, part);
        restarted = true;
        pos = 0;
        _set(id, ModelStatus.downloading(received: 0, total: model.bytes));
        continue;
      }
      if (answer.statusCode == 200) {
        // Range ignored: the whole file follows, as one stream.
        final (reason, _) = await _read(
          model,
          part,
          transfer,
          answer,
          append: false,
          from: 0,
          limit: model.bytes,
        );
        return reason;
      }
      if (answer.statusCode != 206) {
        _drain(answer);
        return _End.server;
      }
      final range = RegExp(r'^bytes (\d+)-(\d+)(?:/(\d+))?')
          .firstMatch(answer.headers['content-range'] ?? '');
      final end = range == null ? null : int.parse(range.group(2)!);
      if (range == null ||
          int.parse(range.group(1)!) != pos ||
          end! < pos ||
          end > last) {
        _drain(answer);
        await _discard(model, part);
        return _End.network;
      }
      final total = int.tryParse(range.group(3) ?? '');
      if (total != null && total != model.bytes) {
        // Not the file the catalogue describes.
        _drain(answer);
        return _End.overflow;
      }
      final (reason, received) = await _read(
        model,
        part,
        transfer,
        answer,
        append: true,
        from: pos,
        limit: end + 1,
      );
      if (reason != _End.done) return reason;
      if (received != end + 1) return _End.network; // the window ended short
      pos = received;
    }
    return _End.done;
  }

  /// Writes the body of [answer] to [part] (appending, or from scratch) and
  /// returns why it ended and how many bytes of the model are on disk, counting
  /// from [from]. More than [limit] bytes in total is an overflow.
  Future<(_End, int)> _read(
    TranscriptionModel model,
    File part,
    _Transfer transfer,
    http.StreamedResponse answer, {
    required bool append,
    required int from,
    required int limit,
  }) async {
    final id = model.id;
    final sink = part.openWrite(
      mode: append ? FileMode.append : FileMode.write,
    );
    final ended = Completer<_End>();
    transfer._end = ended;
    void end(_End reason) {
      if (!ended.isCompleted) ended.complete(reason);
    }

    if (transfer.discard) end(_End.cancel);
    if (transfer.shutdown) end(_End.shutdown);

    var received = from;
    var lastEmitted = from;
    final step = (model.bytes ~/ 200).clamp(1, model.bytes);
    late final StreamSubscription<List<int>> sub;
    sub = answer.stream
        .timeout(
          stallTimeout,
          onTimeout: (out) =>
              out.addError(TimeoutException('no data'), StackTrace.current),
        )
        .listen(
          (chunk) {
            if (ended.isCompleted) return;
            received += chunk.length;
            if (received > limit) return end(_End.overflow);
            sub.pause();
            sink.add(chunk);
            sink.flush().then((_) {
              if (ended.isCompleted) return;
              if (received - lastEmitted >= step) {
                lastEmitted = received;
                _set(
                  id,
                  ModelStatus.downloading(
                    received: received,
                    total: model.bytes,
                  ),
                );
              }
              sub.resume();
            }, onError: (Object _) => end(_End.storage));
          },
          onError: (Object _) => end(_End.network),
          onDone: () => end(_End.done),
          cancelOnError: true,
        );

    // A switch to mobile data while the setting is off pauses the transfer.
    final watcher = _network.watch().listen((type) async {
      if (type == NetworkType.mobile && !await _allowMobileData()) {
        end(_End.wifi);
      }
    }, onError: (Object _) {});

    final reason = await ended.future;
    unawaited(watcher.cancel());
    // Do not wait for the cancel: a body that is stuck would never answer.
    unawaited(sub.cancel());
    try {
      await sink.flush();
      await sink.close();
    } on Object {
      if (reason == _End.done) return (_End.storage, received);
    }
    if (reason == _End.done) {
      _set(id, ModelStatus.downloading(received: received, total: model.bytes));
    }
    return (reason, received);
  }

  /// Ends a response we do not read, so its connection is released.
  void _drain(http.StreamedResponse response) {
    unawaited(response.stream.listen(null).cancel());
  }
}

Future<String> _sha256Of(String path) async {
  final digest = await crypto.sha256.bind(File(path).openRead()).first;
  return digest.toString();
}
