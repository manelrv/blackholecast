import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/my_files_auto_delete.dart';
import 'package:blackholecast/domain/my_files_view.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_local_files.dart';
import 'my_files_helpers.dart';

/// "Will be deleted soon" at the top of My files (I42, S9).
void main() {
  const day = Duration(days: 1);
  final now = DateTime.utc(2026, 12, 19, 12);
  const s30 = AutoDeleteSettings(unplayed: UnplayedFilesRule.afterThirtyDays);

  LocalFile aged(String id, int days, {String? album}) => LocalFile(
    id: id,
    title: id,
    album: album,
    path: '/files/$id.mp3',
    originalName: '$id.mp3',
    sizeBytes: 1000,
    mimeType: 'audio/mpeg',
    addedAt: now.subtract(day * days),
  );

  Future<void> open(
    WidgetTester tester,
    List<LocalFile> files, {
    AutoDeleteSettings settings = s30,
    AutoDeleteMarks marks = const AutoDeleteMarks(),
    MemoryAutoDeleteStore? store,
    MyFilesView view = const MyFilesView(),
    FakeEpisodeStateRepository? states,
    FakeEpisodePlayer? player,
    String locale = 'en',
  }) => openMyFiles(
    tester,
    library: FakeLocalFileLibrary(files),
    autoDelete:
        store ?? MemoryAutoDeleteStore(settings: settings, marks: marks),
    clock: () => now,
    viewStore: MemoryMyFilesViewStore(view),
    locale: locale,
    states: states,
    player: player,
  );

  const soon = ValueKey('my-files-soon');

  group('when it shows', () {
    testWidgets('never with both settings Never, however old the files', (
      tester,
    ) async {
      await open(tester, [
        aged('a', 400),
      ], settings: const AutoDeleteSettings());
      expect(find.byKey(soon), findsNothing);
      expect(find.text(l10n.myFilesSoonTitle), findsNothing);
      expect(find.byKey(const ValueKey('my-file-a')), findsOneWidget);
    });

    testWidgets('never when a setting is on but nothing qualifies', (
      tester,
    ) async {
      await open(tester, [aged('a', 10)]);
      expect(find.byKey(soon), findsNothing);
    });

    testWidgets('never for the played setting alone', (tester) async {
      await open(
        tester,
        [aged('a', 400)],
        settings: const AutoDeleteSettings(
          played: PlayedFilesRule.afterThirtyDays,
        ),
      );
      expect(find.byKey(soon), findsNothing);
    });

    testWidgets('not for a file that is played or started', (tester) async {
      final states = FakeEpisodeStateRepository()
        ..seed(
          localFilesFeedUrl,
          'p',
          EpisodeState(played: true, playedAt: now),
        )
        ..seed(
          localFilesFeedUrl,
          's',
          const EpisodeState(position: Duration(minutes: 2)),
        );
      await open(tester, [aged('p', 40), aged('s', 40)], states: states);
      expect(find.byKey(soon), findsNothing);
    });
  });

  group('what it shows', () {
    testWidgets('title, count, the explanation, days left, Keep and the link '
        'to the settings; the file stays in the list too', (tester) async {
      await open(tester, [aged('a', 26), aged('b', 24), aged('c', 5)]);
      expect(find.byKey(soon), findsOneWidget);
      expect(find.text(l10n.myFilesSoonTitle), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('my-files-soon-count')))
            .data,
        '2',
      );
      expect(find.text(l10n.myFilesSoonExplanation(30)), findsOneWidget);
      // The window is observed: a file first listed now has 7 days left, even
      // when its age says fewer.
      expect(find.text(l10n.myFilesSoonDue(7)), findsNWidgets(2));
      expect(find.byKey(const ValueKey('my-files-keep-a')), findsOneWidget);
      expect(find.byKey(const ValueKey('my-files-keep-b')), findsOneWidget);
      expect(find.byKey(const ValueKey('my-files-keep-c')), findsNothing);
      expect(find.text(l10n.myFilesSoonKeep), findsNWidgets(2));
      expect(
        find.byKey(const ValueKey('my-files-soon-settings')),
        findsOneWidget,
      );
      expect(find.text(l10n.myFilesSoonSettings), findsOneWidget);
      // Still in the normal list.
      expect(find.byKey(const ValueKey('my-file-a')), findsOneWidget);
      expect(find.byKey(const ValueKey('my-file-c')), findsOneWidget);
    });

    testWidgets('days left follow the marks: one day is "tomorrow"', (
      tester,
    ) async {
      await open(tester, [
        aged('a', 29),
      ], marks: AutoDeleteMarks(warned: {'a': now.subtract(day * 6)}));
      expect(find.text(l10n.myFilesSoonDue(1)), findsOneWidget);
      expect(l10n.myFilesSoonDue(1), 'Deleted tomorrow');
      expect(l10n.myFilesSoonDue(3), 'Deleted in 3 days');
    });

    testWidgets('the soonest file is first', (tester) async {
      await open(
        tester,
        [aged('a', 25), aged('b', 29)],
        marks: AutoDeleteMarks(
          warned: {'a': now.subtract(day * 5), 'b': now.subtract(day * 5)},
        ),
      );
      final b = tester.getTopLeft(find.byKey(const ValueKey('my-soon-file-b')));
      final a = tester.getTopLeft(find.byKey(const ValueKey('my-soon-file-a')));
      expect(b.dy, lessThan(a.dy));
    });

    testWidgets('opening it records the warning, so what is shown is what '
        'is kept: the file can go 7 days later, not before', (tester) async {
      final store = MemoryAutoDeleteStore(settings: s30);
      await open(tester, [aged('old', 300)], store: store);
      expect((await store.readMarks()).warned, {'old': now});
    });
  });

  group('a file that is due', () {
    testWidgets('and loaded in the player says it goes when released, not '
        '"tomorrow"; unloaded it shows its days', (tester) async {
      final file = aged('old', 100);
      final player = FakeEpisodePlayer();
      await player.play(file.podcast, file.episode);
      await open(
        tester,
        [file],
        marks: AutoDeleteMarks(warned: {'old': now.subtract(day * 9)}),
        player: player,
      );
      expect(find.text(l10n.myFilesSoonDueWhenReleased), findsOneWidget);
      expect(find.text(l10n.myFilesSoonDue(1)), findsNothing);
      expect(l10n.myFilesSoonDueWhenReleased, 'Goes when you stop playing it');
      expect(find.byKey(soon), findsOneWidget, reason: 'still listed');
    });
  });

  group('above the groups', () {
    for (final group in [
      LocalFileGroupBy.none,
      LocalFileGroupBy.album,
      LocalFileGroupBy.artist,
      LocalFileGroupBy.status,
    ]) {
      testWidgets('with grouping ${group.name} it is above the list and the '
          'groups', (tester) async {
        await open(tester, [
          aged('a', 26, album: 'Album'),
          aged('b', 1, album: 'Album'),
        ], view: MyFilesView(group: group));
        final section = tester.getTopLeft(find.byKey(soon)).dy;
        expect(find.byKey(const ValueKey('my-soon-file-a')), findsOneWidget);
        final below = group == LocalFileGroupBy.none
            ? find.byKey(const ValueKey('my-file-b'))
            : find.byWidgetPredicate((w) {
                final k = w.key;
                return k is ValueKey<String> &&
                    k.value.startsWith('my-files-group-');
              });
        expect(below, findsWidgets);
        expect(section, lessThan(tester.getTopLeft(below.first).dy));
        // Groups start collapsed; the section does not.
        if (group != LocalFileGroupBy.none) {
          expect(find.byKey(const ValueKey('my-file-b')), findsNothing);
          expect(find.byKey(const ValueKey('my-files-keep-a')), findsOneWidget);
        }
      });
    }
  });

  group('Keep', () {
    testWidgets('takes the file out of the section, keeps it in My files, '
        'exempts it and says so', (tester) async {
      final store = MemoryAutoDeleteStore(settings: s30);
      final library = FakeLocalFileLibrary([aged('a', 26), aged('b', 26)]);
      await openMyFiles(
        tester,
        library: library,
        autoDelete: store,
        clock: () => now,
      );
      await tester.tap(find.byKey(const ValueKey('my-files-keep-a')));
      await tester.pumpAndSettle();
      expect((await store.readMarks()).kept, {'a'});
      expect(find.byKey(const ValueKey('my-files-keep-a')), findsNothing);
      expect(find.byKey(const ValueKey('my-files-keep-b')), findsOneWidget);
      expect(find.byKey(const ValueKey('my-file-a')), findsOneWidget);
      expect(find.text(l10n.myFilesSoonKept('a')), findsOneWidget);
      expect(library.deleted, isEmpty);
    });

    testWidgets('keeping the last one removes the whole section', (
      tester,
    ) async {
      await open(tester, [aged('a', 26)]);
      await tester.tap(find.byKey(const ValueKey('my-files-keep-a')));
      await tester.pumpAndSettle();
      expect(find.byKey(soon), findsNothing);
    });
  });

  group('the link', () {
    testWidgets('opens the settings at the My files deletion rows', (
      tester,
    ) async {
      await open(tester, [aged('a', 26)]);
      await tester.tap(find.byKey(const ValueKey('my-files-soon-settings')));
      await tester.pumpAndSettle();
      expect(find.text(l10n.myFilesAutoDeleteTitle), findsOneWidget);
      expect(
        find.byKey(const ValueKey('settings-auto-delete-unplayed')),
        findsOneWidget,
      );
    });
  });

  for (final locale in ['es', 'ca']) {
    testWidgets('$locale: the section is translated', (tester) async {
      await open(tester, [aged('a', 26)], locale: locale);
      final l = lookupAppLocalizations(Locale(locale));
      expect(find.text(l.myFilesSoonTitle), findsOneWidget);
      expect(find.text(l.myFilesSoonKeep), findsOneWidget);
      expect(find.text(l.myFilesSoonDue(7)), findsOneWidget);
      expect(l.myFilesSoonTitle, isNot(l10n.myFilesSoonTitle));
    });
  }

  testWidgets('a file leaving the rendered warning starts a new window', (
    tester,
  ) async {
    final states = FakeEpisodeStateRepository();
    final store = MemoryAutoDeleteStore(
      settings: s30,
      marks: AutoDeleteMarks(warned: {'old': now.subtract(day * 6)}),
    );
    await open(tester, [aged('old', 40)], store: store, states: states);
    expect(find.byKey(soon), findsOneWidget);

    await states.savePosition(
      localFilesFeedUrl,
      'old',
      const Duration(minutes: 2),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(soon), findsNothing);

    await states.markUnplayed(localFilesFeedUrl, 'old');
    await tester.pumpAndSettle();
    expect(find.byKey(soon), findsOneWidget);
    expect((await store.readMarks()).warned['old'], now);
    expect(find.text(l10n.myFilesSoonDue(7)), findsOneWidget);
  });
}
