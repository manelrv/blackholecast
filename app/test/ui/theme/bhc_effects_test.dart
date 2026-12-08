import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/player/player_cover.dart';
import 'package:blackholecast/ui/theme/bhc_colors.dart';
import 'package:blackholecast/ui/theme/bhc_effects.dart';
import 'package:blackholecast/ui/theme/bhc_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';

List<BoxShadow> _shadows(WidgetTester tester) => [
  for (final box in tester.widgetList<DecoratedBox>(find.byType(DecoratedBox)))
    if (box.decoration case BoxDecoration(:final boxShadow?)) ...boxShadow,
];

Widget _host(ThemeData theme, Widget child) => ProviderScope(
  child: MaterialApp(
    theme: theme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  test('the standard effects are the glow and shadows of the app today', () {
    const e = BhcEffects.standard;
    expect(e.playButtonShadow, isA<BhcShadow>());
    expect(e.playButtonShadow.opacity, 0.38);
    expect(e.playButtonShadow.blur, 34);
    expect(e.playButtonShadow.spread, 3);
    expect(e.coverShadow.opacity, 0.42);
    expect(e.coverShadow.blur, 64);
    expect(e.coverShadow.spread, 6);
    expect(e.glowFalloff, 0.23);
    expect(e.topGlowOpacity, 0.13);
    expect(e.welcomeGlowOpacity, 0.13);
  });

  test('the light effects drop the cover shadow and the library glow', () {
    const e = BhcEffects.light;
    expect(e.coverShadow, BhcShadow.none);
    expect(e.topGlowOpacity, 0);
    expect(e.playButtonShadow, BhcEffects.standard.playButtonShadow);
    expect(e.welcomeGlowOpacity, 0.13);
  });

  test(
    'a shadow paints with the tint of the component, none paints nothing',
    () {
      const tint = Color(0xFF123456);
      final shadows = BhcEffects.standard.playButtonShadow.boxShadows(tint);
      expect(shadows, hasLength(1));
      expect(shadows.single.color, tint.withValues(alpha: 0.38));
      expect(shadows.single.blurRadius, 34);
      expect(shadows.single.spreadRadius, 3);
      expect(BhcShadow.none.boxShadows(tint), isEmpty);
    },
  );

  test(
    'copyWith replaces only the given fields and lerp reaches both ends',
    () {
      final changed = BhcEffects.standard.copyWith(glowFalloff: 0.5);
      expect(changed.glowFalloff, 0.5);
      expect(changed.coverShadow, BhcEffects.standard.coverShadow);
      expect(BhcEffects.standard.lerp(changed, 0).glowFalloff, 0.23);
      expect(BhcEffects.standard.lerp(changed, 1).glowFalloff, 0.5);
      expect(
        BhcEffects.standard.lerp(changed, 0.5).glowFalloff,
        closeTo(0.365, 1e-9),
      );
    },
  );

  test('standard cover and library effects switch with brightness', () {
    final dark = BhcTheme.dark();
    final light = BhcTheme.light();
    for (final (from, to) in [(dark, light), (light, dark)]) {
      for (final t in [0.25, 0.5, 0.75]) {
        final theme = ThemeData.lerp(from, to, t);
        final effects = theme.extension<BhcEffects>()!;
        final expected = theme.brightness == Brightness.dark
            ? BhcEffects.standard
            : BhcEffects.light;
        expect(effects.coverShadow, expected.coverShadow, reason: '$t');
        expect(effects.topGlowOpacity, expected.topGlowOpacity, reason: '$t');
      }
    }
  });

  testWidgets('a light theme without the extension gets the light effects', (
    tester,
  ) async {
    late BhcEffects effects;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(),
        home: Builder(
          builder: (context) {
            effects = BhcEffects.of(context);
            return const SizedBox();
          },
        ),
      ),
    );
    expect(effects, BhcEffects.light);
  });

  test('BhcTheme carries the effects it is built with', () {
    const flat = BhcEffects(
      playButtonShadow: BhcShadow.none,
      coverShadow: BhcShadow.none,
    );
    expect(BhcTheme.dark().extension<BhcEffects>(), BhcEffects.standard);
    expect(BhcTheme.light().extension<BhcEffects>(), BhcEffects.light);
    expect(BhcTheme.dark(effects: flat).extension<BhcEffects>(), flat);
    expect(BhcTheme.light(effects: flat).extension<BhcEffects>(), flat);
  });

  Widget playButton() => PlayPauseButton(
    state: const PlaybackState(playing: true),
    player: FakeEpisodePlayer(),
    primary: true,
  );

  testWidgets('the primary play button takes its shadow from the theme', (
    tester,
  ) async {
    await tester.pumpWidget(_host(BhcTheme.dark(), playButton()));
    final ring = BhcColors.dark.ring;
    await tester.pumpAndSettle();
    expect(_shadows(tester), [
      BoxShadow(
        color: ring.withValues(alpha: 0.38),
        blurRadius: 34,
        spreadRadius: 3,
      ),
    ]);

    await tester.pumpWidget(
      _host(
        BhcTheme.dark(
          effects: const BhcEffects(
            playButtonShadow: BhcShadow(opacity: 0.5, blur: 10, spread: 1),
          ),
        ),
        playButton(),
      ),
    );
    await tester.pumpAndSettle();
    expect(_shadows(tester), [
      BoxShadow(
        color: ring.withValues(alpha: 0.5),
        blurRadius: 10,
        spreadRadius: 1,
      ),
    ]);

    await tester.pumpWidget(
      _host(
        BhcTheme.dark(
          effects: const BhcEffects(playButtonShadow: BhcShadow.none),
        ),
        playButton(),
      ),
    );
    await tester.pumpAndSettle();
    expect(_shadows(tester), isEmpty);
  });

  testWidgets('the player cover shadow follows the theme', (tester) async {
    Widget cover() => PlayerCover(url: null, progress: 0.5);
    await tester.pumpWidget(_host(BhcTheme.dark(), cover()));
    await tester.pumpAndSettle();
    expect(_shadows(tester), [
      BoxShadow(
        color: BhcColors.dark.glow.withValues(alpha: 0.42),
        blurRadius: 64,
        spreadRadius: 6,
      ),
    ]);

    await tester.pumpWidget(_host(BhcTheme.light(), cover()));
    await tester.pumpAndSettle();
    expect(_shadows(tester), isEmpty);

    await tester.pumpWidget(
      _host(
        BhcTheme.light(
          effects: const BhcEffects(
            coverShadow: BhcShadow(opacity: 0.2, blur: 8, spread: 0),
          ),
        ),
        cover(),
      ),
    );
    await tester.pumpAndSettle();
    expect(_shadows(tester), hasLength(1));
  });
}
