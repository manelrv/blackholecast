import 'dart:typed_data';

import 'package:blackholecast/data/images/cover_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// A photo-like 600 x 600 PNG (a gradient with noise), the kind of thumbnail
/// the cache manager hands to putFile.
Uint8List _photoPng() {
  final image = img.Image(width: 600, height: 600);
  var seed = 7;
  for (final p in image) {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    final noise = seed % 40;
    p
      ..r = (p.x * 255 ~/ 600 + noise).clamp(0, 255)
      ..g = (p.y * 255 ~/ 600 + noise).clamp(0, 255)
      ..b = ((p.x + p.y) * 255 ~/ 1200).clamp(0, 255);
  }
  return img.encodePng(image);
}

void main() {
  test('a thumbnail is stored as a JPEG of the same size, much smaller', () {
    final png = _photoPng();
    final jpeg = coverThumbnailJpeg(png);
    expect(jpeg, isNotNull);
    // JPEG SOI marker.
    expect(jpeg!.sublist(0, 2), [0xFF, 0xD8]);
    final decoded = img.decodeJpg(jpeg)!;
    expect((decoded.width, decoded.height), (600, 600));
    expect(jpeg.length, lessThan(png.length ~/ 2));
  });

  test('bytes that are not an image are left alone (null)', () {
    expect(coverThumbnailJpeg(Uint8List.fromList([1, 2, 3])), isNull);
  });
}
