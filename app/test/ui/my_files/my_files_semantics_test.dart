import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/local_file_picker.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/my_files_view.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter/foundation.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_desktop_window.dart';
import '../../support/fake_episode_player.dart';
import '../../support/fake_local_files.dart';
import '../../support/fake_platform_menu_delegate.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/local_file_samples.dart';
import '../../support/pump_app.dart';
import '../../support/semantics_reparent_recorder.dart';
import 'my_files_helpers.dart';

/// No My files flow may move a semantics node to another parent in one update:
/// the Flutter 3.50.0 desktop accessibility bridge crashes on it
/// (EXC_BAD_ACCESS in CreateRemoveReparentedNodesUpdate) when a screen reader
/// is active. See SemanticsReparentRecorder.
enum _Layout { phone, desktop, macos }

Finder _file(String id) => find.byKey(ValueKey('my-file-$id'));

Future<void> _tapMenu(WidgetTester tester, String id, String item) async {
  await tester.tap(
    find.descendant(
      of: _file(id),
      matching: find.byTooltip(l10n.myFilesOptions),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(item));
  await tester.pumpAndSettle();
}

Future<void> _confirmDelete(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(TextButton, l10n.myFilesDelete));
  await tester.pumpAndSettle();
}

/// A library whose delete takes a few frames, as the database does: the
/// player unload and the list change then land in different frames.
class _SlowLibrary extends FakeLocalFileLibrary {
  _SlowLibrary(super.files);

  @override
  Future<void> delete(String id) async {
    await Future<void>.delayed(const Duration(milliseconds: 120));
    await super.delete(id);
  }
}

