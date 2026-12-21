import 'package:blackholecast/ui/settings/settings_screen.dart'
    show SettingsSection;
import 'package:blackholecast/domain/data_import.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_data_importer.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

Future<void> openAndTap(
  WidgetTester tester,
  FakeDataImporter importer,
  FakeDataArchivePicker picker, {
  String locale = 'en',
}) async {
  await pumpApp(
    tester,
    FakePodcastRepository(),
    locale: locale,
    overrides: [
      dataImporterProvider.overrideWithValue(importer),
      dataArchivePickerProvider.overrideWithValue(picker),
    ],
  );
  await openSettingsSection(
    tester,
    lookupAppLocalizations(Locale(locale)).settingsTitle,
    SettingsSection.data,
  );
  final tile = find.byKey(const ValueKey('settings-import-all'));
  await tester.scrollUntilVisible(tile, 200);
  await tester.tap(tile);
  await tester.pumpAndSettle();
}

const summary = DataImportSummary(
  counts: {
    DataImportType.subscriptions: DataImportCounts(
      added: 3,
      updated: 1,
      skipped: 2,
    ),
    DataImportType.bookmarks: DataImportCounts(skipped: 4, notImportable: 2),
    DataImportType.queue: DataImportCounts(notImportable: 1),
  },
  transcriptFilesFailed: 2,
  statsFromOtherDevices: true,
);

