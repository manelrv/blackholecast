import 'package:blackholecast/domain/local_files.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_local_files.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/local_file_samples.dart';
import '../../support/pump_app.dart';
import 'my_files_helpers.dart';

Future<void> openMenu(WidgetTester tester, String id) async {
  await tester.tap(
    find.descendant(
      of: find.byKey(ValueKey('my-file-$id')),
      matching: find.byTooltip(l10n.myFilesOptions),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  late FakeLocalFileLibrary library;
  late FakeEpisodeStateRepository states;

  Future<void> open(WidgetTester tester, [List<LocalFile>? files]) async {
    library = FakeLocalFileLibrary(
      files ??
          [
            localFileOf(
              'a',
              title: 'Tune',
              duration: const Duration(minutes: 4),
            ),
          ],
    );
    states = FakeEpisodeStateRepository();
    await pumpApp(
      tester,
      FakePodcastRepository(),
      episodeStates: states,
      localFiles: library,
    );
    await openMyFilesOver(tester);
  }

  group('mark played', () {
    testWidgets('marks a file played, then unplayed, in the local state', (
      tester,
    ) async {
      await open(tester);
      await openMenu(tester, 'a');
      expect(find.text(l10n.episodeMenuMarkUnplayed), findsNothing);
      await tester.tap(find.text(l10n.episodeMenuMarkPlayed));
      await tester.pumpAndSettle();
      expect((await states.get(localFilesFeedUrl, 'a')).played, isTrue);
      expect(find.text(l10n.myFilesRowPlayed), findsOneWidget);

      await openMenu(tester, 'a');
      expect(find.text(l10n.episodeMenuMarkPlayed), findsNothing);
      await tester.tap(find.text(l10n.episodeMenuMarkUnplayed));
      await tester.pumpAndSettle();
      expect((await states.get(localFilesFeedUrl, 'a')).played, isFalse);
      expect(find.text(l10n.myFilesRowPlayed), findsNothing);
    });

    testWidgets('does not offer Up Next yet', (tester) async {
      await open(tester);
      await openMenu(tester, 'a');
      expect(find.text(l10n.myFilesRename), findsOneWidget);
      expect(find.text(l10n.myFilesDelete), findsOneWidget);
      expect(find.textContaining('Up Next'), findsNothing);
    });
  });

  group('rename', () {
    testWidgets('shows the new title and leaves the tags alone', (
      tester,
    ) async {
      await open(tester);
      await openMenu(tester, 'a');
      await tester.tap(find.text(l10n.myFilesRename));
      await tester.pumpAndSettle();
      expect(find.text(l10n.myFilesRenameHelper), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('my-files-rename')))
            .controller!
            .text,
        'Tune',
      );
      await tester.enterText(
        find.byKey(const ValueKey('my-files-rename')),
        'Better name',
      );
      await tester.tap(find.text(l10n.myFilesSave));
      await tester.pumpAndSettle();
      expect(find.text('Better name'), findsOneWidget);
      expect(find.text('Tune'), findsNothing);
      expect((await library.get('a'))!.title, 'Tune');
      expect((await library.get('a'))!.renamedTitle, 'Better name');
    });

    testWidgets('cancel keeps the title; a blank title can be saved', (
      tester,
    ) async {
      await open(tester);
      await openMenu(tester, 'a');
      await tester.tap(find.text(l10n.myFilesRename));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('my-files-rename')),
        'Other',
      );
      await tester.tap(find.text(l10n.dialogCancel));
      await tester.pumpAndSettle();
      expect(find.text('Tune'), findsOneWidget);
      expect((await library.get('a'))!.renamedTitle, isNull);
      await openMenu(tester, 'a');
      await tester.tap(find.text(l10n.myFilesRename));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('my-files-rename')),
        '  ',
      );
      await tester.pump();
      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, l10n.myFilesSave),
            )
            .onPressed,
        isNotNull,
      );
    });
  });

  group('delete', () {
    testWidgets(
      'asks first, says the original is not touched, then removes it',
      (tester) async {
        await open(tester, [
          localFileOf('a', title: 'Tune'),
          localFileOf('b', title: 'Other', minute: 1),
        ]);
        await openMenu(tester, 'a');
        await tester.tap(find.text(l10n.myFilesDelete));
        await tester.pumpAndSettle();
        expect(find.text(l10n.myFilesDeleteTitle('Tune')), findsOneWidget);
        expect(find.text(l10n.myFilesDeleteBody), findsOneWidget);
        expect(l10n.myFilesDeleteBody, contains('original'));

        await tester.tap(find.text(l10n.dialogCancel));
        await tester.pumpAndSettle();
        expect(library.deleted, isEmpty);
        expect(find.text('Tune'), findsOneWidget);

        await openMenu(tester, 'a');
        await tester.tap(find.text(l10n.myFilesDelete));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(TextButton, l10n.myFilesDelete));
        await tester.pumpAndSettle();
        expect(library.deleted, ['a']);
        expect(find.text('Tune'), findsNothing);
        expect(find.text('Other'), findsOneWidget);
      },
    );
  });
}
