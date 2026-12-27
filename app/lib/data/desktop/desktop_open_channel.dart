import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart';

import '../../domain/desktop_open.dart';
import '../../domain/opml_files.dart';
import '../../domain/share_link.dart';
import '../opml/opened_file_reader.dart';

/// What Windows and Linux tell Dart over the `blackholecast/desktop_open`
/// method channel, served by `flutter_window.cpp` and `my_application.cc`:
/// the command-line arguments the app was started with, and those of a
/// second launch that the single-instance runner forwarded to this process
/// (a double-clicked `.opml` file, a `blackholecast://` link).
///
/// Native -> Dart `open` with one argument as a string, while Dart listens.
/// Dart -> native `takePending` returns, once, the arguments that arrived
/// before Dart was ready (a cold start, including this process's own) and
/// marks Dart as listening; later arguments use `open`. Each argument is
/// classified by [classifyDesktopOpen]; anything else, and any payload that
/// is not a string, is ignored. An item that arrives before its listener
/// exists waits for it.
class DesktopOpenChannel {
  DesktopOpenChannel({
    MethodChannel? channel,
    OpenedFileReader? reader,
    bool? windows,
  }) : _windows = windows ?? defaultTargetPlatform == TargetPlatform.windows,
       _channel = channel ?? const MethodChannel('blackholecast/desktop_open'),
       _reader = reader ?? readOpenedFile;

  final MethodChannel _channel;
  final OpenedFileReader _reader;
  final bool _windows;
  final _files = _Mailbox<OpenedOpmlFile>();
  final _links = _Mailbox<ShareLink>();
  bool _started = false;

  /// The `.opml` and `.zip` files opened with the app.
  IncomingOpmlSource get opml => _OpmlView(this);

  /// The share links opened with the app.
  IncomingShareSource get share => _ShareView(this);

  void _start() {
    if (_started) return;
    _started = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'open') await _deliver(call.arguments);
    });
    _takePending();
  }

  Future<void> _takePending() async {
    try {
      final items = await _channel.invokeListMethod<Object?>('takePending');
      for (final item in items ?? const <Object?>[]) {
        await _deliver(item);
      }
    } on MissingPluginException {
      // No native side (tests).
    } on PlatformException {
      // Nothing pending we can read.
    }
  }

  Future<void> _deliver(Object? arg) async {
    final item = arg is String
        ? classifyDesktopOpen(arg, windows: _windows)
        : null;
    switch (item) {
      case DesktopOpenFile(:final path):
        _files.add(await _reader(path));
      case DesktopOpenShare(:final link):
        _links.add(link);
      case null:
        break;
    }
  }
}

class _OpmlView implements IncomingOpmlSource {
  _OpmlView(this._owner);

  final DesktopOpenChannel _owner;

  @override
  void listen(void Function(OpenedOpmlFile file) onFile) {
    _owner._files.listen(onFile);
    _owner._start();
  }
}

class _ShareView implements IncomingShareSource {
  _ShareView(this._owner);

  final DesktopOpenChannel _owner;

  @override
  void listen(void Function(ShareLink link) onLink) {
    _owner._links.listen(onLink);
    _owner._start();
  }
}

/// Items of one kind: delivered to the listener, or kept until there is one.
class _Mailbox<T> {
  void Function(T)? _listener;
  final _waiting = <T>[];

  void add(T item) {
    final listener = _listener;
    if (listener == null) {
      _waiting.add(item);
    } else {
      listener(item);
    }
  }

  void listen(void Function(T) listener) {
    _listener = listener;
    final first = List<T>.of(_waiting);
    _waiting.clear();
    first.forEach(listener);
  }
}
