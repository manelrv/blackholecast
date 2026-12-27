import 'dart:convert';

import 'package:blackholecast/domain/opml_files.dart';
import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/my_files/my_files_screen.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_file_drop_source.dart';
import '../support/fake_local_files.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

/// Windows and Linux drops (S7 of `odd/tasks/v1-launch.md`): native sends
/// every dropped file as a path, and Dart routes the `.opml` or `.zip` to the
/// flow of an opened file (macOS native does that before Dart sees it).
final l10n = lookupAppLocalizations(const Locale('en'));

const _opml = '''<?xml version="1.0"?>
<opml version="2.0"><body>
  <outline type="rss" text="Orbit Notes" xmlUrl="https://orbit.example.com/feed.xml"/>
</body></opml>''';

Future<(FakeFileDropSource, FakeLocalFileLibrary, List<String>)> _pump(
  WidgetTester tester, {
  Map<String, OpenedOpmlFile> files = const {},
  bool Function(String path)? isFile,
}) async {
  final drop = FakeFileDropSource();
  final library = FakeLocalFileLibrary();
  final read = <String>[];
  await pumpApp(
    tester,
    FakePodcastRepository(),
    localFiles: library,
    overrides: [
      platformServicesProvider.overrideWithValue(
        platformServicesFor(TargetPlatform.windows),
      ),
      regularFileCheckProvider.overrideWithValue(
        (path) async => isFile?.call(path) ?? true,
      ),
      fileDropSourceProvider.overrideWithValue(drop),
      openedFileReaderProvider.overrideWithValue((path) async {
        read.add(path);
        return files[path] ??
            OpenedOpmlFile(
              fileName: path.split(RegExp(r'[/\\]')).last,
              failure: OpenedOpmlFailure.unreadable,
            );
      }),
    ],
  );
  return (drop, library, read);
}

OpenedOpmlFile _opmlFile(String name) =>
    OpenedOpmlFile(fileName: name, bytes: utf8.encode(_opml));

void main() {
  testWidgets('a dropped .opml opens the import preview, imports no audio, '
      'shows no My files and gives the file back', (tester) async {
    final (drop, library, read) = await _pump(
      tester,
      files: {r'C:\Users\Ana\Podcasts.opml': _opmlFile('Podcasts.opml')},
    );
    drop.drop([r'C:\Users\Ana\Podcasts.opml']);
    await tester.pumpAndSettle();

    expect(read, [r'C:\Users\Ana\Podcasts.opml']);
    expect(find.text(l10n.opmlImportTitle), findsOneWidget);
    expect(library.imported, isEmpty);
    expect(find.byType(MyFilesScreen), findsNothing);
    expect(drop.released, [drop.tokenOf(r'C:\Users\Ana\Podcasts.opml')]);
  });

  testWidgets('audio dropped with an .opml runs both flows', (tester) async {
    final (drop, library, read) = await _pump(
      tester,
      files: {'/home/ana/Podcasts.opml': _opmlFile('Podcasts.opml')},
    );
    drop.drop(['/home/ana/One.mp3', '/home/ana/Podcasts.opml']);
    await tester.pumpAndSettle();

    expect(read, ['/home/ana/Podcasts.opml']);
    expect(library.imported, ['One.mp3']);
    expect(find.text(l10n.opmlImportTitle), findsOneWidget);
    expect(
      drop.released,
      unorderedEquals([
        drop.tokenOf('/home/ana/One.mp3'),
        drop.tokenOf('/home/ana/Podcasts.opml'),
      ]),
    );
  });

  testWidgets('more than one .opml/.zip is refused as a whole: nothing is '
      'read or imported and every file is given back', (tester) async {
    final (drop, library, read) = await _pump(tester);
    drop.drop(['/m/a.opml', '/m/b.zip', '/m/c.mp3']);
    await tester.pumpAndSettle();

    expect(read, isEmpty);
    expect(library.imported, isEmpty);
    expect(find.text(l10n.opmlImportTitle), findsNothing);
    expect(find.byType(MyFilesScreen), findsNothing);
    expect(drop.released, unorderedEquals([1, 2, 3]));
  });

  testWidgets('an .opml that cannot be read shows the read error', (
    tester,
  ) async {
    final (drop, _, _) = await _pump(tester);
    drop.drop(['/m/gone.opml']);
    await tester.pumpAndSettle();

    expect(find.text(l10n.opmlErrorRead), findsOneWidget);
    expect(find.text(l10n.opmlImportTitle), findsNothing);
    expect(drop.released, [1]);
  });

  testWidgets('a dropped .zip goes to the data import, not to My files', (
    tester,
  ) async {
    final (drop, library, read) = await _pump(tester);
    drop.drop(['/m/export.zip']);
    await tester.pumpAndSettle();

    expect(read, ['/m/export.zip']);
    // The fake reader could not read it: the data import's own error shows.
    expect(find.text(l10n.importAllErrorUnreadable), findsOneWidget);
    expect(library.imported, isEmpty);
    expect(find.byType(MyFilesScreen), findsNothing);
  });

  testWidgets('a directory in a drop is given back and never imported or '
      'read', (tester) async {
    final (drop, library, read) = await _pump(
      tester,
      isFile: (path) => !path.endsWith('Folder') && !path.endsWith('x.opml'),
    );
    drop.drop(['/m/One.mp3', '/m/Folder', '/m/x.opml']);
    await tester.pumpAndSettle();

    expect(library.imported, ['One.mp3']);
    expect(read, isEmpty);
    expect(find.text(l10n.opmlImportTitle), findsNothing);
    expect(
      drop.released,
      unorderedEquals([
        drop.tokenOf('/m/One.mp3'),
        drop.tokenOf('/m/Folder'),
        drop.tokenOf('/m/x.opml'),
      ]),
    );
  });

  testWidgets('a drop of only non-files does nothing', (tester) async {
    final (drop, library, _) = await _pump(tester, isFile: (_) => false);
    drop.drop(['/m/Folder']);
    await tester.pumpAndSettle();
    expect(library.imported, isEmpty);
    expect(find.byType(MyFilesScreen), findsNothing);
    expect(drop.released, [1]);
  });

  testWidgets('a drop of more than 256 files is refused as a whole, not '
      'cut', (tester) async {
    final (drop, library, read) = await _pump(tester);
    drop.drop([for (var i = 0; i < 257; i++) '/m/f$i.mp3']);
    await tester.pumpAndSettle();
    expect(library.imported, isEmpty);
    expect(read, isEmpty);
    expect(drop.released, hasLength(257));

    drop.drop([for (var i = 0; i < 256; i++) '/m/g$i.mp3']);
    await tester.pumpAndSettle();
    expect(library.imported, hasLength(256));
  });

  testWidgets('two early drops with one archive each both open: they are '
      'not merged into one refused drop', (tester) async {
    final drop = FakeFileDropSource();
    final read = <String>[];
    await pumpApp(
      tester,
      FakePodcastRepository(),
      overrides: [
        platformServicesProvider.overrideWithValue(
          platformServicesFor(TargetPlatform.windows),
        ),
        regularFileCheckProvider.overrideWithValue((_) async => true),
        fileDropSourceProvider.overrideWithValue(drop),
        openedFileReaderProvider.overrideWithValue((path) async {
          read.add(path);
          return _opmlFile(path.split('/').last);
        }),
      ],
    );
    drop.dropEarly(['/m/a.opml']);
    drop.dropEarly(['/m/b.opml']);
    await tester.pumpAndSettle();
    expect(read, ['/m/a.opml', '/m/b.opml']);
  });
}
