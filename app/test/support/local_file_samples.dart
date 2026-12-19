import 'package:blackholecast/domain/local_files.dart';

/// A [LocalFile] for tests; [minute] is its import time (later = newer).
LocalFile localFileOf(
  String id, {
  String? title,
  String? artist,
  String? album,
  Duration? duration,
  int minute = 0,
  int sizeBytes = 1000,
  String? renamedTitle,
  String? coverPath,
  String? originalName,
  bool titleFinal = true,
}) => LocalFile(
  id: id,
  title: title ?? id,
  renamedTitle: renamedTitle,
  artist: artist,
  album: album,
  duration: duration,
  path: '/files/$id.mp3',
  coverPath: coverPath,
  originalName: originalName ?? '$id.mp3',
  titleFinal: titleFinal,
  sizeBytes: sizeBytes,
  mimeType: 'audio/mpeg',
  addedAt: DateTime.utc(2026, 12, 19, 10, minute),
);
