import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/my_files/my_files_screen.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_local_files.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

/// Opens the My files screen over the Library tab, the way its entry does.
Future<void> openMyFiles(
  WidgetTester tester, {
  FakeLocalFileLibrary? library,
  FakeLocalFilePicker? picker,
  MemoryMyFilesViewStore? viewStore,
  MemoryImportFolderStore? folderStore,
  FakeEpisodePlayer? player,
  FakePodcastRepository? repository,
  List<Override> overrides = const [],
  FakeEpisodeStateRepository? states,
  MemoryAutoDeleteStore? autoDelete,
  DateTime Function()? clock,
  String locale = 'en',
}) async {
  await pumpApp(
    tester,
    repository ?? FakePodcastRepository(),
    localFiles: library,
    localFilePicker: picker,
    myFilesViewStore: viewStore,
    importFolderStore: folderStore,
    player: player,
    overrides: overrides,
    episodeStates: states,
    autoDeleteStore: autoDelete,
    autoDeleteClock: clock,
    locale: locale,
  );
  await openMyFilesOver(tester);
}

/// Opens the screen over an app that is already pumped.
Future<void> openMyFilesOver(WidgetTester tester) async {
  final context = tester.element(find.byType(Scaffold).first);
  Navigator.of(context)
      .push<void>(MaterialPageRoute(builder: (_) => const MyFilesScreen()));
  await tester.pumpAndSettle();
}

/// The accepted formats as the screens print them.
String formatsText() =>
    localFileExtensions.map((e) => e.toUpperCase()).join(', ');

/// The common formats under Add audio and in the empty state, as printed.
String commonFormatsText() =>
    localFileCommonExtensions.map((e) => e.toUpperCase()).join(', ');