void main() {
  for (final layout in _Layout.values) {
    group('semantics, ${layout.name}', () {
      late FakeLocalFileLibrary library;
      late FakeEpisodePlayer player;
      late SemanticsReparentRecorder recorder;

      /// Opens My files the way the layout does: over the Library tab on a
      /// phone, from the sidebar on a desktop (with Now playing beside it).
      Future<void> open(
        WidgetTester tester,
        List<LocalFile> files, {
        String? loaded,
        FakeLocalFilePicker? picker,
        MemoryMyFilesViewStore? store,
        bool slow = false,
        bool playing = false,
      }) async {
        final wide = layout != _Layout.phone;
        if (wide) {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(1300, 900);
          addTearDown(tester.view.reset);
        }
        if (layout == _Layout.macos) {
          debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          final binding = WidgetsBinding.instance;
          final old = binding.platformMenuDelegate;
          binding.platformMenuDelegate = FakePlatformMenuDelegate();
          addTearDown(() => binding.platformMenuDelegate = old);
        }
        recorder = SemanticsReparentRecorder.start(tester);
        library = slow ? _SlowLibrary(files) : FakeLocalFileLibrary(files);
        player = FakeEpisodePlayer();
        await pumpApp(
          tester,
          FakePodcastRepository(),
          localFiles: library,
          localFilePicker: picker,
          myFilesViewStore: store,
          player: player,
          overrides: [
            if (layout == _Layout.macos) ...[
              platformServicesProvider.overrideWithValue(
                platformServicesFor(TargetPlatform.macOS),
              ),
              desktopWindowProvider.overrideWithValue(FakeDesktopWindow()),
            ],
          ],
        );
        if (loaded != null) {
          final f = files.firstWhere((f) => f.id == loaded);
          player.emit(
            PlaybackState(
              podcast: f.podcast,
              episode: f.episode,
              playing: playing,
              duration: const Duration(minutes: 4),
              position: const Duration(minutes: 1),
            ),
          );
          await tester.pumpAndSettle();
        }
        if (wide) {
          await tester.tap(find.byKey(const ValueKey('sidebar-my-files')));
          await tester.pumpAndSettle();
        } else {
          await openMyFilesOver(tester);
        }
        recorder.reset();
      }

      final two = [
        localFileOf('a', title: 'Tune', album: 'Edge'),
        localFileOf('b', title: 'Song', album: 'Rim', minute: 1),
      ];

      testWidgets('delete a file that is not playing', (tester) async {
        await open(tester, two);
        await _tapMenu(tester, 'a', l10n.myFilesDelete);
        await _confirmDelete(tester);
        expect(library.deleted, ['a']);
        recorder.expectNone();
      });

      testWidgets('delete the file that is playing, others remain', (
        tester,
      ) async {
        await open(tester, two, loaded: 'a');
        await _tapMenu(tester, 'a', l10n.myFilesDelete);
        await _confirmDelete(tester);
        expect(player.unloadCalls, 1);
        recorder.expectNone();
      });

      testWidgets('delete the only file, which is playing (empty state)', (
        tester,
      ) async {
        await open(tester, [two.first], loaded: 'a');
        await _tapMenu(tester, 'a', l10n.myFilesDelete);
        await _confirmDelete(tester);
        expect(find.text(l10n.myFilesEmptyTitle), findsOneWidget);
        recorder.expectNone();
      });

      testWidgets('delete the playing file while it plays, slow database', (
        tester,
      ) async {
        await open(tester, [two.first], loaded: 'a', slow: true, playing: true);
        await _tapMenu(tester, 'a', l10n.myFilesDelete);
        await tester.tap(find.widgetWithText(TextButton, l10n.myFilesDelete));
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pumpAndSettle();
        expect(find.text(l10n.myFilesEmptyTitle), findsOneWidget);
        recorder.expectNone();
      });

      testWidgets('delete a playing file among others, slow database', (
        tester,
      ) async {
        await open(tester, two, loaded: 'a', slow: true, playing: true);
        await _tapMenu(tester, 'a', l10n.myFilesDelete);
        await tester.tap(find.widgetWithText(TextButton, l10n.myFilesDelete));
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pumpAndSettle();
        recorder.expectNone();
      });

      testWidgets('cancel the delete confirmation', (tester) async {
        await open(tester, two, loaded: 'a');
        await _tapMenu(tester, 'a', l10n.myFilesDelete);
        await tester.tap(find.widgetWithText(TextButton, l10n.dialogCancel));
        await tester.pumpAndSettle();
        recorder.expectNone();
      });

      testWidgets('import: empty list to one row, then the notice leaves', (
        tester,
      ) async {
        final picker = FakeLocalFilePicker()
          ..next = const [PickedAudio(path: '/tmp/one.mp3', name: 'One.mp3')];
        await open(tester, const [], picker: picker);
        await tester.tap(find.byKey(const ValueKey('my-files-add')));
        await tester.pump();
        await tester.pump();
        expect(find.text(l10n.myFilesImportDone(1)), findsOneWidget);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        expect(find.text(l10n.myFilesImportDone(1)), findsNothing);
        recorder.expectNone();
      });

      testWidgets('change sort and group, collapse and expand a group', (
        tester,
      ) async {
        final store = MemoryMyFilesViewStore(const MyFilesView());
        await open(tester, two, store: store);
        Future<void> choose(String control, String option) async {
          await tester.tap(find.byKey(ValueKey(control)));
          await tester.pumpAndSettle();
          await tester.tap(find.text(option).last, warnIfMissed: false);
          await tester.pumpAndSettle();
        }

        await choose('my-files-sort', l10n.myFilesSortTitle);
        await choose('my-files-group', l10n.myFilesGroupAlbum);
        final header = find.byKey(const ValueKey('my-files-group-album-Edge'));
        await tester.tap(header);
        await tester.pumpAndSettle();
        await tester.tap(header);
        await tester.pumpAndSettle();
        await tester.tap(header);
        await tester.pumpAndSettle();
        await choose('my-files-group', l10n.myFilesGroupNone);
        recorder.expectNone();
      });
    });
  }
}
