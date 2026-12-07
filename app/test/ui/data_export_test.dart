import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_data_exporter.dart';
import '../support/fake_opml_files.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

Future<void> openAndTap(
  WidgetTester tester,
  FakeDataExporter exporter,
  FakeFileSharer sharer, {
  String locale = 'en',
}) async {
  await pumpApp(
    tester,
    FakePodcastRepository(),
    locale: locale,
    overrides: [
      dataExporterProvider.overrideWithValue(exporter),
      fileSharerProvider.overrideWithValue(sharer),
    ],
  );
  await openYouEntry(
    tester,
    lookupAppLocalizations(Locale(locale)).settingsTitle,
  );
  final tile = find.byKey(const ValueKey('settings-export-all'));
  await tester.scrollUntilVisible(tile, 200);
  await tester.tap(tile);
  await tester.pump();
}

void main() {
  testWidgets('the settings entry shows its title and hint', (tester) async {
    await pumpApp(tester, FakePodcastRepository());
    await openYouEntry(tester, l10n.settingsTitle);
    await tester.scrollUntilVisible(find.text(l10n.settingsExportAllData), 200);
    expect(find.text(l10n.settingsExportAllData), findsOneWidget);
    expect(find.text(l10n.settingsExportAllDataHint), findsOneWidget);
    expect(find.text(l10n.settingsExportOpml), findsOneWidget);
  });

  testWidgets('shows progress while building, then shares the ZIP', (
    tester,
  ) async {
    final exporter = FakeDataExporter();
    final sharer = FakeFileSharer();
    await openAndTap(tester, exporter, sharer);
    expect(exporter.calls, 1);
    expect(find.byKey(const ValueKey('data-export-progress')), findsOneWidget);
    expect(find.text(l10n.exportAllPreparing), findsOneWidget);
    expect(sharer.shared, isEmpty);

    exporter.progress(1, 4);
    await tester.pump();
    expect(find.text(l10n.exportAllTranscripts(1, 4)), findsOneWidget);

    exporter.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('data-export-progress')), findsNothing);
    final file = sharer.shared.single;
    expect(file.fileName, 'blackholecast-export-2026-12-07.zip');
    expect(file.mimeType, 'application/zip');
    expect(file.bytes, [80, 75, 5, 6]);
    expect(file.origin, isNotNull);
    expect(find.text(l10n.exportAllFailed), findsNothing);
  });

  testWidgets('a failed build says so and shares nothing', (tester) async {
    final exporter = FakeDataExporter();
    final sharer = FakeFileSharer();
    await openAndTap(tester, exporter, sharer);
    exporter.fail();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('data-export-progress')), findsNothing);
    expect(find.text(l10n.exportAllFailed), findsOneWidget);
    expect(sharer.shared, isEmpty);
  });

  testWidgets('a share failure says so', (tester) async {
    final exporter = FakeDataExporter();
    final sharer = FakeFileSharer()..error = StateError('no share');
    await openAndTap(tester, exporter, sharer);
    exporter.complete();
    await tester.pumpAndSettle();
    expect(find.text(l10n.exportAllFailed), findsOneWidget);
  });

  for (final locale in ['es', 'ca']) {
    testWidgets('$locale: the entry is translated', (tester) async {
      final t = lookupAppLocalizations(Locale(locale));
      await openAndTap(
        tester,
        FakeDataExporter(),
        FakeFileSharer(),
        locale: locale,
      );
      expect(find.text(t.exportAllPreparing), findsOneWidget);
      expect(t.settingsExportAllData, isNot(l10n.settingsExportAllData));
      expect(
        t.settingsExportAllDataHint,
        isNot(l10n.settingsExportAllDataHint),
      );
      expect(t.exportAllPreparing, isNot(l10n.exportAllPreparing));
      expect(t.exportAllFailed, isNot(l10n.exportAllFailed));
      expect(t.exportAllTranscripts(1, 2), contains('1'));
    });
  }
}
