import 'dart:io';

import 'package:blackholecast/data/images/cover_cache_manager.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/widgets/cover_image.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_cover_cache_manager.dart';

void main() {
  late FakeCoverCacheManager cache;
  final url = Uri.parse('https://example.com/cover.jpg');

  setUp(() {
    cache = FakeCoverCacheManager();
    // The decoded-image cache is global: the same url would not ask again.
    TestWidgetsFlutterBinding.ensureInitialized();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  });

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    double devicePixelRatio = 1,
  }) => tester.pumpWidget(
    ProviderScope(
      overrides: [coverCacheManagerProvider.overrideWithValue(cache)],
      child: MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(devicePixelRatio: devicePixelRatio),
          child: Center(child: child),
        ),
      ),
    ),
  );

  Finder icon() => find.byIcon(Icons.podcasts);

  testWidgets('a null url shows the placeholder and asks for nothing', (
    tester,
  ) async {
    await pump(tester, const CoverImage(url: null, size: 48));
    expect(icon(), findsOneWidget);
    expect(find.byType(CachedNetworkImage), findsNothing);
    expect(cache.imageRequests, isEmpty);
  });

  testWidgets('a file url is read from disk, asks the cache for nothing and '
      'falls back to the placeholder when the file is missing', (tester) async {
    final dir = Directory.systemTemp.createTempSync('cover_file');
    addTearDown(() => dir.deleteSync(recursive: true));
    await pump(
      tester,
      CoverImage(url: Uri.file('${dir.path}/missing.jpg'), size: 48),
    );
    // The disk read runs outside the fake clock.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
    expect(find.byType(CachedNetworkImage), findsNothing);
    expect(cache.imageRequests, isEmpty);
    expect(icon(), findsOneWidget);
    final image = tester.widget<Image>(find.byType(Image));
    expect(image.image, isA<ResizeImage>());
  });

  testWidgets('a failed load keeps the placeholder', (tester) async {
    await pump(tester, CoverImage(url: url, size: 48));
    await tester.pumpAndSettle();
    expect(icon(), findsOneWidget);
    expect(tester.getSize(find.byType(CoverImage)), const Size(48, 48));
  });

  testWidgets('while loading the placeholder shows', (tester) async {
    cache.hangImages = true;
    await pump(tester, CoverImage(url: url, size: 48));
    await tester.pump();
    expect(icon(), findsOneWidget);
  });

  testWidgets('the image comes from the cache manager, stored at 600 px', (
    tester,
  ) async {
    await pump(tester, CoverImage(url: url, size: 48));
    await tester.pumpAndSettle();
    expect(cache.imageRequests, hasLength(1));
    final request = cache.imageRequests.single;
    expect(request.url, url.toString());
    expect(request.maxWidth, coverDiskSide);
    expect(request.maxHeight, coverDiskSide);
  });

  testWidgets('decodes at size x device pixel ratio', (tester) async {
    cache.hangImages = true;
    await pump(tester, CoverImage(url: url, size: 48), devicePixelRatio: 2.625);
    final image = tester.widget<CachedNetworkImage>(
      find.byType(CachedNetworkImage),
    );
    expect(image.memCacheWidth, 126);
    // Width only: a non-square cover keeps its proportions (BoxFit.cover
    // crops it) instead of being squeezed into a square.
    expect(image.memCacheHeight, isNull);
    expect(image.maxWidthDiskCache, coverDiskSide);
  });

  testWidgets('the decoded size never exceeds the stored size', (tester) async {
    cache.hangImages = true;
    await pump(tester, CoverImage(url: url, size: 400), devicePixelRatio: 3);
    final image = tester.widget<CachedNetworkImage>(
      find.byType(CachedNetworkImage),
    );
    expect(image.memCacheWidth, coverDiskSide);
    expect(image.memCacheHeight, isNull);
  });

  testWidgets('fades in over 150 ms', (tester) async {
    cache.hangImages = true;
    await pump(tester, CoverImage(url: url, size: 48));
    final image = tester.widget<CachedNetworkImage>(
      find.byType(CachedNetworkImage),
    );
    expect(image.fadeInDuration, const Duration(milliseconds: 150));
  });

  testWidgets('circle and radius still clip', (tester) async {
    cache.hangImages = true;
    await pump(tester, CoverImage(url: url, size: 96, circle: true));
    expect(find.byType(ClipOval), findsOneWidget);
    await pump(tester, CoverImage(url: url, size: 96, radius: 15));
    expect(
      tester.widget<ClipRRect>(find.byType(ClipRRect)).borderRadius,
      BorderRadius.circular(15),
    );
  });
}
