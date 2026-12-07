/// The small artwork file the Android home-screen widget shows (S2, S4).
library;

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:path_provider_foundation/path_provider_foundation.dart';

/// Longest side of the stored artwork, in pixels.
const widgetArtworkMaxSide = 256;

/// Largest image accepted from the network.
const _maxDownload = 8 * 1024 * 1024;

/// The App Group's shared container (iOS): the widget extension reads the
/// artwork from there; the app's own storage is not visible to it.
Future<Directory> appGroupDirectory() async {
  final path = await PathProviderFoundation().getContainerPath(
    appGroupIdentifier: 'group.com.blackholecast.app',
  );
  if (path == null) throw StateError('App Group container unavailable');
  return Directory(path);
}

/// Turns a downloaded image into a small file for the widget.
abstract interface class WidgetArtwork {
  /// Downloads [url], stores it downscaled and returns the file path, or null
  /// when it cannot be had (nothing is stored then). The path never carries
  /// the URL.
  Future<String?> fetch(Uri url, {bool Function()? isCurrent});
}

/// Downscales encoded image bytes to at most `maxSide` pixels and returns a
/// PNG, or null when they are not an image.
typedef ArtworkResizer = Future<Uint8List?> Function(
  Uint8List bytes,
  int maxSide,
);

/// [WidgetArtwork] over the app's private storage: one file, replaced by
/// every new image (and reused while the same image is wanted). Same rules as artwork elsewhere in the app: a plain GET
/// of the image URL with the app's user agent, no credentials.
class FileWidgetArtwork implements WidgetArtwork {
  FileWidgetArtwork({
    required this.client,
    required this.userAgent,
    Future<Directory> Function()? directory,
    ArtworkResizer? resize,
    this.timeout = const Duration(seconds: 15),
  }) : _directory = directory ?? getApplicationSupportDirectory,
       _resize = resize ?? resizeToPng;

  final Duration timeout;
  final http.Client client;
  final String userAgent;
  final Future<Directory> Function() _directory;
  final ArtworkResizer _resize;

  var _loads = 0;

  @override
  Future<String?> fetch(Uri url, {bool Function()? isCurrent}) async {
    if (url.scheme != 'http' && url.scheme != 'https') return null;
    File? temp;
    try {
      final dir = await _directory();
      final file = File('${dir.path}/widget_artwork.png');
      final marker = File('${dir.path}/widget_artwork.key');
      final key = _keyOf(url);
      if (await file.exists() &&
          await marker.exists() &&
          await marker.readAsString() == key) {
        return file.path;
      }
      final bytes = await _download(url);
      if (bytes == null) return null;
      final small = await _resize(bytes, widgetArtworkMaxSide);
      if (small == null) return null;
      // A per-load file, promoted only while this load is still the wanted
      // one: a slower, superseded load never overwrites the current file.
      temp = File('${dir.path}/widget_artwork.${_loads++}.tmp');
      await temp.writeAsBytes(small, flush: true);
      if (isCurrent != null && !isCurrent()) {
        await temp.delete();
        return null;
      }
      await temp.rename(file.path);
      temp = null;
      await marker.writeAsString(key, flush: true);
      return file.path;
    } catch (_) {
      return null;
    } finally {
      try {
        if (temp != null && await temp.exists()) await temp.delete();
      } catch (_) {}
    }
  }

  /// The body of [url], or null on a bad status, an empty body, more than
  /// 8 MB (the stream is abandoned as soon as the limit is crossed) or no
  /// completion within [timeout].
  Future<Uint8List?> _download(Uri url) async {
    final request = http.Request('GET', url)..headers['user-agent'] = userAgent;
    final stopwatch = Stopwatch()..start();
    Duration left() => timeout - stopwatch.elapsed;
    final response = await client.send(request).timeout(timeout);
    if (response.statusCode != 200) return _release(response);
    final declared = response.contentLength;
    if (declared != null && declared > _maxDownload) {
      return _release(response);
    }
    final out = BytesBuilder(copy: false);
    var size = 0;
    await for (final chunk in response.stream.timeout(
      left().isNegative ? Duration.zero : left(),
    )) {
      size += chunk.length;
      if (size > _maxDownload) return null; // leaving cancels the stream
      out.add(chunk);
    }
    if (size == 0) return null;
    return out.takeBytes();
  }

  /// Ends a body we do not read, so a native client stops producing it.
  static Future<Uint8List?> _release(http.StreamedResponse response) async {
    await response.stream.listen((_) {}).cancel();
    return null;
  }

  /// A name for [url] that does not reveal it (FNV-1a, 64 bit).
  static String _keyOf(Uri url) {
    var h = 0xcbf29ce484222325;
    for (final c in url.toString().codeUnits) {
      h = ((h ^ c) * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return h.toRadixString(16);
  }
}

/// The production [ArtworkResizer]: decodes with the engine at the reduced
/// size and encodes a PNG.
Future<Uint8List?> resizeToPng(Uint8List bytes, int maxSide) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    // The header gives the size; no full-size frame is decoded.
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final w = descriptor.width;
    final h = descriptor.height;
    final big = w > maxSide || h > maxSide;
    codec = await descriptor.instantiateCodec(
      targetWidth: big && w >= h ? maxSide : null,
      targetHeight: big && h > w ? maxSide : null,
    );
    image = (await codec.getNextFrame()).image;
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}
