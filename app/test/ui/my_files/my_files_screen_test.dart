import 'dart:async';

import 'package:blackholecast/domain/local_file_picker.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/my_files.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_local_files.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/local_file_samples.dart';
import '../../support/pump_app.dart';
import 'my_files_helpers.dart';

void main() {
  group('empty', () {
    testWidgets(
      'says what it is, the common formats from the shared list and how to add',
      (tester) async {
        await openMyFiles(tester);
        expect(find.text(l10n.myFilesEmptyTitle), findsOneWidget);
        expect(
          find.text(l10n.myFilesFormats(commonFormatsText())),
          findsOneWidget,
        );
        expect(find.text(l10n.myFilesWayAddBody), findsOneWidget);
        expect(find.byKey(const ValueKey('my-files-add')), findsOneWidget);
        expect(find.byKey(const ValueKey('my-files-summary')), findsNothing);
      },
    );
  });

  group('formats', () {
    testWidgets('only the common formats and "and more" under Add audio and '
        'in the empty state; the refusal keeps the full list', (tester) async {
      expect(commonFormatsText(), 'MP3, M4A, OPUS, OGG, FLAC, WAV');
      expect(
        l10n.myFilesFormats(commonFormatsText()),
        'Accepted formats: MP3, M4A, OPUS, OGG, FLAC, WAV and more',
      );
      await openMyFiles(tester);
      expect(
        find.byKey(const ValueKey('my-files-empty-formats')),
        findsOneWidget,
      );
      expect(find.textContaining('M4B'), findsNothing);
      expect(find.textContaining('AIFF'), findsNothing);
    });

    testWidgets('the same line under Add audio once there are files', (
      tester,
    ) async {
      await openMyFiles(
        tester,
        library: FakeLocalFileLibrary([localFileOf('a', title: 'Tune')]),
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('my-files-formats')))
            .data,
        l10n.myFilesFormats(commonFormatsText()),
      );
      expect(find.textContaining('AIFF'), findsNothing);
    });

    for (final locale in ['es', 'ca']) {
      testWidgets('$locale says "and more" too', (tester) async {
        await openMyFiles(tester, locale: locale);
        final l = lookupAppLocalizations(Locale(locale));
        expect(
          find.text(l.myFilesFormats(commonFormatsText())),
          findsOneWidget,
        );
        expect(
          l.myFilesFormats(commonFormatsText()),
          endsWith(locale == 'es' ? ' y más' : ' i més'),
        );
      });
    }

    test('the common subset is marked in the one format table', () {
      expect(localFileCommonExtensions, [
        'mp3',
        'm4a',
        'opus',
        'ogg',
        'flac',
        'wav',
      ]);
      expect(
        localFileCommonExtensions.every(localFileExtensions.contains),
        isTrue,
      );
      expect(localFileExtensions.length, greaterThan(6));
      expect(localFileMimeByExtension['opus'], 'audio/opus');
    });
  });

  group('list', () {
    testWidgets('a row shows title, artist and album, duration and progress', (
      tester,
    ) async {
      final file = localFileOf(
        'a',
        title: 'Episode 1',
        artist: 'The Artist',
        album: 'The Album',
        duration: const Duration(minutes: 10),
      );
      final states = FakeEpisodeStateRepository();
      await states.savePosition(
        localFilesFeedUrl,
        'a',
        const Duration(minutes: 5),
      );
      await pumpApp(
        tester,
        FakePodcastRepository(),
        episodeStates: states,
        localFiles: FakeLocalFileLibrary([file]),
      );
      await openMyFilesOver(tester);
      expect(find.text('Episode 1'), findsOneWidget);
      expect(find.text('The Artist · The Album'), findsOneWidget);
      expect(find.text('10:00'), findsOneWidget);
      final bar = tester.widget<LinearProgressIndicator>(
        find.descendant(
          of: find.byKey(const ValueKey('my-file-a')),
          matching: find.byType(LinearProgressIndicator),
        ),
      );
      expect(bar.value, closeTo(0.5, 0.001));
      expect(find.text(l10n.myFilesRowPlayed), findsNothing);
    });

    testWidgets('a played file says Played; an untouched one has no bar', (
      tester,
    ) async {
      final states = FakeEpisodeStateRepository();
      await states.markPlayed(localFilesFeedUrl, 'a');
      await pumpApp(
        tester,
        FakePodcastRepository(),
        episodeStates: states,
        localFiles: FakeLocalFileLibrary([
          localFileOf('a', duration: const Duration(minutes: 3)),
          localFileOf('b', minute: 1),
        ]),
      );
      await openMyFilesOver(tester);
      expect(find.text(l10n.myFilesRowPlayed), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text(l10n.myFilesCountSize(2, '2 KB')), findsOneWidget);
    });

    testWidgets('tapping a file plays it through the player', (tester) async {
      final player = FakeEpisodePlayer();
      final file = localFileOf('a', title: 'Episode 1', artist: 'Me');
      await pumpApp(
        tester,
        FakePodcastRepository(),
        player: player,
        localFiles: FakeLocalFileLibrary([file]),
      );
      await openMyFilesOver(tester);
      await tester.tap(find.byKey(const ValueKey('my-file-a')));
      await tester.pump();
      expect(player.playCalls, hasLength(1));
      final (podcast, episode) = player.playCalls.single;
      expect(podcast.feedUrl, localFilesFeedUrl);
      expect(episode.guid, 'a');
      expect(episode.title, 'Episode 1');
    });
  });

  group('add audio', () {
    testWidgets('adds the chosen files and asks for the accepted extensions', (
      tester,
    ) async {
      final library = FakeLocalFileLibrary();
      final picker = FakeLocalFilePicker()
        ..next = const [
          PickedAudio(path: '/tmp/one.mp3', name: 'One.mp3'),
          PickedAudio(path: '/tmp/two.flac', name: 'Two.flac'),
        ];
      await openMyFiles(tester, library: library, picker: picker);
      await tester.tap(find.byKey(const ValueKey('my-files-add')));
      await tester.pumpAndSettle();
      expect(picker.asked.single, localFileExtensions);
      expect(library.imported, ['One.mp3', 'Two.flac']);
      expect(find.text('One'), findsOneWidget);
      expect(find.text('Two'), findsOneWidget);
      expect(find.text(l10n.myFilesImportDone(2)), findsOneWidget);
      expect(
        find.text(l10n.myFilesFormats(commonFormatsText())),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('my-files-import-dismiss')));
      await tester.pumpAndSettle();
      expect(find.text(l10n.myFilesImportDone(2)), findsNothing);
    });

    group('the result card', () {
      Future<void> add(
        WidgetTester tester,
        List<PickedAudio> files, {
        FakeLocalFileLibrary? library,
      }) async {
        final picker = FakeLocalFilePicker()..next = files;
        await openMyFiles(tester, library: library, picker: picker);
        await tester.tap(find.byKey(const ValueKey('my-files-add')));
        await tester.pump();
        await tester.pump();
      }

      const good = PickedAudio(path: '/tmp/one.mp3', name: 'One.mp3');

      testWidgets('"files added" goes away by itself after a few seconds', (
        tester,
      ) async {
        await add(tester, [good]);
        expect(find.text(l10n.myFilesImportDone(1)), findsOneWidget);
        await tester.pump(const Duration(seconds: 2));
        expect(find.text(l10n.myFilesImportDone(1)), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
        expect(find.text(l10n.myFilesImportDone(1)), findsNothing);
        expect(find.byKey(const ValueKey('my-files-import')), findsNothing);
      });

      testWidgets('a refusal stays until dismissed, with the files that were '
          'added next to it', (tester) async {
        await add(tester, [
          const PickedAudio(path: '/tmp/a.wma', name: 'Song.WMA'),
          good,
        ]);
        await tester.pump(const Duration(minutes: 5));
        expect(find.text(l10n.myFilesImportDone(1)), findsOneWidget);
        expect(find.textContaining('.wma'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('my-files-import-dismiss')));
        await tester.pump();
        expect(find.byKey(const ValueKey('my-files-import')), findsNothing);
      });

      testWidgets('a new batch is not dismissed by the old timer', (
        tester,
      ) async {
        final library = FakeLocalFileLibrary();
        await add(tester, [good], library: library);
        await tester.pump(const Duration(seconds: 3));
        final container = ProviderScope.containerOf(
          tester.element(find.byKey(const ValueKey('my-files-import'))),
        );
        await container.read(myFilesImportProvider.notifier).importFiles(const [
          PickedAudio(path: '/tmp/two.mp3', name: 'Two.mp3'),
        ]);
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        // 5 s after the first batch, 2 s after the second.
        expect(find.text(l10n.myFilesImportDone(1)), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
        expect(find.byKey(const ValueKey('my-files-import')), findsNothing);
      });
    });

    testWidgets('cancelling the picker adds nothing', (tester) async {
      final library = FakeLocalFileLibrary();
      await openMyFiles(tester, library: library);
      await tester.tap(find.byKey(const ValueKey('my-files-add')));
      await tester.pumpAndSettle();
      expect(library.imported, isEmpty);
      expect(find.byKey(const ValueKey('my-files-import')), findsNothing);
    });

    testWidgets(
      'a refused file names its extension and lists the formats; the rest is added',
      (tester) async {
        final library = FakeLocalFileLibrary();
        final picker = FakeLocalFilePicker()
          ..next = const [
            PickedAudio(path: '/tmp/a.wma', name: 'Song.WMA'),
            PickedAudio(path: '/tmp/b.mp3', name: 'Good.mp3'),
          ];
        await openMyFiles(tester, library: library, picker: picker);
        await tester.tap(find.byKey(const ValueKey('my-files-add')));
        await tester.pumpAndSettle();
        expect(
          find.text(
            l10n.myFilesRefusedExtension('Song.WMA', 'wma', formatsText()),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('.wma'), findsOneWidget);
        expect(find.textContaining(formatsText()), findsWidgets);
        expect(find.text('Good'), findsOneWidget);
        expect(find.text('Song'), findsNothing);
      },
    );

    testWidgets('a file that cannot be read says so and a missing path too', (
      tester,
    ) async {
      final library = FakeLocalFileLibrary()..unreadable.add('Bad.mp3');
      final picker = FakeLocalFilePicker()
        ..next = const [
          PickedAudio(path: '/tmp/bad.mp3', name: 'Bad.mp3'),
          PickedAudio(path: null, name: 'Gone.mp3'),
        ];
      await openMyFiles(tester, library: library, picker: picker);
      await tester.tap(find.byKey(const ValueKey('my-files-add')));
      await tester.pumpAndSettle();
      expect(find.text(l10n.myFilesUnreadable('Bad.mp3')), findsOneWidget);
      expect(find.text(l10n.myFilesUnreadable('Gone.mp3')), findsOneWidget);
    });

    testWidgets('shows which file is being copied and blocks a second pick', (
      tester,
    ) async {
      final library = FakeLocalFileLibrary()..hold = Completer<void>();
      final picker = FakeLocalFilePicker()
        ..next = const [PickedAudio(path: '/tmp/a.mp3', name: 'One.mp3')];
      await openMyFiles(tester, library: library, picker: picker);
      await tester.tap(find.byKey(const ValueKey('my-files-add')));
      await tester.pump();
      expect(
        find.text(l10n.myFilesImportProgress(1, 1, 'One.mp3')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('my-files-add')))
            .onPressed,
        isNull,
      );
      library.hold!.complete();
      await tester.pumpAndSettle();
      expect(find.text(l10n.myFilesImportDone(1)), findsOneWidget);
    });
  });
}
