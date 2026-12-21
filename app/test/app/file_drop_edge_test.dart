import 'dart:ui' as ui;

import 'package:blackholecast/data/file_drop/method_channel_file_drop_source.dart';
import 'package:blackholecast/domain/my_files_view.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/my_files/my_files_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/ax_tree_audit.dart';
import '../support/fake_file_drop_source.dart';
import '../support/fake_local_files.dart';
import '../support/fake_podcast_repository.dart';
import '../support/local_file_samples.dart';
import '../support/pump_app.dart';
import '../ui/my_files/my_files_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a hover cannot evict an accepted audio drop before listening',
    () async {
      const channel = MethodChannel('blackholecast/file_drop');
      addTearDown(() => channel.setMethodCallHandler(null));
      // Adapted from the verifier's probe: hover has a channel of its own now
      // (the fix of its finding), so it is pushed there and cannot evict the
      // drop. Everything else is as written.
      const hoverChannel = MethodChannel('blackholecast/file_drop_hover');
      addTearDown(() => hoverChannel.setMethodCallHandler(null));
      void send(String method, Object args) {
        ui.channelBuffers.push(
          method == 'hover' ? hoverChannel.name : channel.name,
          channel.codec.encodeMethodCall(MethodCall(method, args)),
          (_) {},
        );
      }

      // Adapted: the payload now carries the delivery token.
      send('drop', {
        'files': [
          {'path': '/a/One.mp3', 'token': 1},
        ],
      });
      send('hover', true);
      final drops = <List<String>>[];
      MethodChannelFileDropSource().listen(
        onHover: (_) {},
        onDrop: (files) => drops.add([for (final f in files) f.path]),
      );
      await Future<void>.delayed(Duration.zero);
      expect(drops, [
        ['/a/One.mp3'],
      ]);
    },
  );

  testWidgets('a drop reveals My files when Library is offstage', (
    tester,
  ) async {
    final drop = FakeFileDropSource();
    final library = FakeLocalFileLibrary();
    await pumpApp(
      tester,
      FakePodcastRepository(),
      localFiles: library,
      overrides: [fileDropSourceProvider.overrideWithValue(drop)],
    );
    drop.drop(['/a/One.mp3']);
    await tester.pumpAndSettle();
    expect(find.byType(MyFilesScreen), findsOneWidget);
    await openTab(tester, ShellTab.home);
    expect(find.byType(MyFilesScreen), findsNothing);
    expect(find.byType(MyFilesScreen, skipOffstage: false), findsOneWidget);
    drop.drop(['/a/Two.mp3']);
    await tester.pumpAndSettle();
    expect(library.imported, ['One.mp3', 'Two.mp3']);
    expect(find.byType(MyFilesScreen), findsOneWidget);
    expect(find.text(l10n.myFilesImportDone(1)), findsOneWidget);
  });

  testWidgets('an open album survives the table boundary and restart', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(839, 1000);
    addTearDown(tester.view.reset);
    final store = MemoryMyFilesViewStore(
      const MyFilesView(group: LocalFileGroupBy.album),
    );
    final library = FakeLocalFileLibrary([localFileOf('a', album: 'Beta')]);
    final watcher = AxTreeWatcher.start(tester);
    final table = find.byKey(const ValueKey('my-files-table'));
    final row = find.byKey(const ValueKey('my-file-a'));

    await openMyFiles(tester, library: library, viewStore: store);
    expect(table, findsNothing);
    expect(row, findsNothing);
    await tester.tap(find.byKey(const ValueKey('my-files-group-album-Beta')));
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);

    tester.view.physicalSize = const Size(840, 1000);
    await tester.pumpAndSettle();
    expect(table, findsOneWidget);
    expect(row, findsOneWidget);
    watcher.expectValid();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await openMyFiles(tester, library: library, viewStore: store);
    expect(table, findsOneWidget);
    expect(row, findsOneWidget);
  });

  testWidgets('pending drops open My files only once', (tester) async {
    const channel = MethodChannel('blackholecast/file_drop');
    const hover = MethodChannel('blackholecast/file_drop_hover');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final released = <int>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'takePending') {
        return [
          // Adapted: each delivery carries its token.
          {
            'files': [
              {'path': '/a/One.mp3', 'token': 11},
            ],
          },
          {
            'files': [
              {'path': '/a/Two.mp3', 'token': 12},
            ],
          },
        ];
      }
      if (call.method == 'release') {
        released.add((call.arguments as Map)['token'] as int);
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      channel.setMethodCallHandler(null);
      hover.setMethodCallHandler(null);
    });

    final library = FakeLocalFileLibrary();
    await pumpApp(
      tester,
      FakePodcastRepository(),
      localFiles: library,
      overrides: [
        fileDropSourceProvider.overrideWithValue(MethodChannelFileDropSource()),
      ],
      // Adapted from the verifier's probe, the only change: pumpApp's final
      // tap on the already-selected Library tab pops that tab's routes (by
      // design), which a launch never does. Every assertion is as written.
      selectTab: false,
    );
    await tester.pumpAndSettle();
    expect(library.imported, ['One.mp3', 'Two.mp3']);
    expect(released, [11, 12]);
    final screen = find.byType(MyFilesScreen);
    expect(screen, findsOneWidget);
    Navigator.of(tester.element(screen)).pop();
    await tester.pumpAndSettle();
    expect(screen, findsNothing);
  });
}
