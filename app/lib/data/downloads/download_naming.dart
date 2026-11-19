import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../domain/podcast_repository.dart';

/// Stable id of the download task of an episode: the first 128 bits of the
/// SHA-256 of the normalized feed URL and the GUID, as 32 hex digits. It
/// reveals nothing about the episode and is safe in a file name.
String downloadTaskId(Uri feedUrl, String guid) {
  final key = '${normalizeFeedUrl(feedUrl)}\u0000$guid';
  return sha256.convert(utf8.encode(key)).toString().substring(0, 32);
}

/// File name of a download: [downloadTaskId] plus the extension of the
/// enclosure (players need it, notably AVPlayer on iOS).
String downloadFileName(
  Uri feedUrl,
  String guid,
  Uri enclosure,
  String? mimeType,
) => '${downloadTaskId(feedUrl, guid)}.${_extension(enclosure, mimeType)}';

/// The task id of a [downloadFileName] (the name without its extension).
String taskIdOfFileName(String fileName) {
  final dot = fileName.lastIndexOf('.');
  return dot < 0 ? fileName : fileName.substring(0, dot);
}

final _plainExtension = RegExp(r'^[a-z0-9]{1,5}$');

String _extension(Uri enclosure, String? mimeType) {
  final segments = enclosure.pathSegments;
  final last = segments.isEmpty ? '' : segments.last;
  final dot = last.lastIndexOf('.');
  if (dot >= 0) {
    final ext = last.substring(dot + 1).toLowerCase();
    if (_plainExtension.hasMatch(ext)) return ext;
  }
  return switch (mimeType?.toLowerCase().split(';').first.trim()) {
    'audio/mp4' || 'audio/x-m4a' || 'audio/m4a' => 'm4a',
    'audio/aac' => 'aac',
    'audio/ogg' => 'ogg',
    'audio/opus' => 'opus',
    'audio/wav' || 'audio/x-wav' => 'wav',
    'audio/flac' => 'flac',
    'audio/webm' => 'webm',
    _ => 'mp3',
  };
}
