import 'package:blackholecast/ui/settings/settings_screen.dart'
    show SettingsSection;

import 'dart:async';

import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/watched_folder.dart';
import 'package:blackholecast/ui/my_files/my_files_text.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/my_files.dart';
import 'package:blackholecast/ui/settings/watched_folder_row.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:blackholecast/state/watched_folder.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_local_files.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_watched_folder.dart';
import '../support/pump_app.dart';
import '../support/staging_area.dart';

final l10n = lookupAppLocalizations(const Locale('en'));
const _tree = WatchedFolder(uri: 'content://tree/Music', name: 'Music');
final _old = DateTime.now()
    .subtract(const Duration(hours: 1))
    .millisecondsSinceEpoch;

WatchedEntry _doc(String id, String name) =>
    WatchedEntry(id: id, name: name, lastModified: _old);

/// The app goes to the background and comes back, through the states the
/// framework allows.
void leaveAndReturn(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

void main() {
  late StagingArea area;
  late FakeWatchedFolderPlatform platform;
  late MemoryWatchedFolderStore store;
  late FakeLocalFileLibrary library;

  setUp(() {
    area = StagingArea.create();
    platform = FakeWatchedFolderPlatform(area: area)..picked = _tree;
    store = MemoryWatchedFolderStore();
    library = FakeLocalFileLibrary();
  });

  Future<void> pump(
    WidgetTester tester, {
    TargetPlatform target = TargetPlatform.android,
  }) => pumpApp(
    tester,
    FakePodcastRepository(),
    localFiles: library,
    watchedFolderPlatform: platform,
    watchedFolderStore: store,
    overrides: [
      platformServicesProvider.overrideWithValue(platformServicesFor(target)),
      incomingAudioGuardProvider.overrideWithValue(area.guard),
    ],
  );

  group('scan on start and resume', () {
    testWidgets('the app start adds the new audio and says how many', (
      tester,
    ) async {
      store.folder = _tree;
      platform.entries.addAll([_doc('d1', 'a.mp3'), _doc('d2', 'b.m4a')]);
      await pump(tester);
      await tester.pumpAndSettle();
      expect(library.imported, ['a.mp3', 'b.m4a']);
      expect(find.text(l10n.watchedFolderAdded(2)), findsOneWidget);
    });

    testWidgets('a resume scans again; nothing new says nothing', (
      tester,
    ) async {
      store.folder = _tree;
      platform.entries.add(_doc('d1', 'a.mp3'));
      await pump(tester);
      await tester.pumpAndSettle();
      library.imported.clear();
      await tester.pump(const Duration(seconds: 10));

      leaveAndReturn(tester);
      await tester.pumpAndSettle();
      expect(platform.listed, hasLength(2));
      expect(library.imported, isEmpty);

      platform.entries.add(_doc('d2', 'b.mp3'));
      leaveAndReturn(tester);
      await tester.pumpAndSettle();
      expect(library.imported, ['b.mp3']);
      expect(find.text(l10n.watchedFolderAdded(1)), findsOneWidget);
    });

    testWidgets('a refusal from the watched folder is shown on the current '
        'route', (tester) async {
      store.folder = _tree;
      platform.entries.addAll([_doc('d1', 'a.mp3'), _doc('d2', 'fake.mp3')]);
      library.unsupportedNames.add('fake.mp3');
      await pump(tester);
      await tester.pumpAndSettle();
      expect(find.text(l10n.watchedFolderRefused(1)), findsOneWidget);
      expect(find.text(l10n.watchedFolderAdded(1)), findsOneWidget);
    });

    testWidgets('an unreadable-only scan is reported on the current route', (
      tester,
    ) async {
      store.folder = _tree;
      platform.entries.add(_doc('d1', 'unreadable.mp3'));
      library.unreadable.add('unreadable.mp3');

      await pump(tester);
      await tester.pumpAndSettle();

      expect(find.text(l10n.watchedFolderRefused(1)), findsOneWidget);
      expect(store.ledger[_tree.uri] ?? {}, isEmpty);
    });

    testWidgets('no folder chosen: nothing is listed', (tester) async {
      await pump(tester);
      await tester.pumpAndSettle();
      expect(platform.listed, isEmpty);
    });

    testWidgets('a revoked permission is explained and the setting is off', (
      tester,
    ) async {
      store.folder = _tree;
      platform.listError = const WatchedFolderException(
        WatchedFolderProblem.revoked,
      );
      await pump(tester);
      await tester.pumpAndSettle();
      expect(find.text(l10n.watchedFolderRevoked), findsOneWidget);
      expect(store.folder, isNull);
    });

    testWidgets('where the platform has no watched folder nothing runs', (
      tester,
    ) async {
      store.folder = _tree;
      await pump(tester, target: TargetPlatform.iOS);
      await tester.pumpAndSettle();
      expect(platform.listed, isEmpty);
    });
  });

  group('Settings > Storage row', () {
    Future<void> open(
      WidgetTester tester, {
      TargetPlatform target = TargetPlatform.android,
    }) async {
      await pump(tester, target: target);
      await openSettingsSection(
        tester,
        l10n.settingsTitle,
        SettingsSection.downloads,
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('settings-clear-image-cache')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      final row = find.byKey(const ValueKey('settings-watched-folder'));
      if (row.evaluate().isNotEmpty) await tester.ensureVisible(row);
      await tester.pumpAndSettle();
    }

    testWidgets('Android: none chosen; Choose folder picks, scans and shows '
        'the folder', (tester) async {
      platform.entries.add(_doc('d1', 'a.mp3'));
      await open(tester);
      expect(find.text(l10n.settingsWatchedFolder), findsOneWidget);
      expect(find.text(l10n.settingsWatchedFolderNone), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('watched-folder-choose')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('watched-folder-add-all')));
      await tester.pumpAndSettle();
      expect(store.folder, _tree);
      expect(library.imported, ['a.mp3']);
      expect(find.text(l10n.settingsWatchedFolderSet('Music')), findsOneWidget);
      expect(find.byKey(const ValueKey('watched-folder-stop')), findsOneWidget);
    });

    testWidgets('Stop watching releases the permission', (tester) async {
      store.folder = _tree;
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('watched-folder-stop')));
      await tester.pumpAndSettle();
      expect(platform.released, [_tree.uri]);
      expect(store.folder, isNull);
      expect(find.text(l10n.settingsWatchedFolderNone), findsOneWidget);
    });

    testWidgets('a turned-off setting shows why', (tester) async {
      store.problem = WatchedFolderProblem.missing;
      await open(tester);
      expect(find.text(l10n.watchedFolderMissing), findsOneWidget);
      expect(
        find.byKey(const ValueKey('watched-folder-choose')),
        findsOneWidget,
      );
    });

    testWidgets('a folder that cannot be used is explained', (tester) async {
      platform.pickError = const WatchedFolderException(
        WatchedFolderProblem.pickFailed,
      );
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('watched-folder-choose')));
      await tester.pumpAndSettle();
      expect(find.text(l10n.watchedFolderPickFailed), findsOneWidget);
      expect(store.folder, isNull);
    });

    testWidgets('leaving Settings while the system picker is open gives the '
        'new grant back and keeps the old state', (tester) async {
      platform.entries.add(_doc('d1', 'a.mp3'));
      platform.pickGate = Completer<void>();
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('watched-folder-choose')));
      await tester.pump();
      // The user leaves Settings while the picker is open.
      await tester.pageBack();
      await tester.pumpAndSettle();
      platform.pickGate!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(store.folder, isNull);
      expect(library.imported, isEmpty);
      expect(platform.released, [_tree.uri]);
    });

    testWidgets('iOS has no watched folder row', (tester) async {
      await open(tester, target: TargetPlatform.iOS);
      expect(find.text(l10n.settingsWatchedFolder), findsNothing);
    });

    testWidgets('no row where the folder access is unavailable', (
      tester,
    ) async {
      platform = FakeWatchedFolderPlatform(available: false, area: area);
      await open(tester);
      expect(find.text(l10n.settingsWatchedFolder), findsNothing);
    });

    testWidgets('the row shows the accepted formats, common ones and "and '
        'more"', (tester) async {
      await open(tester);
      expect(
        find.text(l10n.myFilesFormats(localFileCommonFormatsText())),
        findsOneWidget,
      );
    });

    testWidgets('the question names the folder and the count; Only new from '
        'now on copies nothing', (tester) async {
      platform.entries.addAll([_doc('d1', 'a.mp3'), _doc('d2', 'b.mp3')]);
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('watched-folder-choose')));
      await tester.pumpAndSettle();
      expect(
        find.text(l10n.watchedFolderExistingBody(2, 'Music')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('watched-folder-only-new')));
      await tester.pumpAndSettle();
      expect(store.folder, _tree);
      expect(library.imported, isEmpty);
      expect(store.ledger[_tree.uri]!.keys, unorderedEquals(['d1', 'd2']));
    });

    testWidgets('dismissing the question keeps the old setting', (
      tester,
    ) async {
      platform.entries.add(_doc('d1', 'a.mp3'));
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('watched-folder-choose')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      expect(store.folder, isNull);
      expect(library.imported, isEmpty);
      expect(platform.released, [_tree.uri]);
    });
  });

  group('narrow pane', () {
    Future<void> openNarrow(WidgetTester tester) async {
      tester.view.physicalSize = const Size(300, 1400);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformServicesProvider.overrideWithValue(
              platformServicesFor(TargetPlatform.android),
            ),
            watchedFolderPlatformProvider.overrideWithValue(platform),
            watchedFolderStoreProvider.overrideWithValue(store),
            incomingAudioGuardProvider.overrideWithValue(area.guard),
          ],
          child: const MaterialApp(
            locale: Locale('ca'),
            localizationsDelegates: [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SingleChildScrollView(child: WatchedFolderRow()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    void expectTextNotSqueezed(WidgetTester tester) {
      final ca = lookupAppLocalizations(const Locale('ca'));
      final tile = tester.getSize(
        find.byKey(const ValueKey('settings-watched-folder')),
      );
      final title = tester.getSize(find.text(ca.settingsWatchedFolder));
      expect(title.width, greaterThanOrEqualTo(tile.width / 2));
    }

    testWidgets('Choose folder sits below the text and still taps', (
      tester,
    ) async {
      platform.entries.add(_doc('d1', 'a.mp3'));
      await openNarrow(tester);
      expectTextNotSqueezed(tester);
      final subtitle = find.text(
        lookupAppLocalizations(const Locale('ca')).settingsWatchedFolderNone,
      );
      expect(
        tester
            .getTopLeft(find.byKey(const ValueKey('watched-folder-choose')))
            .dy,
        greaterThan(tester.getBottomLeft(subtitle).dy),
      );
      // The existing question dialog is not what is under test: show it at
      // the normal text size.
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.tap(find.byKey(const ValueKey('watched-folder-choose')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('watched-folder-add-all')),
        findsOneWidget,
      );
    });

    testWidgets('Stop watching sits below the text and still taps', (
      tester,
    ) async {
      store.folder = _tree;
      await openNarrow(tester);
      expectTextNotSqueezed(tester);
      await tester.tap(find.byKey(const ValueKey('watched-folder-stop')));
      await tester.pumpAndSettle();
      expect(store.folder, isNull);
    });
  });
}
