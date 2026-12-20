import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/local_file_picker.dart';
import '../../domain/local_files.dart' show LocalFileImportFailure;
import '../../domain/opml_files.dart';
import '../../state/my_files.dart';
import 'open_my_files.dart';

/// An audio file the user opened with the app or shared to it (T5): shows My
/// files (once, however many files arrive, in the Library tab) and copies the
/// file through the same import as Add audio, so the progress, the notice and
/// the refusals are the ones Add audio shows. [file] is the scratch copy native made (or
/// the reason it could not); the import deletes it.
Future<void> openIncomingAudio(WidgetRef ref, OpenedOpmlFile file) {
  openMyFilesOnce(ref);
  return ref.read(myFilesImportProvider.notifier).importFiles([
    PickedAudio(
      path: file.path,
      name: file.fileName,
      refusal: switch (file.failure) {
        OpenedOpmlFailure.tooLarge => LocalFileImportFailure.tooLarge,
        OpenedOpmlFailure.unreadable => LocalFileImportFailure.unreadable,
        null => null,
      },
    ),
  ], temporary: true);
}
