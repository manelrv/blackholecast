import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/local_files/auto_delete_store.dart';
import '../domain/local_files.dart';
import '../domain/my_files_auto_delete.dart';
import '../domain/my_files_auto_delete_service.dart';
import 'my_files.dart';
import 'providers.dart';

/// Where the automatic-deletion settings and marks of My files are kept: the
/// device's settings table (I42, S9; never synced or exported).
final autoDeleteStoreProvider = Provider<AutoDeleteStore>(
  (ref) => SettingsAutoDeleteStore(ref.watch(databaseProvider)),
);

/// The clock the automatic deletion and its list read; tests override it.
final autoDeleteClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// The two settings; Never and Never until they are read.
final autoDeleteSettingsProvider = StreamProvider<AutoDeleteSettings>(
  (ref) => ref.watch(autoDeleteStoreProvider).watchSettings(),
);

/// The per-file marks (warning start, keeps).
final autoDeleteMarksProvider = StreamProvider<AutoDeleteMarks>(
  (ref) => ref.watch(autoDeleteStoreProvider).watchMarks(),
);

/// The automatic deletion of My files. Started by `DownloadAutomation`, which
/// runs it when the app starts and resumes; it also reacts to a file of My
/// files being finished or let go by the player. Deletes through
/// [deleteLocalFile], the same path as the menu.
final myFilesAutoDeleteProvider = Provider<MyFilesAutoDelete>((ref) {
  final library = ref.watch(localFileLibraryProvider);
  final player = ref.watch(episodePlayerProvider);
  final service = MyFilesAutoDelete(
    library: library,
    states: ref.watch(episodeStateRepositoryProvider),
    store: ref.watch(autoDeleteStoreProvider),
    player: player,
    delete: (id) => deleteLocalFile(library: library, player: player, id: id),
    clock: ref.watch(autoDeleteClockProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});

/// What the rules say about the files shown now: the "Will be deleted soon"
/// list and the files that entered it and have no mark yet (the screen records
/// them, so what is shown is what the deletion later honours). Empty while
/// anything is loading, and with both settings Never.
final autoDeleteReviewProvider = Provider<AutoDeleteReview>((ref) {
  final settings = ref.watch(autoDeleteSettingsProvider).value;
  final marks = ref.watch(autoDeleteMarksProvider).value;
  final files = ref.watch(localFilesProvider).value;
  final states = ref.watch(episodeStatesProvider(localFilesFeedUrl)).value;
  const none = AutoDeleteReview(
    soon: [],
    delete: [],
    newWarned: {},
    dropWarned: {},
    dropKept: {},
  );
  if (settings == null ||
      marks == null ||
      files == null ||
      states == null ||
      !settings.isOn) {
    return none;
  }
  // The days left change at midnight too.
  ref.watch(localDayProvider);
  return reviewAutoDelete(
    files: files,
    states: states,
    settings: settings,
    marks: marks,
    now: ref.watch(autoDeleteClockProvider)(),
  );
});
