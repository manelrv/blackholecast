import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/theme/bhc_colors.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'lists_support.dart';

void main() {
  testWidgets('Spanish: library section, list screen and editor', (
    tester,
  ) async {
    await openLibraryWith(
      tester,
      lists: [listOf()],
      locale: 'es',
      size: const Size(800, 3200),
    );
    expect(find.text('Listas'), findsOneWidget);
    expect(find.text('Nueva lista'), findsOneWidget);
    expect(find.text('3 episodios · 1 h 30 min'), findsOneWidget);

    await openListScreen(tester);
    expect(find.text('Reproducir todo'), findsOneWidget);
    await tester.tap(find.byTooltip('Editar'));
    await tester.pumpAndSettle();
    expect(find.text('Editar lista'), findsOneWidget);
    expect(find.text('Sin reproducir'), findsOneWidget);
    expect(find.text('Coinciden 3 episodios'), findsOneWidget);
    expect(find.text('Próximamente'), findsNothing);
    expect(find.text('Descarga automática'), findsOneWidget);
  });

  testWidgets('Catalan: library section, list screen and editor', (
    tester,
  ) async {
    await openLibraryWith(
      tester,
      lists: [listOf()],
      locale: 'ca',
      size: const Size(800, 3200),
    );
    expect(find.text('Llistes'), findsOneWidget);
    expect(find.text('Nova llista'), findsOneWidget);
    expect(find.text('3 episodis · 1 h 30 min'), findsOneWidget);

    await openListScreen(tester);
    expect(find.text('Reprodueix-ho tot'), findsOneWidget);
    await tester.tap(find.byTooltip('Edita'));
    await tester.pumpAndSettle();
    expect(find.text('Edita la llista'), findsOneWidget);
    expect(find.text('Sense reproduir'), findsOneWidget);
    expect(find.text('Coincideixen 3 episodis'), findsOneWidget);
    expect(find.text('Aviat'), findsNothing);
    expect(find.text('Descàrrega automàtica'), findsOneWidget);
  });

  test('ICU plurals of the lists strings, en, es, ca', () {
    for (final (code, one, other, queued) in [
      (
        'en',
        'Matches 1 episode',
        'Matches 2 episodes',
        '1 queued episode will be removed.',
      ),
      (
        'es',
        'Coincide 1 episodio',
        'Coinciden 2 episodios',
        'Se quitará 1 episodio de la cola.',
      ),
      (
        'ca',
        'Coincideix 1 episodi',
        'Coincideixen 2 episodis',
        "Se'n traurà 1 episodi de la cua.",
      ),
    ]) {
      final l10n = lookupAppLocalizations(Locale(code));
      expect(l10n.smartListPreview(1), one);
      expect(l10n.smartListPreview(2), other);
      expect(l10n.smartListReplaceQueueBody(1), queued);
      expect(
        l10n.smartListPodcastsSelected(1),
        isNot(l10n.smartListPodcastsSelected(2)),
      );
    }
  });

  test('list colour markers: six distinct tones, none amber, both themes', () {
    for (final colours in [BhcColors.dark, BhcColors.light]) {
      final markers = {
        for (final c in SmartListColour.values) c: colours.listMarker(c),
      };
      expect(markers.values.toSet(), hasLength(6));
      for (final m in markers.values) {
        expect(m, isNot(colours.ring));
        final hue = HSLColor.fromColor(m).hue;
        final saturation = HSLColor.fromColor(m).saturation;
        // Amber sits near hue 35: a marker is either grey-ish or far from it.
        expect(saturation < 0.2 || (hue - 35).abs() > 15, isTrue, reason: '$m');
      }
    }
  });
}
