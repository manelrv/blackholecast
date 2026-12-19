import 'package:flutter/services.dart';

import '../../domain/opml_files.dart' show isIncomingAudioPath;
import '../../domain/watched_folder.dart';

/// [WatchedFolderPlatform] over the `blackholecast/watched_folder` method
/// channel, served by `WatchedFolderBridge.kt` (Android).
///
/// Dart -> native: `pick` (the system tree picker; `{uri, name}` or null when
/// cancelled), `list(uri)` (`[{id, name, lastModified}]`, files only, one
/// level), `stage({uri, id})` (a scratch copy: its path), `release(uri)`. A
/// native error with code `revoked` or `missing` is the folder's permission
/// gone or the folder gone. Nothing from native is trusted: the folder must be
/// a `content://` URI, an entry without a string id is dropped, and a scratch
/// path must pass [isIncomingAudioPath] (the receiver deletes it).
class MethodChannelWatchedFolder implements WatchedFolderPlatform {
  MethodChannelWatchedFolder({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('blackholecast/watched_folder');

  final MethodChannel _channel;

  @override
  bool get available => true;

  @override
  Future<WatchedFolder?> pick() async {
    final Object? answer;
    try {
      answer = await _channel.invokeMethod<Object?>('pick');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      throw const WatchedFolderException(WatchedFolderProblem.pickFailed);
    }
    if (answer == null) return null;
    if (answer is Map) {
      final uri = answer['uri'];
      final name = answer['name'];
      if (uri is String && uri.startsWith('content://') && name is String) {
        return WatchedFolder(uri: uri, name: name);
      }
    }
    throw const WatchedFolderException(WatchedFolderProblem.pickFailed);
  }

  @override
  Future<List<WatchedEntry>> list(String uri) async {
    final List<Object?>? answer;
    try {
      answer = await _channel.invokeListMethod<Object?>('list', uri);
    } on MissingPluginException {
      return const [];
    } on PlatformException catch (e) {
      throw WatchedFolderException(switch (e.code) {
        'revoked' => WatchedFolderProblem.revoked,
        'missing' => WatchedFolderProblem.missing,
        _ => WatchedFolderProblem.pickFailed,
      });
    }
    return [
      for (final item in answer ?? const <Object?>[])
        if (item is Map && item['id'] is String && item['name'] is String)
          WatchedEntry(
            id: item['id'] as String,
            name: item['name'] as String,
            lastModified: item['lastModified'] is int
                ? item['lastModified'] as int
                : 0,
          ),
    ];
  }

  @override
  Future<String> stage(String uri, String documentId) async {
    final Object? path;
    try {
      path = await _channel.invokeMethod<Object?>('stage', {
        'uri': uri,
        'id': documentId,
      });
    } on PlatformException catch (e) {
      throw WatchedFolderException(
        e.code == 'revoked'
            ? WatchedFolderProblem.revoked
            : WatchedFolderProblem.missing,
      );
    }
    if (path is String && isIncomingAudioPath(path)) return path;
    throw const WatchedFolderException(WatchedFolderProblem.missing);
  }

  @override
  Future<void> release(String uri) async {
    try {
      await _channel.invokeMethod<void>('release', uri);
    } on MissingPluginException {
      // No native side.
    } on PlatformException {
      // Already released, or never held.
    }
  }
}