void main() {
  testWidgets('the entry sits next to the export and says it never deletes', (
    tester,
  ) async {
    await pumpApp(tester, FakePodcastRepository());
    await openSettingsSection(tester, l10n.settingsTitle, SettingsSection.data);
    await tester.scrollUntilVisible(find.text(l10n.settingsImportAllData), 200);
    expect(find.text(l10n.settingsImportAllData), findsOneWidget);
    expect(find.text(l10n.settingsImportAllDataHint), findsOneWidget);
    expect(find.text(l10n.settingsExportAllData), findsOneWidget);
    expect(l10n.settingsImportAllDataHint, contains('nothing is deleted'));
  });

  testWidgets('picks a file, confirms, shows progress, then the summary', (
    tester,
  ) async {
    final importer = FakeDataImporter();
    final picker = FakeDataArchivePicker(bytes: [1, 2, 3]);
    await openAndTap(tester, importer, picker);

    // The confirmation says it merges and never deletes, and nothing runs yet.
    expect(find.byKey(const ValueKey('data-import-confirm')), findsOneWidget);
    expect(find.text(l10n.importAllConfirmBody), findsOneWidget);
    expect(l10n.importAllConfirmBody, contains('Nothing is deleted'));
    expect(importer.archives, isEmpty);

    await tester.tap(find.byKey(const ValueKey('data-import-confirm-action')));
    await tester.pump();
    expect(importer.archives.single, [1, 2, 3]);
    expect(find.byKey(const ValueKey('data-import-progress')), findsOneWidget);
    expect(find.text(l10n.importAllReading), findsOneWidget);

    importer.stage(DataImportStage.merging);
    await tester.pump();
    expect(find.text(l10n.importAllMerging), findsOneWidget);

    importer.complete(summary);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('data-import-progress')), findsNothing);
    expect(find.byKey(const ValueKey('data-import-summary')), findsOneWidget);
    expect(
      find.text(l10n.importAllCounts(l10n.importTypeSubscriptions, 3, 1, 2)),
      findsOneWidget,
    );
    expect(
      find.text(l10n.importAllCounts(l10n.importTypeBookmarks, 0, 0, 4)),
      findsOneWidget,
    );
    // Items whose identifier the export removed are said, per type.
    expect(
      find.text(l10n.importAllNotImportable(l10n.importTypeBookmarks, 2)),
      findsOneWidget,
    );
    expect(
      find.text(l10n.importAllNotImportable(l10n.importTypeQueue, 1)),
      findsOneWidget,
    );
    expect(
      find.text(l10n.importAllCounts(l10n.importTypeQueue, 0, 0, 0)),
      findsNothing,
    );
    expect(find.text(l10n.importAllTranscriptsFailed(2)), findsOneWidget);
    expect(find.text(l10n.importAllStatsLocal), findsOneWidget);
    // A type the file had nothing of is not listed.
    expect(find.textContaining(l10n.importTypeHistory), findsNothing);
  });

  testWidgets('the summary names the favourite radio stations in the app '
      'language', (tester) async {
    final importer = FakeDataImporter();
    await openAndTap(
      tester,
      importer,
      FakeDataArchivePicker(bytes: [1]),
      locale: 'es',
    );
    await tester.tap(find.byKey(const ValueKey('data-import-confirm-action')));
    await tester.pump();
    importer.complete(
      const DataImportSummary(
        counts: {DataImportType.radio: DataImportCounts(added: 2, skipped: 1)},
      ),
    );
    await tester.pumpAndSettle();
    final es = lookupAppLocalizations(const Locale('es'));
    expect(es.importTypeRadio, 'Emisoras de radio');
    expect(
      find.text(es.importAllCounts(es.importTypeRadio, 2, 0, 1)),
      findsOneWidget,
    );
  });

  testWidgets('cancelling the confirmation imports nothing', (tester) async {
    final importer = FakeDataImporter();
    await openAndTap(tester, importer, FakeDataArchivePicker(bytes: [1]));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(importer.archives, isEmpty);
    expect(find.byKey(const ValueKey('data-import-confirm')), findsNothing);
  });

  testWidgets('cancelling the file picker does nothing', (tester) async {
    final importer = FakeDataImporter();
    final picker = FakeDataArchivePicker();
    await openAndTap(tester, importer, picker);
    expect(picker.calls, 1);
    expect(find.byKey(const ValueKey('data-import-confirm')), findsNothing);
    expect(importer.archives, isEmpty);
  });

  testWidgets('an empty file says there was nothing to import', (tester) async {
    final importer = FakeDataImporter();
    await openAndTap(tester, importer, FakeDataArchivePicker(bytes: [1]));
    await tester.tap(find.byKey(const ValueKey('data-import-confirm-action')));
    await tester.pump();
    importer.complete(const DataImportSummary(counts: {}));
    await tester.pumpAndSettle();
    expect(find.text(l10n.importAllStatsLocal), findsNothing);
    expect(find.text(l10n.importAllNothing), findsOneWidget);
  });

  group('a refused file says why and that nothing was imported', () {
    final cases = {
      DataImportFailure.unreadable: l10n.importAllErrorUnreadable,
      DataImportFailure.notAnExport: l10n.importAllErrorNotExport,
      DataImportFailure.unsupportedVersion: l10n.importAllErrorVersion,
      DataImportFailure.malformed: l10n.importAllErrorMalformed,
      DataImportFailure.tooLarge: l10n.importAllErrorTooLarge,
      DataImportFailure.unsafePath: l10n.importAllErrorUnsafe,
      DataImportFailure.checksumMismatch: l10n.importAllErrorChecksum,
      DataImportFailure.failed: l10n.importAllErrorFailed,
    };
    for (final MapEntry(key: failure, value: message) in cases.entries) {
      testWidgets(failure.name, (tester) async {
        final importer = FakeDataImporter();
        await openAndTap(tester, importer, FakeDataArchivePicker(bytes: [1]));
        await tester.tap(
          find.byKey(const ValueKey('data-import-confirm-action')),
        );
        await tester.pump();
        importer.fail(DataImportException(failure, 'history.json'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('data-import-error')), findsOneWidget);
        expect(find.text(l10n.importAllErrorTitle), findsOneWidget);
        expect(find.text(message), findsOneWidget);
        expect(
          find.text(l10n.importAllErrorFile('history.json')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('data-import-summary')), findsNothing);
      });
    }

    testWidgets('a file too large for the picker is refused before reading', (
      tester,
    ) async {
      final importer = FakeDataImporter();
      await openAndTap(
        tester,
        importer,
        FakeDataArchivePicker(
          error: const DataImportException(DataImportFailure.tooLarge),
        ),
      );
      expect(find.text(l10n.importAllErrorTooLarge), findsOneWidget);
      expect(importer.archives, isEmpty);
    });

    testWidgets('a file that cannot be read says so', (tester) async {
      final importer = FakeDataImporter();
      await openAndTap(
        tester,
        importer,
        FakeDataArchivePicker(error: StateError('no access')),
      );
      expect(find.text(l10n.importAllReadFailed), findsOneWidget);
      expect(importer.archives, isEmpty);
    });

    testWidgets('an unexpected error is a failed import', (tester) async {
      final importer = FakeDataImporter();
      await openAndTap(tester, importer, FakeDataArchivePicker(bytes: [1]));
      await tester.tap(
        find.byKey(const ValueKey('data-import-confirm-action')),
      );
      await tester.pump();
      importer.fail(StateError('boom'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.importAllErrorFailed), findsOneWidget);
    });
  });

  for (final locale in ['es', 'ca']) {
    testWidgets('$locale: the import is translated', (tester) async {
      final t = lookupAppLocalizations(Locale(locale));
      await openAndTap(
        tester,
        FakeDataImporter(),
        FakeDataArchivePicker(bytes: [1]),
        locale: locale,
      );
      expect(find.text(t.importAllConfirmTitle), findsOneWidget);
      for (final (translated, english) in [
        (t.settingsImportAllData, l10n.settingsImportAllData),
        (t.settingsImportAllDataHint, l10n.settingsImportAllDataHint),
        (t.importAllConfirmTitle, l10n.importAllConfirmTitle),
        (t.importAllConfirmBody, l10n.importAllConfirmBody),
        (t.importAllReading, l10n.importAllReading),
        (t.importAllMerging, l10n.importAllMerging),
        (t.importAllDoneTitle, l10n.importAllDoneTitle),
        (t.importAllNothing, l10n.importAllNothing),
        (t.importTypeSubscriptions, l10n.importTypeSubscriptions),
        (t.importTypeEpisodes, l10n.importTypeEpisodes),
        (t.importTypeQueue, l10n.importTypeQueue),
        (t.importAllErrorTitle, l10n.importAllErrorTitle),
        (t.importAllErrorUnreadable, l10n.importAllErrorUnreadable),
        (t.importAllErrorNotExport, l10n.importAllErrorNotExport),
        (t.importAllErrorVersion, l10n.importAllErrorVersion),
        (t.importAllErrorMalformed, l10n.importAllErrorMalformed),
        (t.importAllErrorTooLarge, l10n.importAllErrorTooLarge),
        (t.importAllErrorUnsafe, l10n.importAllErrorUnsafe),
        (t.importAllErrorChecksum, l10n.importAllErrorChecksum),
        (t.importAllErrorFailed, l10n.importAllErrorFailed),
        (t.importAllReadFailed, l10n.importAllReadFailed),
        (t.importAllStatsLocal, l10n.importAllStatsLocal),
      ]) {
        expect(translated, isNot(english));
      }
      expect(
        t.importAllCounts('X', 3, 1, 2),
        allOf(contains('3'), contains('2')),
      );
      expect(t.importAllTranscriptsFailed(2), contains('2'));
      expect(
        t.importAllNotImportable('X', 2),
        allOf(contains('X'), contains('2')),
      );
      expect(
        t.importAllNotImportable('X', 2),
        isNot(l10n.importAllNotImportable('X', 2)),
      );
      expect(
        t.importAllNotImportable('X', 1),
        isNot(t.importAllNotImportable('X', 2)),
      );
    });
  }
}
