import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/add_podcast/search_result_row.dart';
import 'package:blackholecast/ui/shell/app_shell.dart';
import 'package:blackholecast/ui/shell/shell_sidebar.dart';
import 'package:blackholecast/ui/theme/bhc_shapes.dart';
import 'package:blackholecast/ui/theme/bhc_theme.dart';
import 'package:blackholecast/ui/theme/bhc_tokens.dart';
import 'package:blackholecast/ui/widgets/cover_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('the standard shapes are the radius tokens', () {
    const s = BhcShapes.standard;
    expect(s.tile, BhcRadius.tile);
    expect(s.row, BhcRadius.row);
    expect(s.card, BhcRadius.card);
    expect(s.mini, BhcRadius.mini);
    expect(s.small, BhcRadius.small);
    expect(s.cell, BhcRadius.cell);
    expect(s.bar, BhcRadius.bar);
    expect(s.pill, BhcRadius.pill);
  });

  for (final theme in [BhcTheme.dark(), BhcTheme.light()]) {
    test('${theme.brightness.name} theme carries the standard shapes and '
        'builds its Material shapes from them', () {
      expect(theme.extension<BhcShapes>(), BhcShapes.standard);
      final dialog = theme.dialogTheme.shape! as RoundedRectangleBorder;
      expect(dialog.borderRadius, BorderRadius.circular(BhcRadius.mini));
      final chip = theme.chipTheme.shape! as RoundedRectangleBorder;
      expect(chip.borderRadius, BorderRadius.circular(BhcRadius.card));
    });
  }

  test('the Material shapes follow the radii the theme is built with', () {
    final square = BhcShapes.standard.copyWith(card: 0, mini: 0);
    final theme = BhcTheme.dark(shapes: square);
    expect(theme.extension<BhcShapes>(), square);
    final dialog = theme.dialogTheme.shape! as RoundedRectangleBorder;
    expect(dialog.borderRadius, BorderRadius.zero);
    final sheet = theme.bottomSheetTheme.shape! as RoundedRectangleBorder;
    expect(sheet.borderRadius, BorderRadius.zero);
    final chip = theme.chipTheme.shape! as RoundedRectangleBorder;
    expect(chip.borderRadius, BorderRadius.zero);
  });

  test('copyWith changes only the given radius; lerp interpolates', () {
    final square = BhcShapes.standard.copyWith(row: 0);
    expect(square.row, 0);
    expect(square.card, BhcRadius.card);
    final half = BhcShapes.standard.lerp(square, 0.5);
    expect(half.row, BhcRadius.row / 2);
    expect(half.card, BhcRadius.card);
  });

  Future<BorderRadiusGeometry?> coverRadius(
    WidgetTester tester,
    ThemeData theme, {
    double? radius,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: theme,
          home: CoverImage(url: null, size: 40, radius: radius),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.widget<ClipRRect>(find.byType(ClipRRect)).borderRadius;
  }

  testWidgets('a cover takes its default corner from the theme shapes', (
    tester,
  ) async {
    expect(
      await coverRadius(tester, BhcTheme.dark()),
      BorderRadius.circular(8),
    );
    final square = BhcTheme.dark().copyWith(
      extensions: [BhcShapes.standard.copyWith(row: 0)],
    );
    expect(await coverRadius(tester, square), BorderRadius.zero);
    expect(
      await coverRadius(tester, square, radius: 5),
      BorderRadius.circular(5),
    );
  });

  testWidgets('Following keeps 24 dp corners at large text sizes', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: BhcTheme.dark(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(3)),
            child: child!,
          ),
          home: Scaffold(
            body: SearchResultRow(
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
        ),
      ),
    );
    final box = find.ancestor(
      of: find.text('Following'),
      matching: find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).borderRadius != null,
      ),
    );
    final size = tester.getSize(box);
    expect(size.shortestSide, greaterThan(48));
    final decoration =
        tester.widget<DecoratedBox>(box).decoration as BoxDecoration;
    final radius = decoration.borderRadius!.resolve(TextDirection.ltr);
    expect(radius.toRRect(Offset.zero & size).scaleRadii().tlRadiusX, 24);
  });

  testWidgets('sidebar thumbnails take 0.8 of the themed row radius', (
    tester,
  ) async {
    final podcast = Podcast(
      feedUrl: Uri.parse('https://example.com/feed'),
      title: 'Example',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          libraryLayoutProvider.overrideWithValue(
            LibraryLayout(folders: [], loose: [podcast]),
          ),
        ],
        child: MaterialApp(
          theme: BhcTheme.dark(shapes: BhcShapes.standard.copyWith(row: 5)),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: ShellSidebar(
              selected: ShellTab.home,
              labels: [for (final tab in ShellTab.values) tab.name],
              onSelect: (_) {},
              onCollapse: () {},
              onOpenAll: () {},
              onOpenTranscripts: () {},
              onOpenMyFiles: () {},
              onOpenHistory: () {},
              onOpenFolder: (_) {},
              onOpenPodcast: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final clip = find.descendant(
      of: find.byKey(ValueKey('sidebar-podcast-${podcast.feedUrl}')),
      matching: find.byType(ClipRRect),
    );
    expect(
      tester.widget<ClipRRect>(clip).borderRadius,
      BorderRadius.circular(4),
    );
  });
}
