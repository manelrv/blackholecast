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

/// How long a file of the cover cache stays valid, given the HTTP [maxAge]
/// of its download: at least [coverMinValidity]. Thumbnails have no original
/// left to revalidate with an ETag, and covers kept as is (at most 600 px, or
/// a format the resizer skips) are covers too: a CDN's max-age=3600 must not
/// download them again every hour. [key] is kept for clarity at call sites.
Duration coverValidity(String key, Duration maxAge) =>
    maxAge < coverMinValidity ? coverMinValidity : maxAge;

/// The HTTP service of the cover cache: every download (and every 304
/// revalidation) stays valid at least [coverMinValidity]. A thumbnail
/// inherits the validity of its original, so this covers thumbnails and the
/// covers kept as is alike.
class CoverFileService extends FileService {
  CoverFileService([FileService? inner]) : _inner = inner ?? HttpFileService();

  final FileService _inner;

  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async => _FlooredResponse(await _inner.get(url, headers: headers));
}

class _FlooredResponse implements FileServiceResponse {
  _FlooredResponse(this._inner);

  final FileServiceResponse _inner;

  @override
  DateTime get validTill {
    final floor = DateTime.now().add(coverMinValidity);
    final http = _inner.validTill;
    return http.isAfter(floor) ? http : floor;
  }

  @override
  Stream<List<int>> get content => _inner.content;

  @override
  int? get contentLength => _inner.contentLength;

  @override
  int get statusCode => _inner.statusCode;

  @override
  String? get eTag => _inner.eTag;

  @override
  String get fileExtension => _inner.fileExtension;
}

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
          fileService: CoverFileService(),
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
  /// A cover kept as is (at most [coverDiskSide], or a format the resizer
  /// skips) is stored under its URL instead of the thumbnail key.
  Future<bool> isCached(String url) async =>
      await getFileFromCache(thumbnailKey(url)) != null ||
      await getFileFromCache(url) != null;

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

  /// Deletes every stored thumbnail and forgets the decoded ones in memory
  /// (the memory first, so it happens even when the disk fails). Throws when
  /// the disk cache cannot be emptied.
  Future<void> clear() async {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    await emptyCache();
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
    // Thumbnails are stored as JPEG, not the PNG the resizer produces; if
    // re-encoding fails the PNG is stored, never an error instead of a cover.
    Uint8List? jpeg;
    if (isThumbnail) {
      try {
        jpeg = await Isolate.run(() => coverThumbnailJpeg(fileBytes));
      } catch (_) {
        jpeg = null;
      }
    }
    final bytes = jpeg ?? fileBytes;
    final file = await super.putFile(
      url,
      bytes,
      key: key,
      eTag: eTag,
      maxAge: coverValidity(stored, maxAge),
      fileExtension: jpeg == null ? fileExtension : 'jpg',
    );
    // Bookkeeping only: a failure here must not turn a stored cover into an
    // error. A wrong length or a leftover original is cleaned up by eviction.
    try {
      final object = await store.retrieveCacheData(stored);
      if (object != null) {
        await store.putFile(object.copyWith(length: bytes.length));
      }
      if (isThumbnail) {
        await removeFile(stored.substring(_resizedPrefix.length));
      }
    } catch (_) {}
    return file;
  }
}
