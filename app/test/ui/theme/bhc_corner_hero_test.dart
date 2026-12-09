import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/add_podcast/search_result_row.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/player/player_cover.dart';
import 'package:blackholecast/ui/theme/bhc_shapes.dart';
import 'package:blackholecast/ui/theme/bhc_theme.dart';
import 'package:blackholecast/ui/theme/bhc_tokens.dart';
import 'package:blackholecast/ui/widgets/cover_image.dart';
import 'package:blackholecast/ui/widgets/filled_search_field.dart';
import 'package:blackholecast/ui/widgets/orbit_ring.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';
import '../../support/pump_app.dart' show episodeOf, podcastOf;

const _chamfer = BhcShapes(
  tile: 12,
  row: 8,
  card: 10,
  mini: 12,
  small: 5,
  cell: 3,
  bar: 0,
  pill: 8,
  corner: BhcCorner.chamfer,
  hero: BhcHero.square,
);

const _roundSquare = BhcShapes(hero: BhcHero.square);

Future<void> _pumpMini(WidgetTester tester, BhcShapes shapes) async {
  final podcast = podcastOf('Alpha', episodes: [episodeOf('Pilot')]);
  await tester.pumpWidget(
    _app(
      shapes,
      const MiniPlayer(),
      overrides: [
        episodePlayerProvider.overrideWithValue(FakeEpisodePlayer()),
        playbackStateProvider.overrideWith(
          (ref) => Stream.value(
            PlaybackState(podcast: podcast, episode: podcast.episodes.single),
          ),
        ),
      ],
    ),
  );
  await tester.pumpAndSettle();
}

/// The grid of points of [size] inside [shape]'s outer path, as a string.
String _fill(OutlinedBorder shape, Size size) {
  final path = shape.getOuterPath(Offset.zero & size);
  final b = StringBuffer();
  for (var y = 0.5; y < size.height; y += 1) {
    for (var x = 0.5; x < size.width; x += 1) {
      b.write(path.contains(Offset(x, y)) ? '#' : '.');
    }
    b.write('\n');
  }
  return b.toString();
}

Widget _app(
  BhcShapes shapes,
  Widget home, {
  List<Override> overrides = const [],
}) => ProviderScope(
  overrides: overrides,
  child: MaterialApp(
    theme: BhcTheme.dark(shapes: shapes),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: Scaffold(body: Center(child: home)),
  ),
);

Finder _ringPaint() => find.byKey(const ValueKey('orbit-ring-paint'));

/// The ring painter's rounded-square radius (null: a circle).
double? _ringRadius(WidgetTester tester) =>
    (tester.widget<CustomPaint>(_ringPaint()).painter! as dynamic).borderRadius
        as double?;

