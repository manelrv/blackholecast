import 'dart:io' as io;
import 'dart:typed_data';

import 'package:blackholecast/data/images/cover_cache_manager.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

class _Response implements FileServiceResponse {
  _Response(
    this._bytes,
    this.fileExtension, [
    this._validFor = const Duration(hours: 1),
  ]);

  final Duration _validFor;

  final Uint8List _bytes;

  @override
  final String fileExtension;

  @override
  Stream<List<int>> get content => Stream.value(_bytes);

  @override
  int? get contentLength => _bytes.length;

  @override
  int get statusCode => 200;

  @override
  DateTime get validTill => DateTime.now().add(_validFor);

  @override
  String? get eTag => null;
}

/// Serves one image per URL and counts the downloads.
class _Server extends FileService {
  _Server(this.images);

  final Map<String, (Uint8List, String)> images;
  final downloads = <String>[];

  /// HTTP lifetime per URL (1 hour when absent).
  final validFor = <String, Duration>{};

  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async {
    downloads.add(url);
    final (bytes, ext) = images[url]!;
    return _Response(bytes, ext, validFor[url] ?? const Duration(hours: 1));
  }
}

Uint8List _png(int width, int height) {
  final image = img.Image(width: width, height: height);
  for (final p in image) {
    p
      ..r = p.x % 256
      ..g = p.y % 256
      ..b = 128;
  }
  return img.encodePng(image);
}

bool _isJpeg(List<int> bytes) =>
    bytes.length > 2 && bytes[0] == 0xFF && bytes[1] == 0xD8;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Server server;
  late CoverCacheManager cache;

  setUp(() {
    server = _Server({
      'https://cdn/small.png': (_png(300, 300), '.png'),
      'https://cdn/big.png': (_png(1200, 800), '.png'),
    });
    cache = CoverCacheManager(
      fileService: server,
      fileSystem: MemoryCacheSystem(),
      repo: JsonCacheInfoRepository(
        path: io.Directory.systemTemp.createTempSync('covers').path,
      ),
    );
  });

  Future<List<int>> thumbnailBytes(String url) async {
    final info = await cache.getFileFromCache(
      CoverCacheManager.thumbnailKey(url),
    );
    expect(info, isNotNull, reason: 'no thumbnail stored for $url');
    return info!.file.readAsBytes();
  }

  test(
    'a small cover is stored as a JPEG thumbnail, never the original',
    () async {
      await cache.fetchThumbnail('https://cdn/small.png');
      final bytes = await thumbnailBytes('https://cdn/small.png');
      expect(_isJpeg(bytes), isTrue);
      expect(img.decodeJpg(Uint8List.fromList(bytes))!.width, 300);
      expect(await cache.getFileFromCache('https://cdn/small.png'), isNull);
      expect(await cache.isCached('https://cdn/small.png'), isTrue);
    },
  );

  test('cachedCoverUri is the file of the stored cover, no download', () async {
    final url = 'https://cdn/small.png';
    expect(await cache.cachedCoverUri(Uri.parse(url), fetch: false), isNull);
    expect(server.downloads, isEmpty);
    await cache.fetchThumbnail(url);
    final uri = await cache.cachedCoverUri(Uri.parse(url), fetch: false);
    final stored = await cache.getFileFromCache(
      CoverCacheManager.thumbnailKey(url),
    );
    expect(uri, stored!.file.uri);
    expect(server.downloads, [url]);
  });

  test(
    'cachedCoverUri fetches a missing cover and prefers a full-size one',
    () async {
      final url = 'https://cdn/big.png';
      final uri = await cache.cachedCoverUri(Uri.parse(url));
      expect(uri, isNotNull);
      expect(server.downloads, [url]);
      final full = await cache.putFile(url, _png(10, 10));
      expect(await cache.cachedCoverUri(Uri.parse(url)), full.uri);
    },
  );

  test('a big cover is resized to 600 px and stored as a JPEG', () async {
    await cache.fetchThumbnail('https://cdn/big.png');
    final bytes = await thumbnailBytes('https://cdn/big.png');
    expect(_isJpeg(bytes), isTrue);
    final decoded = img.decodeJpg(Uint8List.fromList(bytes))!;
    expect((decoded.width, decoded.height), (600, 400));
    expect(await cache.getFileFromCache('https://cdn/big.png'), isNull);
  });

  test(
    'a big cover is encoded once (the resizer path is not redone)',
    () async {
      await cache.fetchThumbnail('https://cdn/big.png');
      final first = await cache.getFileFromCache(
        CoverCacheManager.thumbnailKey('https://cdn/big.png'),
      );
      await cache.fetchThumbnail('https://cdn/big.png');
      final second = await cache.getFileFromCache(
        CoverCacheManager.thumbnailKey('https://cdn/big.png'),
      );
      expect(second!.file.path, first!.file.path);
      expect(server.downloads, ['https://cdn/big.png']);
    },
  );

  test(
    'overlapping requests for a small cover all get an existing file',
    () async {
      // The preloader and two CoverImage sizes can ask for the same cover at
      // once; none may end with a file another request already deleted.
      Future<FileInfo> last() async {
        FileInfo? info;
        await for (final r in cache.getImageFile(
          'https://cdn/small.png',
          maxWidth: coverDiskSide,
          maxHeight: coverDiskSide,
        )) {
          if (r is FileInfo) info = r;
        }
        return info!;
      }

      final results = await Future.wait([for (var i = 0; i < 4; i++) last()]);
      for (final info in results) {
        expect(await info.file.exists(), isTrue);
        expect(_isJpeg(await info.file.readAsBytes()), isTrue);
      }
      expect(server.downloads, ['https://cdn/small.png']);
    },
  );

  test('a small cover keeps a longer HTTP lifetime than the floor', () async {
    server.validFor['https://cdn/small.png'] = const Duration(days: 90);
    await cache.fetchThumbnail('https://cdn/small.png');
    final info = await cache.getFileFromCache(
      CoverCacheManager.thumbnailKey('https://cdn/small.png'),
    );
    expect(
      info!.validTill.isAfter(DateTime.now().add(const Duration(days: 89))),
      isTrue,
    );
  });

  test('a short HTTP lifetime gets the 30-day floor', () async {
    await cache.fetchThumbnail('https://cdn/small.png');
    final info = await cache.getFileFromCache(
      CoverCacheManager.thumbnailKey('https://cdn/small.png'),
    );
    expect(
      info!.validTill.isAfter(DateTime.now().add(const Duration(days: 29))),
      isTrue,
    );
  });

  test('a cached cover is not downloaded again', () async {
    await cache.fetchThumbnail('https://cdn/small.png');
    await cache.fetchThumbnail('https://cdn/small.png');
    expect(server.downloads, ['https://cdn/small.png']);
  });
}
