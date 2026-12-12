import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform;
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/file.dart' show File;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:image/image.dart' as img;

import '../network/platform_http_client.dart';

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
  CoverFileService([FileService? inner]) : _injected = inner;

  final FileService? _injected;

  /// Built on first use, so a manager that never downloads (tests, a cache
  /// hit) never opens a platform HTTP client. Covers go through the OS
  /// network stack like every other request (S2 of `odd/tasks/os-tls.md`).
  late final FileService _inner =
      _injected ?? HttpFileService(httpClient: createPlatformHttpClient());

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

/// [encoded] (a cover in any format the `image` package reads: the PNG the
/// resizer writes, or an original small enough to need no resize) as a JPEG
/// thumbnail at most [coverDiskSide] on its longest side, or null when it
/// cannot be decoded. Transparency becomes black; covers are opaque.
Uint8List? coverThumbnailJpeg(Uint8List encoded) {
  var image = img.decodeImage(encoded);
  if (image == null) return null;
  if (image.width > coverDiskSide || image.height > coverDiskSide) {
    image = image.width >= image.height
        ? img.copyResize(image, width: coverDiskSide)
        : img.copyResize(image, height: coverDiskSide);
  }
  final opaque = image.hasAlpha
      ? img.compositeImage(
          img.Image(width: image.width, height: image.height),
          image,
        )
      : image;
  return img.encodeJpg(opaque, quality: coverJpegQuality);
}

