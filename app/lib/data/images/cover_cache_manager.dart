import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/file.dart' show File;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:image/image.dart' as img;

/// Longest side, in pixels, of a stored cover thumbnail (S2). Covers come at
/// 1400-3000 px; the biggest we draw (the player) needs well under 600.
const coverDiskSide = 600;

/// Shortest time a stored thumbnail stays valid (S2): covers rarely change,
/// and a changed cover usually comes with a new URL.
const coverMinValidity = Duration(days: 30);

/// How long the file stored under [key] stays valid, given the HTTP
/// [maxAge] of its download: at least [coverMinValidity] for a thumbnail
/// (the original is dropped, so there is no ETag to revalidate a short-lived
/// one with: a CDN's max-age=3600 would download the cover again every hour),
/// the HTTP value for anything else.
Duration coverValidity(String key, Duration maxAge) =>
    key.startsWith(CoverCacheManager._resizedPrefix) &&
        maxAge < coverMinValidity
    ? coverMinValidity
    : maxAge;

/// JPEG quality of a stored thumbnail: a 600 px cover is 70-140 KB, against
/// 250-550 KB as the PNG `ImageCacheManager` writes (measured on real
/// covers, 2026-11-27).
const coverJpegQuality = 80;

/// [png] (a resized cover from `ImageCacheManager`) re-encoded as a JPEG of
/// the same size, or null when it cannot be decoded. Transparency becomes
/// black; covers are opaque.
Uint8List? coverThumbnailJpeg(Uint8List png) {
  final image = img.decodeImage(png);
  if (image == null) return null;
  final opaque = image.hasAlpha
      ? img.compositeImage(
          img.Image(width: image.width, height: image.height),
          image,
        )
      : image;
  return img.encodeJpg(opaque, quality: coverJpegQuality);
}

/// The app-wide disk cache of cover images (S2): one folder of resized
/// thumbnails, never the originals, bounded by count and age.
///
/// `ImageCacheManager` keeps the original download next to the resized file;
/// this manager drops the original once the thumbnail is stored (and counts
/// the thumbnail's bytes, which `putFile` does not), so the disk holds one
/// small file per cover. The price: a stale thumbnail is downloaded again
/// instead of revalidated with the stored `ETag`, so thumbnails stay valid
/// for at least [coverMinValidity] ([coverValidity]).
class CoverCacheManager extends CacheManager with ImageCacheManager {
  CoverCacheManager()
    : super(
        Config(
          cacheKey,
          stalePeriod: const Duration(days: 60),
          maxNrOfCacheObjects: maxObjects,
        ),
      );

  /// Folder and database name of this cache.
  static const cacheKey = 'coverThumbnails';

  /// Most files kept; the least recently used go first. With JPEG thumbnails
  /// of up to ~140 KB the cache stays under ~60-80 MB.
  static const maxObjects = 600;

  static const _resizedPrefix = 'resized_w${coverDiskSide}_h${coverDiskSide}_';

  /// The cache key of the thumbnail of [url] (what `getImageFile` stores).
  static String thumbnailKey(String url) => '$_resizedPrefix$url';

  /// Whether the thumbnail of [url] is already on disk.
  Future<bool> isCached(String url) async =>
      await getFileFromCache(thumbnailKey(url)) != null;

  /// Downloads and stores the thumbnail of [url] when it is not cached yet.
  /// Throws when the download fails.
  Future<void> fetchThumbnail(String url) async {
    await for (final _ in getImageFile(
      url,
      maxWidth: coverDiskSide,
      maxHeight: coverDiskSide,
    )) {}
  }

  /// Bytes the stored thumbnails take on disk.
  Future<int> sizeBytes() => store.getCacheSize();

  /// Deletes every stored thumbnail and forgets the decoded ones in memory.
  Future<void> clear() async {
    await emptyCache();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }

  @override
  Future<File> putFile(
    String url,
    Uint8List fileBytes, {
    String? key,
    String? eTag,
    Duration maxAge = const Duration(days: 30),
    String fileExtension = 'file',
  }) async {
    final stored = key ?? url;
    final isThumbnail = stored.startsWith(_resizedPrefix);
    // Thumbnails are stored as JPEG, not the PNG the resizer produces.
    final jpeg = isThumbnail
        ? await Isolate.run(() => coverThumbnailJpeg(fileBytes))
        : null;
    final bytes = jpeg ?? fileBytes;
    final file = await super.putFile(
      url,
      bytes,
      key: key,
      eTag: eTag,
      maxAge: coverValidity(stored, maxAge),
      fileExtension: jpeg == null ? fileExtension : 'jpg',
    );
    final object = await store.retrieveCacheData(stored);
    if (object != null) {
      await store.putFile(object.copyWith(length: bytes.length));
    }
    if (isThumbnail) {
      await removeFile(stored.substring(_resizedPrefix.length));
    }
    return file;
  }
}
