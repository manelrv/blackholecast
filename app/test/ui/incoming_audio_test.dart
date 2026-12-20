import 'dart:convert';

import 'package:blackholecast/domain/opml_files.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/my_files.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/my_files/my_files_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_incoming_opml_source.dart';
import '../support/fake_local_files.dart';
import '../support/fake_opml_files.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';
import '../support/staging_area.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

void main() {
  late StagingArea area;
  late FakeIncomingOpmlSource source;
  late FakeLocalFileLibrary library;

  setUp(() {
    area = StagingArea.create();
    source = FakeIncomingOpmlSource();
    library = FakeLocalFileLibrary();
  });

  Future<void> pump(WidgetTester tester) => pumpApp(
    tester,
    FakePodcastRepository(),
    localFiles: library,
    overrides: [
      incomingOpmlSourceProvider.overrideWithValue(source),
      incomingAudioGuardProvider.overrideWithValue(area.guard),
      opmlFilePickerProvider.overrideWithValue(FakeOpmlFilePicker()),
    ],
  );

  OpenedOpmlFile audio(String name) {
    final file = area.file('${name.hashCode}.tmp');
    return OpenedOpmlFile(fileName: name, audio: true, path: file.path);
  }

  testWidgets('an opened audio file is copied through the My files import and '
      'the screen shows the notice', (tester) async {
    await pump(tester);
    expect(find.byType(MyFilesScreen), findsNothing);

    source.open(audio('Episode 1.mp3'));
    // Not settled: the notice is only there for a few seconds.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(library.imported, ['Episode 1.mp3']);
    expect(find.byType(MyFilesScreen), findsOneWidget);
    expect(find.text(l10n.myFilesImportDone(1)), findsOneWidget);
    expect(area.dir.listSync(), isEmpty);
    // The notice goes away by itself, like after Add audio.
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.text(l10n.myFilesImportDone(1)), findsNothing);
  });

  testWidgets('a second file while My files is open does not stack another '
      'screen', (tester) async {
    await pump(tester);
    source.open(audio('a.mp3'));
    await tester.pumpAndSettle();
    source.open(audio('b.flac'));
    await tester.pumpAndSettle();
    expect(find.byType(MyFilesScreen), findsOneWidget);
    expect(library.imported, ['a.mp3', 'b.flac']);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(MyFilesScreen), findsNothing);
  });

  // One My files, in the Library tab (shell route: the mini player and the
  // tabs stay), whichever way the file comes in.
  Future<void> openFromLibrary(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('my-files-entry')));
    await tester.pumpAndSettle();
  }

  Finder allMyFiles() => find.byType(MyFilesScreen, skipOffstage: false);
  bool rootCanPop(WidgetTester tester) =>
      tester.state<NavigatorState>(find.byType(Navigator).first).canPop();

  testWidgets('a shared file while My files is already in the Library tab '
      'opens no second screen over the app', (tester) async {
    await pump(tester);
    await openFromLibrary(tester);
    expect(allMyFiles(), findsOneWidget);

    source.open(audio('a.mp3'));
    await tester.pumpAndSettle();

    expect(library.imported, ['a.mp3']);
    expect(allMyFiles(), findsOneWidget);
    expect(rootCanPop(tester), isFalse, reason: 'nothing over the shell');
  });

  testWidgets('a shared file while another tab shows opens My files once, in '
      'the Library tab', (tester) async {
    await pump(tester);
    await openFromLibrary(tester);
    await openTab(tester, ShellTab.home);
    expect(allMyFiles(), findsOneWidget);

    source.open(audio('a.mp3'));
    await tester.pumpAndSettle();

    expect(allMyFiles(), findsOneWidget);
    expect(find.byType(MyFilesScreen), findsOneWidget);
    expect(rootCanPop(tester), isFalse, reason: 'nothing over the shell');
    expect(find.byType(NavigationBar), findsOneWidget);
  });

  testWidgets('a file that is not audio is refused with the formats list, '
      'nothing is added', (tester) async {
    await pump(tester);
    source.open(audio('photo.jpg'));
    await tester.pumpAndSettle();
    expect(find.byType(MyFilesScreen), findsOneWidget);
    expect(find.textContaining('photo.jpg'), findsOneWidget);
    expect(find.byKey(const ValueKey('my-files-import-dismiss')), findsOne);
    expect(find.text(l10n.myFilesImportDone(1)), findsNothing);
    expect(area.dir.listSync(), isEmpty);
  });

  testWidgets('an audio file native could not copy is shown as not read', (
    tester,
  ) async {
    await pump(tester);
    source.open(
      const OpenedOpmlFile(
        fileName: 'gone.mp3',
        audio: true,
        failure: OpenedOpmlFailure.unreadable,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MyFilesScreen), findsOneWidget);
    expect(find.textContaining('gone.mp3'), findsOneWidget);
    expect(library.imported, isEmpty);
  });

  testWidgets('an OPML file still opens the import preview, not My files', (
    tester,
  ) async {
    await pump(tester);
    source.open(
      OpenedOpmlFile(
        fileName: 'podcasts.opml',
        bytes: utf8.encode(
          '<opml version="2.0"><body><outline type="rss" text="Orbit" '
          'xmlUrl="https://orbit.example.com/feed.xml"/></body></opml>',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.opmlImportTitle), findsOneWidget);
    expect(find.byType(MyFilesScreen), findsNothing);
    expect(library.imported, isEmpty);
  });

  testWidgets('later shared audio does not dismiss a refusal', (tester) async {
    await pump(tester);
    source.open(audio('photo.jpg'));
    await tester.pumpAndSettle();
    expect(find.textContaining('photo.jpg'), findsOneWidget);

    source.open(audio('episode.mp3'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    expect(library.imported, contains('episode.mp3'));
    expect(find.textContaining('photo.jpg'), findsOneWidget);
    expect(area.dir.listSync(), isEmpty);
  });

  testWidgets('a file native refused as too large says so, with its name', (
    tester,
  ) async {
    await pump(tester);
    source.open(
      const OpenedOpmlFile(
        fileName: 'huge.wav',
        audio: true,
        failure: OpenedOpmlFailure.tooLarge,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.myFilesTooLarge('huge.wav')), findsOneWidget);
    expect(library.imported, isEmpty);
  });
}
