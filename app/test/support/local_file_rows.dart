import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/local_files/drift_local_file_library.dart';
import 'package:blackholecast/domain/local_files.dart';

/// The folder the copies of [insertLocalFile] pretend to live in (no file is
/// written: only the paths are built).
const fakeLocalFilesDirectory = '/my_files';

/// Stores a `local_files` row (no copy on disk) and returns the file as the
/// data layer reads it.
Future<LocalFile> insertLocalFile(
  AppDatabase db,
  String id, {
  String title = 'Tune',
  String? album,
  Duration? duration,
  bool cover = false,
  DateTime? addedAt,
}) async {
  final row = LocalFileRow(
    id: id,
    title: title,
    album: album,
    durationMs: duration?.inMilliseconds,
    fileName: '$id.mp3',
    coverFileName: cover ? '$id.cover.jpg' : null,
    originalName: '$title.mp3',
    sizeBytes: 1024,
    mimeType: 'audio/mpeg',
    titleFromTags: true,
    addedAt: addedAt ?? DateTime.utc(2026, 12, 1),
  );
  await db.into(db.localFiles).insert(row);
  return localFileFromRow(row, fakeLocalFilesDirectory);
}
