import 'package:blackholecast/ui/settings/settings_screen.dart'
    show SettingsSection;
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/my_files_auto_delete.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_state_repository.dart';
import '../support/fake_local_files.dart';
import '../support/fake_podcast_repository.dart';
import '../support/local_file_samples.dart';
import '../support/pump_app.dart';

AppLocalizations l(String locale) => lookupAppLocalizations(Locale(locale));

const playedRow = ValueKey('settings-auto-delete-played');
const unplayedRow = ValueKey('settings-auto-delete-unplayed');

Future<void> open(
  WidgetTester tester, {
  MemoryAutoDeleteStore? store,
  FakeLocalFileLibrary? library,
  FakeEpisodeStateRepository? states,
  DateTime Function()? clock,
  String locale = 'en',
}) async {
  await pumpApp(
    tester,
    FakePodcastRepository(),
    locale: locale,
    autoDeleteStore: store,
    localFiles: library,
    episodeStates: states,
    autoDeleteClock: clock,
  );
  await openSettingsSection(
    tester,
    l(locale).settingsTitle,
    SettingsSection.downloads,
  );
  await tester.scrollUntilVisible(
    find.byKey(unplayedRow),
    200,
    scrollable: find.byType(Scrollable).first,
  );
}

Future<void> choose(
  WidgetTester tester,
  ValueKey<String> row,
  String label,
) async {
  await tester.ensureVisible(find.byKey(row));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(row));
  await tester.pumpAndSettle();
  await tester.tap(
    find.descendant(of: find.byType(SimpleDialog), matching: find.text(label)),
  );
  await tester.pumpAndSettle();
}

