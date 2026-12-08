import 'dart:convert';

import 'package:blackholecast/domain/data_import.dart';
import 'package:blackholecast/domain/opml_files.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_data_importer.dart';
import '../support/fake_incoming_opml_source.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

const _opml = '''<?xml version="1.0"?>
<opml version="2.0"><body>
  <outline type="rss" text="Orbit Notes" xmlUrl="https://orbit.example.com/feed.xml"/>
</body></opml>''';

Future<void> _pump(
  WidgetTester tester,
  FakeIncomingOpmlSource source,
  FakeDataImporter importer,
) => pumpApp(
  tester,
  FakePodcastRepository(),
  overrides: [
    incomingOpmlSourceProvider.overrideWithValue(source),
    dataImporterProvider.overrideWithValue(importer),
  ],
);

void main() {
  testWidgets('a dropped OPML opens the import preview', (tester) async {
    final source = FakeIncomingOpmlSource();
    final importer = FakeDataImporter();
    await _pump(tester, source, importer);

    source.open(
      OpenedOpmlFile(fileName: 'Podcasts.OPML', bytes: utf8.encode(_opml)),
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.opmlImportTitle), findsOneWidget);
    expect(find.text('Orbit Notes'), findsOneWidget);
    expect(find.byKey(const ValueKey('data-import-confirm')), findsNothing);
    expect(importer.archives, isEmpty);
  });

  testWidgets('a dropped ZIP asks for confirmation and imports nothing yet', (
    tester,
  ) async {
    final source = FakeIncomingOpmlSource();
    final importer = FakeDataImporter();
    await _pump(tester, source, importer);

    source.open(OpenedOpmlFile(fileName: 'export.ZIP', bytes: [1, 2, 3]));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('data-import-confirm')), findsOneWidget);
    expect(find.text(l10n.opmlImportTitle), findsNothing);
    expect(importer.archives, isEmpty);

    // Cancel: still nothing imported.
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(importer.archives, isEmpty);
  });

  testWidgets('a confirmed dropped ZIP runs the import with its bytes', (
    tester,
  ) async {
    final source = FakeIncomingOpmlSource();
    final importer = FakeDataImporter();
    await _pump(tester, source, importer);

    source.open(OpenedOpmlFile(fileName: 'export.zip', bytes: [1, 2, 3]));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('data-import-confirm-action')));
    await tester.pump();
    expect(importer.archives.single, [1, 2, 3]);

    importer.fail(const DataImportException(DataImportFailure.notAnExport));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('data-import-error')), findsOneWidget);
    expect(find.text(l10n.importAllErrorNotExport), findsOneWidget);
  });

  for (final (failure, message) in [
    (OpenedOpmlFailure.tooLarge, l10n.importAllErrorTooLarge),
    (OpenedOpmlFailure.unreadable, l10n.importAllErrorUnreadable),
  ]) {
    testWidgets('a ZIP the system could not read: $failure', (tester) async {
      final source = FakeIncomingOpmlSource();
      final importer = FakeDataImporter();
      await _pump(tester, source, importer);

      source.open(OpenedOpmlFile(fileName: 'export.zip', failure: failure));
      await tester.pumpAndSettle();

      expect(find.text(message), findsOneWidget);
      expect(find.byKey(const ValueKey('data-import-confirm')), findsNothing);
      expect(importer.archives, isEmpty);
    });
  }
}
