/// The small artwork file the Android home-screen widget shows (S2, S4).
library;

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Longest side of the stored artwork, in pixels.
const widgetArtworkMaxSide = 256;

/// Largest image accepted from the network.
const _maxDownload = 8 * 1024 * 1024;

/// Turns a downloaded image into a small file for the widget.
abstract interface class WidgetArtwork {
  /// Downloads [url], stores it downscaled and returns the file path, or null
  /// when it cannot be had (nothing is stored then). The path never carries
  /// the URL.
  Future<String?> fetch(Uri url);
}

/// Downscales encoded image bytes to at most `maxSide` pixels and returns a
/// PNG, or null when they are not an image.
typedef ArtworkResizer = Future<Uint8List?> Function(
  Uint8List bytes,
  int maxSide,
);

/// [WidgetArtwork] over the app's private storage: one file, replaced by
/// every new image. Same rules as artwork elsewhere in the app: a plain GET
/// of the image URL with the app's user agent, no credentials.
class FileWidgetArtwork implements WidgetArtwork {
  FileWidgetArtwork({
    required this.client,
    required this.userAgent,
    Future<Directory> Function()? directory,
    ArtworkResizer? resize,
  }) : _directory = directory ?? getApplicationSupportDirectory,
       _resize = resize ?? resizeToPng;

  final http.Client client;
  final String userAgent;
  final Future<Directory> Function() _directory;
  final ArtworkResizer _resize;

  @override
  Future<String?> fetch(Uri url) async {
    if (url.scheme != 'http' && url.scheme != 'https') return null;
    try {
      final response = await client.get(
        url,
        headers: {'user-agent': userAgent},
      );
      if (response.statusCode != 200) return null;
      final bytes = response.bodyBytes;
      if (bytes.isEmpty || bytes.length > _maxDownload) return null;
      final small = await _resize(bytes, widgetArtworkMaxSide);
      if (small == null) return null;
      final dir = await _directory();
      final file = File('${dir.path}/widget_artwork.png');
      await file.writeAsBytes(small, flush: true);
      return file.path;
    } catch (_) {
      return null;
    }
  }
}

/// The production [ArtworkResizer]: decodes with the engine at the reduced
/// size and encodes a PNG.
Future<Uint8List?> resizeToPng(Uint8List bytes, int maxSide) async {
  try {
    final probe = await ui.instantiateImageCodec(bytes);
    final frame = (await probe.getNextFrame()).image;
    final w = frame.width;
    final h = frame.height;
    frame.dispose();
    probe.dispose();
    final big = w > maxSide || h > maxSide;
    final codec = big
        ? await ui.instantiateImageCodec(
            bytes,
            targetWidth: w >= h ? maxSide : null,
            targetHeight: h > w ? maxSide : null,
          )
        : await ui.instantiateImageCodec(bytes);
    final image = (await codec.getNextFrame()).image;
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    codec.dispose();
    return data?.buffer.asUint8List();
  } catch (_) {
    return null;
  }
}
