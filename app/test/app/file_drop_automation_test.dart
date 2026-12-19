import 'dart:async';
import 'dart:convert';

import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/opml_files.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/my_files.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/my_files/my_files_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_file_drop_source.dart';
import '../support/fake_incoming_opml_source.dart';
import '../support/fake_local_files.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

/// Audio files dropped on the window (S2 "Arrastrar en escritorio" of
/// `odd/tasks/i42-local-audio.md`): they go through the import controller of
/// "Add audio", wherever in the window they are dropped.
final l10n = lookupAppLocalizations(const Locale('en'));

const _opml = '''<?xml version="1.0"?>
<opml version="2.0"><body>
  <outline type="rss" text="Orbit Notes" xmlUrl="https://orbit.example.com/feed.xml"/>
</body></opml>''';

Future<(FakeFileDropSource, FakeLocalFileLibrary, FakeIncomingOpmlSource)>
_pump(WidgetTester tester) async {
  final drop = FakeFileDropSource();
  final library = FakeLocalFileLibrary();
  final opml = FakeIncomingOpmlSource();
  await pumpApp(
    tester,
    FakePodcastRepository(),
    localFiles: library,
    overrides: [
      fileDropSourceProvider.overrideWithValue(drop),
      incomingOpmlSourceProvider.overrideWithValue(opml),
    ],
  );
  return (drop, library, opml);
}