/// The metadata store of the cover cache on [platform]: a JSON file on Linux
/// and Windows, where `sqflite` (the package's store on Android, iOS and
/// macOS) has no implementation; null elsewhere, which keeps the package's
/// own choice and so the mobile and macOS behaviour as it was.
CacheInfoRepository? coverCacheRepoFor(TargetPlatform platform) =>
    switch (platform) {
      TargetPlatform.linux || TargetPlatform.windows => JsonCacheInfoRepository(
        databaseName: CoverCacheManager.cacheKey,
      ),
      _ => null,
    };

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
  /// [fileService], [repo] and [fileSystem] replace the network, the
  /// metadata store and the disk in tests.
  CoverCacheManager({
    FileService? fileService,
    CacheInfoRepository? repo,
    FileSystem? fileSystem,
  }) : super(_config(fileService, repo, fileSystem));

  static Config _config(
    FileService? fileService,
    CacheInfoRepository? repo,
    FileSystem? fileSystem,
  ) {
    const stale = Duration(days: 60);
    final service = CoverFileService(fileService);
    if (repo != null && fileSystem != null) {
      return Config(
        cacheKey,
        stalePeriod: stale,
        maxNrOfCacheObjects: maxObjects,
        fileService: service,
        repo: repo,
        fileSystem: fileSystem,
      );
    }
    // Null on mobile and macOS: the package's own default, as before.
    final desktopRepo = coverCacheRepoFor(defaultTargetPlatform);
    if (desktopRepo != null) {
      return Config(
        cacheKey,
        stalePeriod: stale,
        maxNrOfCacheObjects: maxObjects,
        fileService: service,
        repo: desktopRepo,
      );
    }
    return Config(
      cacheKey,
      stalePeriod: stale,
      maxNrOfCacheObjects: maxObjects,
      fileService: service,
    );
  }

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

  /// The `file:` URI of the stored cover of [remote] (the full-size file if
  /// one is kept, else the thumbnail), so the system can show it without a
  /// network fetch. The file is one of this cache's, inside its folder. When
  /// nothing is stored and [fetch] is set, the thumbnail is downloaded first;
  /// null when it is still missing or the download fails.
  Future<Uri?> cachedCoverUri(Uri remote, {bool fetch = true}) async {
    final url = '$remote';
    Future<Uri?> find() async {
      for (final key in [url, thumbnailKey(url)]) {
        final info = await getFileFromCache(key);
        if (info != null && await info.file.exists()) return info.file.uri;
      }
      return null;
    }

    final stored = await find();
    if (stored != null || !fetch) return stored;
    try {
      await fetchThumbnail(url);
    } catch (_) {
      return null;
    }
    return find();
  }

  /// Downloads and stores the thumbnail of [url] when it is not cached yet.
  /// Throws when the download fails.
  Future<void> fetchThumbnail(String url) async {
    await for (final _ in getImageFile(
      url,
      maxWidth: coverDiskSide,
      maxHeight: coverDiskSide,
    )) {}
  }

  /// The thumbnail of [url] (what `CachedNetworkImage` asks for): the resizer
  /// of `ImageCacheManager` stores big covers (as JPEG, through [putFile]);
  /// a cover it leaves as is (at most [coverDiskSide], or a format it skips)
  /// is re-encoded here as a JPEG thumbnail and its original dropped, so the
  /// disk never keeps originals (D28). Only a cover the `image` package
  /// cannot read either is kept as downloaded.
  @override
  Stream<FileResponse> getImageFile(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
    int? maxHeight,
    int? maxWidth,
  }) async* {
    final thumbKey = thumbnailKey(url);
    await for (final response in super.getImageFile(
      url,
      key: key,
      headers: headers,
      withProgress: withProgress,
      maxWidth: coverDiskSide,
      maxHeight: coverDiskSide,
    )) {
      if (response is! FileInfo) {
        yield response;
        continue;
      }
      // The resizer stored this one as the thumbnail, or an overlapping
      // request (the preloader, another size of the same cover) already did.
      final stored = await getFileFromCache(thumbKey);
      if (stored != null &&
          (stored.file.path == response.file.path ||
              stored.validTill.isAfter(DateTime.now()))) {
        yield stored;
        continue;
      }
      // One encode per cover: overlapping requests share it, so none reads
      // an original another one has just dropped.
      yield await (_encoding[thumbKey] ??= _thumbnailOf(url, thumbKey, response)
          .whenComplete(() {
            // A block, not `=> remove(...)`: remove returns this very future,
            // and whenComplete would wait for it, forever.
            _encoding.remove(thumbKey);
          }));
    }
  }

  /// Thumbnails being encoded from an original, by thumbnail key.
  final Map<String, Future<FileInfo>> _encoding = {};

  /// Stores [original] (a cover the resizer left as is) as the JPEG
  /// thumbnail of [url]; [original] itself when it cannot be read.
  Future<FileInfo> _thumbnailOf(
    String url,
    String thumbKey,
    FileInfo original,
  ) async {
    try {
      final bytes = await original.file.readAsBytes();
      final jpeg = await Isolate.run(() => coverThumbnailJpeg(bytes));
      if (jpeg == null) {
        debugPrint(
          'Cover kept as downloaded: the image package cannot read it.',
        );
        return original;
      }
      final file = await putFile(
        url,
        jpeg,
        key: thumbKey,
        // The original's validity (already at least the floor), so a longer
        // HTTP lifetime is kept.
        maxAge: coverValidity(
          thumbKey,
          original.validTill.difference(DateTime.now()),
        ),
        fileExtension: 'jpg',
      );
      final stored = await getFileFromCache(thumbKey);
      return stored ??
          FileInfo(
            file,
            FileSource.Online,
            DateTime.now().add(coverMinValidity),
            url,
          );
    } catch (e) {
      debugPrint('Cover thumbnail not stored (${e.runtimeType}).');
      // Another request may have stored it meanwhile (and dropped the
      // original this one was reading).
      return await getFileFromCache(thumbKey) ?? original;
    }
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
    final alreadyJpeg =
        fileBytes.length > 2 && fileBytes[0] == 0xFF && fileBytes[1] == 0xD8;
    Uint8List? jpeg = alreadyJpeg ? fileBytes : null;
    if (isThumbnail && !alreadyJpeg) {
      try {
        jpeg = await Isolate.run(() => coverThumbnailJpeg(fileBytes));
      } catch (e) {
        jpeg = null;
      }
      if (jpeg == null) {
        // Logged: a systematic fallback would grow the cache with PNGs.
        debugPrint('Cover thumbnail stored as PNG: JPEG re-encode failed.');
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
