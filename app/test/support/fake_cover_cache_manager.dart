import 'dart:async';

import 'package:blackholecast/data/images/cover_cache_manager.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// One `getImageFile` call made by an image widget.
class ImageRequest {
  const ImageRequest(this.url, this.maxWidth, this.maxHeight);

  final String url;
  final int? maxWidth;
  final int? maxHeight;
}

/// A [CoverCacheManager] that never touches the network or the disk. Widgets
/// asking for an image get an error (or wait forever with [hangImages]); the
/// preloader and Settings talk to the plain-Dart parts below.
class FakeCoverCacheManager implements CoverCacheManager {
  /// Every `getImageFile` call, in order.
  final imageRequests = <ImageRequest>[];

  /// Make `getImageFile` wait forever instead of failing.
  bool hangImages = false;

  /// URLs [isCached] reports as stored.
  final cached = <String>{};

  /// URLs [fetchThumbnail] was asked for, in order.
  final fetched = <String>[];

  /// URLs [fetchThumbnail] fails for.
  final failing = <String>{};

  /// What [sizeBytes] reports.
  int size = 0;

  int clearCalls = 0;

  /// Most [fetchThumbnail] calls running at once.
  int maxConcurrentFetches = 0;
  int _running = 0;

  /// When set, [fetchThumbnail] waits for it.
  Future<void>? fetchGate;

  @override
  Stream<FileResponse> getImageFile(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
    int? maxHeight,
    int? maxWidth,
  }) {
    imageRequests.add(ImageRequest(url, maxWidth, maxHeight));
    if (hangImages) return StreamController<FileResponse>().stream;
    return Stream<FileResponse>.error(Exception('offline'));
  }

  @override
  Future<bool> isCached(String url) async => cached.contains(url);

  @override
  Future<void> fetchThumbnail(String url) async {
    fetched.add(url);
    _running++;
    if (_running > maxConcurrentFetches) maxConcurrentFetches = _running;
    try {
      await fetchGate;
      if (failing.contains(url)) throw Exception('offline');
      cached.add(url);
    } finally {
      _running--;
    }
  }

  @override
  Future<int> sizeBytes() async => size;

  /// When true, [clear] throws (a storage or database error).
  bool clearFails = false;

  @override
  Future<void> clear() async {
    clearCalls++;
    if (clearFails) throw Exception('disk error');
    size = 0;
    cached.clear();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} on the fake');
}
