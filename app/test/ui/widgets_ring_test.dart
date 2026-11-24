import 'dart:math' as math;

import 'package:blackholecast/ui/theme/bhc_theme.dart';
import 'package:blackholecast/ui/widgets/cover_image.dart';
import 'package:blackholecast/ui/widgets/hairline_rule.dart';
import 'package:blackholecast/ui/widgets/orbit_ring.dart';
import 'package:blackholecast/ui/widgets/ring_badge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _host(Widget child, {bool disableAnimations = false}) => MaterialApp(
  theme: BhcTheme.dark(),
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: disableAnimations),
    child: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  group('OrbitRing', () {
    testWidgets('paints at the requested size', (tester) async {
      await tester.pumpWidget(_host(const OrbitRing(value: 0.4, size: 120)));
      expect(tester.getSize(find.byType(OrbitRing)), const Size(120, 120));
      expect(find.byKey(const ValueKey('orbit-ring-paint')), findsOneWidget);
    });

    testWidgets('clamps value outside 0..1 without throwing', (tester) async {
      for (final v in [-1.0, 2.5, double.nan]) {
        await tester.pumpWidget(_host(OrbitRing(value: v, size: 80)));
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('rounded variant and child render', (tester) async {
      await tester.pumpWidget(
        _host(
          const OrbitRing(
            value: 0.7,
            size: 104,
            borderRadius: 22,
            inset: 8,
            child: Text('x'),
          ),
        ),
      );
      expect(find.text('x'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('drift animates, and stops under disableAnimations', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(const OrbitRing(value: 0.5, size: 100, drift: true)),
      );
      expect(tester.hasRunningAnimations, isTrue);

      // A fresh tree: MaterialApp does not rebuild an existing home route.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        _host(
          const OrbitRing(value: 0.5, size: 100, drift: true),
          disableAnimations: true,
        ),
      );
      await tester.pump();
      expect(tester.hasRunningAnimations, isFalse);
    });

    test('a small progress keeps a visible arc (min 2 degrees)', () {
      expect(orbitRingSweep(0), 0);
      expect(orbitRingSweep(0.0001), closeTo(2 * math.pi / 180, 1e-9));
      expect(orbitRingSweep(0.0001), orbitRingMinSweep);
      // Above the minimum the sweep is exact.
      expect(orbitRingSweep(0.5), closeTo(math.pi, 1e-9));
      expect(orbitRingSweep(1), closeTo(2 * math.pi, 1e-9));
    });

    testWidgets('tiny progress paints without error in both variants', (
      tester,
    ) async {
      await tester.pumpWidget(_host(const OrbitRing(value: 0.0001, size: 80)));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(
        _host(const OrbitRing(value: 0.0001, size: 80, borderRadius: 20)),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('no animation without drift', (tester) async {
      await tester.pumpWidget(_host(const OrbitRing(value: 0.5, size: 100)));
      expect(tester.hasRunningAnimations, isFalse);
    });
  });

  group('RingBadge', () {
    testWidgets('shows the count in a ring', (tester) async {
      await tester.pumpWidget(_host(const RingBadge(count: 3)));
      expect(find.text('3'), findsOneWidget);
      final box = tester.widget<Container>(find.byType(Container).first);
      final shape = (box.decoration! as ShapeDecoration).shape as StadiumBorder;
      expect(shape.side.color, BhcTheme.dark().colorScheme.primary);
    });

    testWidgets('caps large counts and hides zero', (tester) async {
      await tester.pumpWidget(_host(const RingBadge(count: 120)));
      expect(find.text('99+'), findsOneWidget);
      await tester.pumpWidget(_host(const RingBadge(count: 0)));
      expect(find.byType(Text), findsNothing);
    });
  });

  group('HairlineRule', () {
    testWidgets('single is 1 px, masthead is 4 px', (tester) async {
      await tester.pumpWidget(_host(const HairlineRule()));
      expect(tester.getSize(find.byType(HairlineRule)).height, 1);
      await tester.pumpWidget(_host(const HairlineRule(masthead: true)));
      expect(tester.getSize(find.byType(HairlineRule)).height, 4);
    });
  });

  group('CoverImage', () {
    testWidgets('default stays a rounded square (radius 8)', (tester) async {
      await tester.pumpWidget(_host(const CoverImage(url: null, size: 48)));
      final clip = tester.widget<ClipRRect>(find.byType(ClipRRect));
      expect(clip.borderRadius, BorderRadius.circular(8));
      expect(find.byType(ClipOval), findsNothing);
      expect(tester.getSize(find.byType(CoverImage)), const Size(48, 48));
    });

    testWidgets('radius option', (tester) async {
      await tester.pumpWidget(
        _host(const CoverImage(url: null, size: 48, radius: 15)),
      );
      expect(
        tester.widget<ClipRRect>(find.byType(ClipRRect)).borderRadius,
        BorderRadius.circular(15),
      );
    });

    testWidgets('circle clips to an oval', (tester) async {
      await tester.pumpWidget(
        _host(const CoverImage(url: null, size: 96, circle: true)),
      );
      expect(find.byType(ClipOval), findsOneWidget);
      expect(find.byType(ClipRRect), findsNothing);
      expect(tester.getSize(find.byType(CoverImage)), const Size(96, 96));
    });
  });
}