void main() {
  group('BhcShapes corner and hero', () {
    test('default to round and circle', () {
      expect(BhcShapes.standard.corner, BhcCorner.round);
      expect(BhcShapes.standard.hero, BhcHero.circle);
    });

    test('the shared border is the same rounded rectangle as before', () {
      expect(
        BhcShapes.standard.border(BhcShapes.standard.card),
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BhcRadius.card),
        ),
      );
      const side = BorderSide(width: 2);
      expect(
        BhcShapes.standard.border(BhcRadius.mini, side: side),
        RoundedRectangleBorder(
          side: side,
          borderRadius: BorderRadius.circular(BhcRadius.mini),
        ),
      );
      expect(
        BhcShapes.standard.border(BhcRadius.mini, topOnly: true),
        RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(BhcRadius.mini),
          ),
        ),
      );
    });

    test('chamfer cuts the top-left and bottom-right corners only', () {
      final border = _chamfer.border(10);
      expect(border, const BhcChamferBorder(cut: 10));
      final path = border.getOuterPath(const Rect.fromLTWH(0, 0, 100, 60));
      expect(path.contains(const Offset(1, 1)), isFalse);
      expect(path.contains(const Offset(99, 59)), isFalse);
      expect(path.contains(const Offset(99, 1)), isTrue);
      expect(path.contains(const Offset(1, 59)), isTrue);
      expect(path.contains(const Offset(50, 30)), isTrue);
    });

    test('chamfer with topOnly cuts only the top-left corner', () {
      final path = _chamfer
          .border(10, topOnly: true)
          .getOuterPath(const Rect.fromLTWH(0, 0, 100, 60));
      expect(path.contains(const Offset(1, 1)), isFalse);
      expect(path.contains(const Offset(99, 59)), isTrue);
    });

    test('the decoration is a BoxDecoration when round, a shape when '
        'chamfer', () {
      const side = BorderSide(color: Color(0xFFFFFFFF));
      final round = BhcShapes.standard.decoration(
        14,
        color: const Color(0xFF123456),
        side: side,
      ) as BoxDecoration;
      expect(round.borderRadius, BorderRadius.circular(14));
      expect(round.color, const Color(0xFF123456));
      expect(round.border, Border.all(color: const Color(0xFFFFFFFF)));
      final cut = _chamfer.decoration(
        10,
        color: const Color(0xFF123456),
        side: side,
      ) as ShapeDecoration;
      expect(cut.shape, isA<BhcChamferBorder>());
      expect(cut.color, const Color(0xFF123456));
    });

    test('copyWith changes only the given style; lerp switches at 0.5', () {
      final c = BhcShapes.standard.copyWith(corner: BhcCorner.chamfer);
      expect(c.corner, BhcCorner.chamfer);
      expect(c.hero, BhcHero.circle);
      expect(c.card, BhcRadius.card);
      expect(BhcShapes.standard.lerp(_chamfer, 0.49).corner, BhcCorner.round);
      expect(BhcShapes.standard.lerp(_chamfer, 0.49).hero, BhcHero.circle);
      expect(BhcShapes.standard.lerp(_chamfer, 0.5).corner, BhcCorner.chamfer);
      expect(BhcShapes.standard.lerp(_chamfer, 0.5).hero, BhcHero.square);
      expect(_chamfer.lerp(BhcShapes.standard, 0.5).corner, BhcCorner.round);
    });
  });

  group('Material sub-themes follow the corner style', () {
    test('standard keeps the rounded rectangles', () {
      final t = BhcTheme.dark();
      expect(t.dialogTheme.shape, isA<RoundedRectangleBorder>());
      expect(t.bottomSheetTheme.shape, isA<RoundedRectangleBorder>());
      expect(t.chipTheme.shape, isA<RoundedRectangleBorder>());
      expect(t.snackBarTheme.shape, isA<RoundedRectangleBorder>());
    });

    for (final theme in [
      BhcTheme.dark(shapes: _chamfer),
      BhcTheme.light(shapes: _chamfer),
    ]) {
      test('chamfer builds chamfered ${theme.brightness.name} sub-themes', () {
        final dialog = theme.dialogTheme.shape! as BhcChamferBorder;
        expect(dialog.cut, 12);
        expect(dialog.bottomRight, isTrue);
        expect(dialog.side, isNot(BorderSide.none));
        // The exception: a sheet's bottom sits on the screen edge.
        final sheet = theme.bottomSheetTheme.shape! as BhcChamferBorder;
        expect(sheet.cut, 12);
        expect(sheet.bottomRight, isFalse);
        final chip = theme.chipTheme.shape! as BhcChamferBorder;
        expect(chip.cut, 10);
        expect(chip.bottomRight, isTrue);
        expect(theme.snackBarTheme.shape, isA<BhcChamferBorder>());
      });
    }
  });

  group('components follow the corner style', () {
    testWidgets('a list thumbnail is clipped to a chamfer', (tester) async {
      await tester.pumpWidget(
        _app(_chamfer, const CoverImage(url: null, size: 40, radius: 8)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ClipRRect), findsNothing);
      final clip = tester.widget<ClipPath>(find.byType(ClipPath));
      final path = clip.clipper!.getClip(const Size(40, 40));
      expect(path.contains(const Offset(1, 1)), isFalse);
      expect(path.contains(const Offset(39, 39)), isFalse);
      expect(path.contains(const Offset(39, 1)), isTrue);
    });

    testWidgets('a standard thumbnail is still a ClipRRect', (tester) async {
      await tester.pumpWidget(
        _app(BhcShapes.standard, const CoverImage(url: null, size: 40)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ClipPath), findsNothing);
      expect(
        tester.widget<ClipRRect>(find.byType(ClipRRect)).borderRadius,
        BorderRadius.circular(BhcRadius.row * 0.8),
      );
    });

    testWidgets('the mini player thumbnail is chamfered', (tester) async {
      await _pumpMini(tester, _chamfer);
      expect(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.byType(ClipRRect),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.byType(ClipPath),
        ),
        findsWidgets,
      );
    });

    testWidgets('the mini player body is chamfered, and square in standard', (
      tester,
    ) async {
      await _pumpMini(tester, _chamfer);
      final body = tester.widget<Material>(
        find
            .descendant(
              of: find.byType(MiniPlayer),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(body.shape, isA<BhcChamferBorder>());
      expect(body.clipBehavior, Clip.antiAlias);

      await _pumpMini(tester, BhcShapes.standard);
      final plain = tester.widget<Material>(
        find
            .descendant(
              of: find.byType(MiniPlayer),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(plain.shape, isNull);
      expect(plain.clipBehavior, Clip.none);
    });

    testWidgets('the search field fill is chamfered', (tester) async {
      await tester.pumpWidget(
        _app(
          _chamfer,
          SizedBox(
            width: 300,
            child: FilledSearchField(
              controller: TextEditingController(),
              hint: 'Search',
              onChanged: (_) {},
            ),
          ),
        ),
      );
      final field = tester.widget<TextField>(find.byType(TextField));
      final border = field.decoration!.border!;
      expect(border, isNot(isA<OutlineInputBorder>()));
      final path = border.getOuterPath(const Rect.fromLTWH(0, 0, 100, 40));
      expect(path.contains(const Offset(1, 1)), isFalse);
      expect(path.contains(const Offset(99, 1)), isTrue);
    });

    testWidgets('the Following pill is a chamfered shape', (tester) async {
      await tester.pumpWidget(
        _app(
          _chamfer,
          SearchResultRow(
            result: SearchResult(
              feedUrl: Uri.parse('https://example.com/feed'),
              title: 'Example',
              source: SearchSource.itunes,
            ),
            following: true,
            busy: false,
            enabled: true,
            onOpen: () {},
            onFollow: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final box = find.ancestor(
        of: find.text('Following'),
        matching: find.byWidgetPredicate(
          (w) => w is DecoratedBox && w.decoration is ShapeDecoration,
        ),
      );
      final deco =
          tester.widget<DecoratedBox>(box).decoration as ShapeDecoration;
      expect(deco.shape, isA<BhcChamferBorder>());
    });
  });

  group('hero shape', () {
    const cover = PlayerCover(url: null, progress: 0.4);

    testWidgets('circle (standard): circular cover and ring, a satellite', (
      tester,
    ) async {
      await tester.pumpWidget(_app(BhcShapes.standard, cover));
      await tester.pumpAndSettle();
      expect(find.byType(ClipOval), findsOneWidget);
      expect(find.byType(PlayerSatellite), findsOneWidget);
      expect(_ringRadius(tester), isNull);
    });

    testWidgets('square: the cover and the ring are rounded squares', (
      tester,
    ) async {
      await tester.pumpWidget(_app(_roundSquare, cover));
      await tester.pumpAndSettle();
      expect(find.byType(ClipOval), findsNothing);
      expect(
        tester.widget<ClipRRect>(find.byType(ClipRRect)).borderRadius,
        BorderRadius.circular(BhcRadius.tile),
      );
      expect(_ringRadius(tester), BhcRadius.tile);
      expect(find.byType(PlayerSatellite), findsNothing);
      final shadows = tester
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .map((d) => d.decoration)
          .whereType<BoxDecoration>()
          .where((d) => d.boxShadow != null);
      expect(shadows, isNotEmpty);
      expect(shadows.every((d) => d.shape == BoxShape.rectangle), isTrue);
    });

    testWidgets('square with chamfer: the cover is chamfered', (tester) async {
      await tester.pumpWidget(_app(_chamfer, cover));
      await tester.pumpAndSettle();
      expect(find.byType(ClipOval), findsNothing);
      expect(find.byType(ClipPath), findsOneWidget);
    });

    testWidgets('an explicit ring radius wins over the hero shape', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          BhcShapes.standard,
          const OrbitRing(value: 0.3, size: 100, borderRadius: 7),
        ),
      );
      expect(_ringRadius(tester), 7);
    });

    Future<OutlinedBorder> playShape(WidgetTester tester, BhcShapes s) async {
      await tester.pumpWidget(
        _app(
          s,
          PlayPauseButton(
            state: const PlaybackState(),
            player: FakeEpisodePlayer(),
            primary: true,
          ),
        ),
      );
      // The app animates a theme change; the shape switches halfway.
      await tester.pumpAndSettle();
      final style = tester
          .widget<FilledButton>(find.byType(FilledButton))
          .style!;
      return style.shape!.resolve({})!;
    }

    testWidgets('the play button is a circle, or a square when the hero is', (
      tester,
    ) async {
      expect(await playShape(tester, BhcShapes.standard), isA<CircleBorder>());
      expect(
        await playShape(tester, _roundSquare),
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BhcRadius.tile),
        ),
      );
      expect(await playShape(tester, _chamfer), isA<BhcChamferBorder>());
    });
  });

  group('verify fixes', () {
    testWidgets('a drifting ring survives circle -> square -> circle', (
      tester,
    ) async {
      Future<void> show(BhcShapes shapes) async {
        await tester.pumpWidget(
          _app(shapes, const OrbitRing(value: 0.3, size: 100, drift: true)),
        );
        await tester.pump(const Duration(milliseconds: 250));
      }

      await show(BhcShapes.standard);
      await show(_roundSquare);
      await show(BhcShapes.standard);
      expect(tester.takeException(), isNull);
      expect(_ringRadius(tester), isNull);
    });

    test('a chamfer cut is exact on a shallow box', () {
      final path = _chamfer
          .border(10)
          .getOuterPath(const Rect.fromLTWH(0, 0, 100, 16));
      expect(path.contains(const Offset(1, 8.5)), isFalse);
      expect(path.contains(const Offset(99, 7.5)), isFalse);
      expect(path.contains(const Offset(1, 9.5)), isTrue);
      expect(path.contains(const Offset(99, 6.5)), isTrue);
    });

    test('an oversized cut is bounded to the box', () {
      final path = _chamfer
          .border(50)
          .getOuterPath(const Rect.fromLTWH(0, 0, 100, 16));
      expect(path.contains(const Offset(50, 8)), isTrue);
      expect(path.contains(const Offset(1, 1)), isFalse);
      expect(path.contains(const Offset(99, 15)), isFalse);
      expect(path.getBounds().size, const Size(100, 16));
    });

    testWidgets('the search field has the same size round and chamfered', (
      tester,
    ) async {
      Future<Size> size(BhcShapes shapes) async {
        await tester.pumpWidget(
          _app(
            shapes,
            SizedBox(
              width: 300,
              child: FilledSearchField(
                controller: TextEditingController(),
                hint: 'Search',
                onChanged: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        return tester.getSize(find.byType(InputDecorator));
      }

      final round = await size(const BhcShapes(card: 10));
      final cut = await size(_chamfer);
      expect(cut, round);
    });

    group('the primary button follows the pill', () {
      Future<OutlinedBorder> button(WidgetTester tester, BhcShapes s) async {
        await tester.pumpWidget(
          _app(
            s,
            FilledButton.icon(
              onPressed: () {},
              icon: const Icon(Icons.play_arrow),
              label: const Text('Play'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        return tester
                .widget<Material>(
                  find
                      .descendant(
                        of: find.byType(FilledButton),
                        matching: find.byType(Material),
                      )
                      .first,
                )
                .shape!
            as OutlinedBorder;
      }

      const size = Size(120, 40);

      testWidgets('standard keeps the stadium', (tester) async {
        final shape = await button(tester, BhcShapes.standard);
        expect(_fill(shape, size), _fill(const StadiumBorder(), size));
      });

      testWidgets('chamfer cuts it', (tester) async {
        final shape = await button(tester, _chamfer);
        final path = shape.getOuterPath(Offset.zero & size);
        expect(path.contains(const Offset(1, 1)), isFalse);
        expect(path.contains(const Offset(119, 39)), isFalse);
        expect(path.contains(const Offset(119, 1)), isTrue);
      });

      testWidgets('pill 0 makes it a rectangle', (tester) async {
        final shape = await button(tester, const BhcShapes(pill: 0));
        final path = shape.getOuterPath(Offset.zero & size);
        for (final p in const [
          Offset(0.5, 0.5),
          Offset(119.5, 0.5),
          Offset(0.5, 39.5),
          Offset(119.5, 39.5),
        ]) {
          expect(path.contains(p), isTrue);
        }
      });
    });
  });

  test('an oversized chamfer leaves a usable square interior', () {
    final path = const BhcChamferBorder(
      cut: 999,
    ).getOuterPath(const Rect.fromLTWH(0, 0, 40, 40));
    expect(path.contains(const Offset(20, 21)), isTrue);
    expect(path.contains(const Offset(1, 1)), isFalse);
    expect(path.contains(const Offset(39, 39)), isFalse);
  });

  test('the inner chamfer is inset perpendicular to the diagonal', () {
    final path = const BhcChamferBorder(
      cut: 10,
      side: BorderSide(width: 1),
    ).getInnerPath(const Rect.fromLTWH(0, 0, 100, 60));
    expect(path.contains(const Offset(6, 5.3)), isFalse);
    expect(path.contains(const Offset(6, 5.6)), isTrue);
  });
}
