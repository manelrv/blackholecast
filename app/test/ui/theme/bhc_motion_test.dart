import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/player/player_cover.dart';
import 'package:blackholecast/ui/theme/bhc_colors.dart';
import 'package:blackholecast/ui/theme/bhc_theme.dart';
import 'package:blackholecast/ui/widgets/cover_image.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_cover_cache_manager.dart';

void main() {
  test('the standard motion keeps the durations the components used', () {
    const m = BhcMotion.standard;
    expect(m.fade, const Duration(milliseconds: 150));
    expect(m.scroll, const Duration(milliseconds: 250));
    expect(m.satellite, const Duration(seconds: 1));
  });

  test('copyWith replaces only the given durations', () {
    final m = BhcMotion.standard.copyWith(fade: const Duration(seconds: 2));
    expect(m.fade, const Duration(seconds: 2));
    expect(m.scroll, BhcMotion.standard.scroll);
    expect(m.satellite, BhcMotion.standard.satellite);
  });

  test('BhcTheme carries the motion it is built with', () {
    const slow = BhcMotion(fade: Duration(seconds: 2));
    expect(BhcTheme.dark().extension<BhcMotion>(), BhcMotion.standard);
    expect(BhcTheme.dark(motion: slow).extension<BhcMotion>(), slow);
    expect(BhcTheme.light(motion: slow).extension<BhcMotion>(), slow);
  });

  testWidgets('the cover fade follows the theme', (tester) async {
    final cache = FakeCoverCacheManager()..hangImages = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [coverCacheManagerProvider.overrideWithValue(cache)],
        child: MaterialApp(
          theme: BhcTheme.dark(
            motion: const BhcMotion(fade: Duration(milliseconds: 900)),
          ),
          home: Center(
            child: CoverImage(
              url: Uri.parse('https://example.com/c.jpg'),
              size: 48,
            ),
          ),
        ),
      ),
    );
    final image = tester.widget<CachedNetworkImage>(
      find.byType(CachedNetworkImage),
    );
    expect(image.fadeInDuration, const Duration(milliseconds: 900));
  });

  testWidgets('the satellite catch-up follows the theme', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: BhcTheme.dark(
            motion: const BhcMotion(satellite: Duration(seconds: 3)),
          ),
          home: const Center(child: PlayerCover(url: null, progress: 0.5)),
        ),
      ),
    );
    final tween = tester.widget<TweenAnimationBuilder<double>>(
      find.byType(TweenAnimationBuilder<double>),
    );
    expect(tween.duration, const Duration(seconds: 3));
  });
}
