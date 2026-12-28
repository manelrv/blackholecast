import 'package:flutter/services.dart';

import '../../domain/file_drop.dart';

/// [FileDropSource] over two method channels served by `AppDelegate.swift`
/// and `MainFlutterWindow.swift` (macOS).
///
/// `blackholecast/file_drop`: native calls `drop` with `{files: [{path, token}]}` when
/// files are dropped (Windows and Linux may add `unreadable: N`, items it could
/// not turn into a local path, or send `tooMany: true` with no files for a drop
/// over the limit: both reach `onIssue`), once [listen] has collected what was dropped before
/// Dart was ready with `takePending` (native keeps those until then, so none
/// is lost or evicted); Dart calls `release` with `{token}` when it is done
/// with a file, and `unavailable` when it will never listen (the start-up
/// error screen).
///
/// `blackholecast/file_drop_hover`: native calls `hover` with a bool while
/// files are dragged over the window. A channel of its own, and not queued:
/// a hover must never push a drop out of the engine's channel buffer.
///
/// Malformed payloads are ignored.
class MethodChannelFileDropSource implements FileDropSource {
  MethodChannelFileDropSource({
    MethodChannel? channel,
    MethodChannel? hoverChannel,
    this.keepDropBoundaries = false,
  }) : _channel = channel ?? const MethodChannel('blackholecast/file_drop'),
       _hoverChannel =
           hoverChannel ?? const MethodChannel('blackholecast/file_drop_hover');

  final MethodChannel _channel;
  final MethodChannel _hoverChannel;

  /// Windows and Linux: each drop that waited for Dart is delivered on its
  /// own, because Dart treats a drop as a unit (one `.opml`/`.zip` at most).
  /// macOS merges them into one delivery, as it always did.
  final bool keepDropBoundaries;

  @override
  void listen({
    required void Function(bool over) onHover,
    required void Function(List<DroppedFile> files) onDrop,
    void Function(List<DroppedFile> files)? onEarly,
    void Function(DropIssue issue, int count)? onIssue,
  }) {
    List<DroppedFile> filesOf(Object? payload) {
      final files = payload is Map ? payload['files'] : null;
      if (files is! List) return const [];
      return [
        for (final file in files)
          if (file is Map && file['path'] is String && file['token'] is int)
            DroppedFile(
              path: file['path'] as String,
              token: file['token'] as int,
            ),
      ];
    }

    void issuesOf(Object? payload) {
      if (onIssue == null || payload is! Map) return;
      final unreadable = payload['unreadable'];
      if (unreadable is int && unreadable > 0) {
        onIssue(DropIssue.unreadable, unreadable);
      }
      if (payload['tooMany'] == true) onIssue(DropIssue.tooMany, 0);
    }

    void deliver(Object? payload) {
      issuesOf(payload);
      final list = filesOf(payload);
      if (list.isNotEmpty) onDrop(list);
    }

    _hoverChannel.setMethodCallHandler((call) async {
      final arguments = call.arguments;
      if (call.method == 'hover' && arguments is bool) onHover(arguments);
    });
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'drop') deliver(call.arguments);
    });
    _takePending((early) {
      final deliver = onEarly ?? onDrop;
      if (keepDropBoundaries) {
        for (final drop in early) {
          issuesOf(drop);
          final files = filesOf(drop);
          if (files.isNotEmpty) deliver(files);
        }
        return;
      }
      early.forEach(issuesOf);
      final all = [for (final drop in early) ...filesOf(drop)];
      if (all.isNotEmpty) deliver(all);
    });
  }

  Future<void> _takePending(void Function(List<Object?> drops) deliver) async {
    try {
      final drops = await _channel.invokeListMethod<Object?>('takePending');
      deliver(drops ?? const <Object?>[]);
    } on MissingPluginException {
      // No native side (tests).
    } on PlatformException {
      // Nothing pending we can read.
    }
  }

  /// Tells native that this process will never listen (it shows the start-up
  /// error screen), so it refuses drops instead of keeping them.
  Future<void> declineDrops() async {
    try {
      await _channel.invokeMethod<void>('unavailable');
    } on MissingPluginException {
      // No native side.
    } on PlatformException {
      // Nothing to tell.
    }
  }

  @override
  void release(int token) {
    _channel
        .invokeMethod<void>('release', {'token': token})
        .catchError((Object _) {});
  }
}
