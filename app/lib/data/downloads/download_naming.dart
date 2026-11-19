import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../../domain/podcast_repository.dart';

/// Stable hash of an episode: the first 128 bits of the SHA-256 of the
/// normalized feed URL and the GUID, as 32 hex digits. It reveals nothing
/// about the episode and is safe in a file name. Every attempt to download
/// the episode starts its names with it.
String downloadKeyHash(Uri feedUrl, String guid) {
  final key = '${normalizeFeedUrl(feedUrl)}\u0000$guid';
  return sha256.convert(utf8.encode(key)).toString().substring(0, 32);
}

/// A fresh attempt suffix: 32 bits as 8 hex digits, 31 of them random. The top
/// bit is the network policy the attempt was requested with (1 = Wi-Fi only),
/// so recovery after a crash can repeat the original request without a
/// column of its own (see [wifiOnlyOfFileName]).
String _attempt(Random? random, bool wifiOnly) {
  final r = random ?? Random.secure();
  final bits = r.nextInt(1 << 31) | (wifiOnly ? 1 << 31 : 0);
  return bits.toRadixString(16).padLeft(8, '0');
}

/// File name of a new download attempt: `<key hash>-<attempt>.<extension>`.
/// The extension comes from the enclosure (players need it, notably AVPlayer
/// on iOS). Each attempt has its own name, so a late report or write of an
/// earlier attempt can never touch the file of a later one; the name without
/// its extension is the attempt's task id (see [taskIdOfFileName]). [wifiOnly]
/// is the network policy of the request, kept in the attempt suffix.
String newDownloadFileName(
  Uri feedUrl,
  String guid,
  Uri enclosure,
  String? mimeType, {
  required bool wifiOnly,
  Random? random,
}) =>
    '${downloadKeyHash(feedUrl, guid)}-${_attempt(random, wifiOnly)}'
    '.${_extension(enclosure, mimeType)}';

/// The name of the attempt after the one that used [fileName]: same hash and
/// extension, new attempt suffix with the given [wifiOnly] policy.
String nextAttemptFileName(
  String fileName, {
  required bool wifiOnly,
  Random? random,
}) {
  final dot = fileName.lastIndexOf('.');
  final stem = dot < 0 ? fileName : fileName.substring(0, dot);
  final ext = dot < 0 ? 'mp3' : fileName.substring(dot + 1);
  final hash = stem.length >= 32 ? stem.substring(0, 32) : stem;
  return '$hash-${_attempt(random, wifiOnly)}.$ext';
}

final _attemptSuffix = RegExp(r'^[0-9a-f]{32}-([0-9a-f]{8})$');

/// The network policy an attempt was requested with: true for Wi-Fi only.
/// A name without an attempt suffix (from before attempts existed) or that is
/// not ours reads as Wi-Fi only, the safe default.
bool wifiOnlyOfFileName(String fileName) {
  final match = _attemptSuffix.firstMatch(taskIdOfFileName(fileName));
  if (match == null) return true;
  return int.parse(match.group(1)![0], radix: 16) >= 8;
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