/// Settings > Storage: the two automatic-deletion settings of My files (S9).
void main() {
  final en = l('en');

  testWidgets('the group and both rows are under Storage, both on Never', (
    tester,
  ) async {
    await open(tester);
    expect(find.text(en.myFilesAutoDeleteTitle), findsOneWidget);
    expect(find.text(en.myFilesAutoDeleteHint), findsOneWidget);
    expect(find.text(en.myFilesAutoDeletePlayedTitle), findsOneWidget);
    expect(find.text(en.myFilesAutoDeleteUnplayedTitle), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(playedRow), matching: find.text('Never')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(unplayedRow),
        matching: find.text('Never'),
      ),
      findsOneWidget,
    );
    expect(find.text(en.myFilesAutoDeleteUnplayedHint), findsOneWidget);
  });

  testWidgets('the played choices: Never, when finished, 1, 7 and 30 days', (
    tester,
  ) async {
    await open(tester);
    await tester.ensureVisible(find.byKey(playedRow));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(playedRow));
    await tester.pumpAndSettle();
    expect(
      [
        'Never',
        'When finished',
        '1 day after finishing',
        '7 days after finishing',
        '30 days after finishing',
      ].map(
        (t) => find
            .descendant(of: find.byType(SimpleDialog), matching: find.text(t))
            .evaluate()
            .length,
      ),
      everyElement(1),
    );
    expect(en.myFilesAutoDeleteAfterFinishing(7), '7 days after finishing');
  });

  testWidgets('the unplayed choices: Never, 30, 60 and 90 days after adding', (
    tester,
  ) async {
    await open(tester);
    await tester.ensureVisible(find.byKey(unplayedRow));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(unplayedRow));
    await tester.pumpAndSettle();
    expect(
      [
        'Never',
        '30 days after being added',
        '60 days after being added',
        '90 days after being added',
      ].map(
        (t) => find
            .descendant(of: find.byType(SimpleDialog), matching: find.text(t))
            .evaluate()
            .length,
      ),
      everyElement(1),
    );
  });

  testWidgets('choosing stores it on the device and the row shows it', (
    tester,
  ) async {
    final store = MemoryAutoDeleteStore();
    await open(tester, store: store);
    await choose(tester, playedRow, en.myFilesAutoDeleteAfterFinishing(7));
    await choose(tester, unplayedRow, en.myFilesAutoDeleteAfterAdding(60));
    final settings = await store.readSettings();
    expect(settings.played, PlayedFilesRule.afterSevenDays);
    expect(settings.unplayed, UnplayedFilesRule.afterSixtyDays);
    expect(
      find.descendant(
        of: find.byKey(playedRow),
        matching: find.text('7 days after finishing'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(unplayedRow),
        matching: find.text('60 days after being added'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('going back to Never is one choice', (tester) async {
    final store = MemoryAutoDeleteStore(
      settings: const AutoDeleteSettings(
        played: PlayedFilesRule.whenFinished,
        unplayed: UnplayedFilesRule.afterNinetyDays,
      ),
    );
    await open(tester, store: store);
    await choose(tester, playedRow, 'Never');
    await choose(tester, unplayedRow, 'Never');
    expect(await store.readSettings(), const AutoDeleteSettings());
  });

  testWidgets('choosing deletes nothing, even with finished files and "when '
      'finished": the pass runs at the next start, resume or finish', (
    tester,
  ) async {
    final library = FakeLocalFileLibrary([
      localFileOf('done'),
      localFileOf('old', minute: 1),
    ]);
    final states = FakeEpisodeStateRepository()
      ..seed(
        localFilesFeedUrl,
        'done',
        EpisodeState(played: true, playedAt: DateTime.utc(2020)),
      );
    final store = MemoryAutoDeleteStore();
    await open(tester, store: store, library: library, states: states);
    await choose(tester, playedRow, en.myFilesAutoDeleteWhenFinished);
    await tester.runAsync(pumpEventQueue);
    await tester.pump();
    expect(library.deleted, isEmpty);
  });

  testWidgets('choosing an age records which files enter the warning list, '
      'and deletes nothing', (tester) async {
    final now = DateTime.utc(2026, 12, 19, 12);
    final library = FakeLocalFileLibrary([
      LocalFile(
        id: 'old',
        title: 'old',
        path: '/files/old.mp3',
        originalName: 'old.mp3',
        sizeBytes: 1,
        mimeType: 'audio/mpeg',
        addedAt: now.subtract(const Duration(days: 300)),
      ),
    ]);
    final store = MemoryAutoDeleteStore();
    await open(tester, store: store, library: library, clock: () => now);
    await choose(tester, unplayedRow, en.myFilesAutoDeleteAfterAdding(30));
    await tester.runAsync(pumpEventQueue);
    await tester.pump();
    expect((await store.readMarks()).warned, {'old': now});
    expect(library.deleted, isEmpty);
  });

  group('unreadable marks', () {
    final corrupt = MemoryAutoDeleteStore(
      settings: const AutoDeleteSettings(played: PlayedFilesRule.whenFinished),
      marks: const AutoDeleteMarks.corrupt(),
    );

    testWidgets('nothing is said while the marks are readable', (tester) async {
      await open(tester);
      expect(find.text(en.myFilesAutoDeletePaused), findsNothing);
    });

    testWidgets('Settings says it is paused; Reset asks first and Cancel '
        'changes nothing', (tester) async {
      final store = MemoryAutoDeleteStore(
        settings: const AutoDeleteSettings(
          played: PlayedFilesRule.whenFinished,
        ),
        marks: const AutoDeleteMarks.corrupt(),
      );
      await open(tester, store: store);
      expect(find.text(en.myFilesAutoDeletePaused), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const ValueKey('settings-auto-delete-reset')),
      );
      await tester.tap(
        find.byKey(const ValueKey('settings-auto-delete-reset')),
      );
      await tester.pumpAndSettle();
      expect(find.text(en.myFilesAutoDeleteResetTitle), findsOneWidget);
      expect(find.text(en.myFilesAutoDeleteResetBody), findsOneWidget);
      await tester.tap(find.text(en.dialogCancel));
      await tester.pumpAndSettle();
      expect((await store.readMarks()).corrupt, isTrue);
      expect(find.text(en.myFilesAutoDeletePaused), findsOneWidget);
    });

    testWidgets('confirming writes a clean row where every file there is is '
        'kept, and the notice goes', (tester) async {
      final store = MemoryAutoDeleteStore(
        settings: const AutoDeleteSettings(
          played: PlayedFilesRule.whenFinished,
        ),
        marks: const AutoDeleteMarks.corrupt(),
      );
      final library = FakeLocalFileLibrary([
        localFileOf('a'),
        localFileOf('b', minute: 1),
      ]);
      await open(tester, store: store, library: library);
      await tester.ensureVisible(
        find.byKey(const ValueKey('settings-auto-delete-reset')),
      );
      await tester.tap(
        find.byKey(const ValueKey('settings-auto-delete-reset')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('settings-auto-delete-reset-confirm')),
      );
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      final marks = await store.readMarks();
      expect(marks.corrupt, isFalse);
      expect(marks.kept, {'a', 'b'});
      expect(find.text(en.myFilesAutoDeletePaused), findsNothing);
      expect(library.deleted, isEmpty);
    });

    for (final locale in ['es', 'ca']) {
      testWidgets('$locale: the notice and the reset are translated', (
        tester,
      ) async {
        await open(tester, store: corrupt, locale: locale);
        final t = l(locale);
        expect(find.text(t.myFilesAutoDeletePaused), findsOneWidget);
        expect(t.myFilesAutoDeletePaused, isNot(en.myFilesAutoDeletePaused));
        expect(
          t.myFilesAutoDeleteResetBody,
          isNot(en.myFilesAutoDeleteResetBody),
        );
      });
    }
  });

  for (final locale in ['es', 'ca']) {
    testWidgets('$locale: rows and choices are translated', (tester) async {
      await open(tester, locale: locale);
      final t = l(locale);
      expect(find.text(t.myFilesAutoDeleteTitle), findsOneWidget);
      expect(find.text(t.myFilesAutoDeletePlayedTitle), findsOneWidget);
      expect(find.text(t.myFilesAutoDeleteUnplayedTitle), findsOneWidget);
      await tester.tap(find.byKey(unplayedRow));
      await tester.pumpAndSettle();
      expect(find.text(t.myFilesAutoDeleteAfterAdding(90)), findsOneWidget);
      expect(
        t.myFilesAutoDeleteAfterAdding(90),
        isNot(en.myFilesAutoDeleteAfterAdding(90)),
      );
      expect(
        t.myFilesAutoDeleteAfterFinishing(1),
        isNot(t.myFilesAutoDeleteAfterFinishing(7)),
        reason: 'ICU plural: one day / other',
      );
    });
  }
}