void main() {
  testWidgets('listens once when the app starts', (tester) async {
    final (drop, _, _) = await _pump(tester);
    expect(drop.listenCalls, 1);
  });

  testWidgets('dropped audio is imported with the file names and shows the '
      'result on My files, wherever it was dropped', (tester) async {
    final (drop, library, _) = await _pump(tester);
    expect(find.byType(MyFilesScreen), findsNothing);

    drop.drop(['/Users/me/Music/One.mp3', '/Users/me/Music/Two.FLAC']);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(library.imported, ['One.mp3', 'Two.FLAC']);
    expect(find.byType(MyFilesScreen), findsOneWidget);
    expect(find.text(l10n.myFilesImportDone(2)), findsOneWidget);
    // The success notice goes away by itself, like after Add audio.
    await tester.pump(MyFilesImportController.doneVisible);
    await tester.pump();
    expect(find.text(l10n.myFilesImportDone(2)), findsNothing);
  });

  testWidgets('a second drop while My files is open does not open it again', (
    tester,
  ) async {
    final (drop, library, _) = await _pump(tester);
    drop.drop(['/a/One.mp3']);
    await tester.pumpAndSettle();
    drop.drop(['/a/Two.mp3']);
    await tester.pumpAndSettle();
    expect(library.imported, ['One.mp3', 'Two.mp3']);
    expect(find.byType(MyFilesScreen), findsOneWidget);
    final navigator = Navigator.of(tester.element(find.byType(MyFilesScreen)));
    // Back once leaves My files.
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.byType(MyFilesScreen), findsNothing);
  });

  testWidgets('an unsupported file is refused naming its extension and the '
      'full list of formats; the others are added', (tester) async {
    final (drop, library, _) = await _pump(tester);
    drop.drop(['/a/notes.txt', '/a/Good.mp3']);
    await tester.pumpAndSettle();

    expect(library.imported, ['notes.txt', 'Good.mp3']);
    final formats = localFileExtensions.map((e) => e.toUpperCase()).join(', ');
    expect(
      find.text(l10n.myFilesRefusedExtension('notes.txt', 'txt', formats)),
      findsOneWidget,
    );
    expect(find.text(l10n.myFilesImportDone(1)), findsOneWidget);
    // A refusal stays.
    await tester.pump(const Duration(seconds: 10));
    expect(
      find.text(l10n.myFilesRefusedExtension('notes.txt', 'txt', formats)),
      findsOneWidget,
    );
  });

  testWidgets('shows the file being copied while the import runs, and a '
      'second drop joins the batch', (tester) async {
    final (drop, library, _) = await _pump(tester);
    library.hold = Completer<void>();
    drop.drop(['/a/One.mp3', '/a/Two.mp3']);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      find.text(l10n.myFilesImportProgress(1, 2, 'One.mp3')),
      findsOneWidget,
    );
    drop.drop(['/b/Three.mp3']);
    await tester.pump();
    expect(
      find.text(l10n.myFilesImportProgress(1, 3, 'One.mp3')),
      findsOneWidget,
    );
    library.hold!.complete();
    await tester.pumpAndSettle();
    expect(library.imported, ['One.mp3', 'Two.mp3', 'Three.mp3']);
    expect(find.text(l10n.myFilesImportDone(3)), findsOneWidget);
  });

  testWidgets('an empty drop does nothing', (tester) async {
    final (drop, library, _) = await _pump(tester);
    drop.drop(const []);
    await tester.pumpAndSettle();
    expect(library.imported, isEmpty);
    expect(find.byType(MyFilesScreen), findsNothing);
  });

  testWidgets('OPML and ZIP drops keep their own flow and import no audio', (
    tester,
  ) async {
    final (_, library, opml) = await _pump(tester);
    opml.open(
      OpenedOpmlFile(fileName: 'Podcasts.opml', bytes: utf8.encode(_opml)),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.opmlImportTitle), findsOneWidget);
    expect(library.imported, isEmpty);
    expect(find.byType(MyFilesScreen), findsNothing);
  });

  testWidgets('a drop of an OPML and audio runs both flows', (tester) async {
    final (drop, library, opml) = await _pump(tester);
    // The native side sends the OPML through its own channel and the rest as
    // paths.
    opml.open(
      OpenedOpmlFile(fileName: 'Podcasts.opml', bytes: utf8.encode(_opml)),
    );
    drop.drop(['/a/One.mp3']);
    await tester.pumpAndSettle();
    expect(library.imported, ['One.mp3']);
    expect(find.text(l10n.opmlImportTitle), findsOneWidget);
  });

  testWidgets('hovering files over the window is told to the screen', (
    tester,
  ) async {
    final (drop, _, _) = await _pump(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
    expect(container.read(myFilesDropHoverProvider), isFalse);
    drop.hover(true);
    expect(container.read(myFilesDropHoverProvider), isTrue);
    drop.hover(false);
    expect(container.read(myFilesDropHoverProvider), isFalse);
    // A drop ends the hover too.
    drop.hover(true);
    drop.drop(['/a/One.mp3']);
    await tester.pumpAndSettle();
    expect(container.read(myFilesDropHoverProvider), isFalse);
  });

  testWidgets(
    'every delivery is released once, by its token: added, refused and '
    'failed, also the ones that joined a running batch',
    (tester) async {
      final (drop, library, _) = await _pump(tester);
      library.unreadable.add('Bad.mp3');
      library.hold = Completer<void>();
      drop.drop(['/a/One.mp3', '/a/notes.txt']);
      await tester.pump();
      await tester.pump();
      expect(drop.released, isEmpty);
      drop.drop(['/b/Bad.mp3']);
      await tester.pump();
      library.hold!.complete();
      await tester.pumpAndSettle();
      expect(drop.released, [for (final f in drop.delivered) f.token]);
    },
  );

  testWidgets('a drop that waited for the app opens My files once the shell '
      'has its first frame, even if it arrived before it', (tester) async {
    final drop = FakeFileDropSource()
      ..earlyOnListen = ['/a/One.mp3', '/a/Two.mp3'];
    final library = FakeLocalFileLibrary();
    await pumpApp(
      tester,
      FakePodcastRepository(),
      localFiles: library,
      overrides: [fileDropSourceProvider.overrideWithValue(drop)],
      selectTab: false,
    );
    await tester.pumpAndSettle();
    expect(library.imported, ['One.mp3', 'Two.mp3']);
    expect(find.byType(MyFilesScreen), findsOneWidget);
    Navigator.of(tester.element(find.byType(MyFilesScreen))).pop();
    await tester.pumpAndSettle();
    expect(find.byType(MyFilesScreen), findsNothing);
  });

  testWidgets('a drop does not dismiss a dialog that is open', (tester) async {
    final (drop, library, _) = await _pump(tester);
    final context = tester.element(find.byType(Scaffold).first);
    unawaited(
      showDialog<void>(
        context: context,
        useRootNavigator: true,
        builder: (_) => const AlertDialog(content: Text('Question')),
      ),
    );
    await tester.pumpAndSettle();
    drop.drop(['/a/One.mp3']);
    await tester.pumpAndSettle();
    expect(find.text('Question'), findsOneWidget);
    expect(library.imported, ['One.mp3']);
    expect(find.byType(MyFilesScreen, skipOffstage: false), findsOneWidget);
  });

  testWidgets('a warm delivery of a path that overtakes a pending one: each '
      'release carries its own token', (tester) async {
    final drop = FakeFileDropSource();
    final library = FakeLocalFileLibrary();
    await pumpApp(
      tester,
      FakePodcastRepository(),
      localFiles: library,
      overrides: [fileDropSourceProvider.overrideWithValue(drop)],
      selectTab: false,
    );
    // A waited for Dart and is handled after a frame; B is warm and reaches
    // the automation first.
    drop.dropEarly(['/a/Same.mp3']);
    drop.drop(['/a/Same.mp3']);
    await tester.pumpAndSettle();
    final a = drop.tokenOf('/a/Same.mp3');
    final b = drop.tokenOf('/a/Same.mp3', 1);
    expect(a, isNot(b));
    expect(library.imported, ['Same.mp3', 'Same.mp3']);
    // B settled first (it was handled first), and says so with its own token.
    expect(drop.released, [b, a]);
  });
}
