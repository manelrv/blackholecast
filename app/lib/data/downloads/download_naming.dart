import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../../domain/episode_companions.dart';
import '../../domain/podcast_repository.dart';

/// Stable hash of an episode: the first 128 bits of the SHA-256 of the
/// normalized feed URL and the GUID, as 32 hex digits. It reveals nothing
/// about the episode and is safe in a file name. Every attempt to download
/// the episode starts its names with it.
String downloadKeyHash(Uri feedUrl, String guid) {
  final key = '${normalizeFeedUrl(feedUrl)}\u0000$guid';
  return sha256.convert(utf8.encode(key)).toString().substring(0, 32);
}

/// A fresh attempt suffix: 32 random bits as 8 hex digits.
String _attempt(Random? random) => (random ?? Random.secure())
    .nextInt(1 << 32)
    .toRadixString(16)
    .padLeft(8, '0');

/// File name of a new download attempt: `<key hash>-<attempt>.<extension>`.
/// The extension comes from the enclosure (players need it, notably AVPlayer
/// on iOS). Each attempt has its own name, so a late report or write of an
/// earlier attempt can never touch the file of a later one; the name without
/// its extension is the attempt's task id (see [taskIdOfFileName]).
String newDownloadFileName(
  Uri feedUrl,
  String guid,
  Uri enclosure,
  String? mimeType, {
  Random? random,
}) =>
    '${downloadKeyHash(feedUrl, guid)}-${_attempt(random)}'
    '.${_extension(enclosure, mimeType)}';

/// The name of the attempt after the one that used [fileName]: same hash and
/// extension, new attempt suffix.
String nextAttemptFileName(String fileName, {Random? random}) {
  final dot = fileName.lastIndexOf('.');
  final stem = dot < 0 ? fileName : fileName.substring(0, dot);
  final ext = dot < 0 ? 'mp3' : fileName.substring(dot + 1);
  final hash = stem.length >= 32 ? stem.substring(0, 32) : stem;
  return '$hash-${_attempt(random)}.$ext';
}

/// The task id of a download file name (the name without its extension).
String taskIdOfFileName(String fileName) {
  final dot = fileName.lastIndexOf('.');
  return dot < 0 ? fileName : fileName.substring(0, dot);
}

final _managedName = RegExp(r'^[0-9a-f]{32}(-[0-9a-f]{8})?\.[a-z0-9]{1,5}$');

/// Whether [name] is a file name this app gave to a download: a bare name (no
/// directory part) of the hashed form. Only such names are ever unlinked;
/// the attempt part is optional so names from before attempts still match.
bool isManagedFileName(String name) => _managedName.hasMatch(name);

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

/// Name of the directory (inside the downloads directory) that holds the
/// companion files (chapters...) of downloaded episodes. Audio files never
/// live there and the audio clean-up never looks inside.
const companionDirectoryName = 'companions';

/// File name of the companion of kind [kind] of an episode:
/// `<key hash>.<kind suffix>` (see [downloadKeyHash]). Derived from the
/// episode alone, so whoever removes the download can name its companions
/// without trusting anything stored.
String companionFileName(Uri feedUrl, String guid, CompanionKind kind) =>
    '${downloadKeyHash(feedUrl, guid)}.${kind.fileSuffix}';

final _companionName = RegExp(
  '^[0-9a-f]{32}\\.(${CompanionKind.values.map((k) => RegExp.escape(k.fileSuffix)).join('|')})(\\.tmp)?\$',
);

/// Whether [name] is a companion file name of this app (or the temporary
/// name of one being written): a bare name, no directory part.
bool isCompanionFileName(String name) => _companionName.hasMatch(name);
