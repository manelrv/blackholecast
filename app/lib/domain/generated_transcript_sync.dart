/// Sync of the transcripts a device generated (D35, S9 of
/// `odd/tasks/auto-transcription.md`): the id they share, and the small
/// interfaces between the transcript files, the sync metadata and the engine.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;

import 'podcast_repository.dart' show normalizeFeedUrl;

/// The id of the generated transcript of an episode, on the device and on the
/// server: the lower-case hexadecimal SHA-256 of the normalized feed URL, a
/// line feed and the GUID (64 characters).
String generatedTranscriptId(Uri feedUrl, String guid) => sha256
    .convert(utf8.encode('${normalizeFeedUrl(feedUrl)}\n$guid'))
    .toString();

/// The lower-case hexadecimal SHA-256 of [bytes] (the `sha256` of the item and
/// the `X-Sha256` header, always of the decompressed WebVTT).
String transcriptSha256(List<int> bytes) => sha256.convert(bytes).toString();

/// [value] as the server accepts it for `language` (at most 16 characters) or
/// `model` (at most 64): control characters dropped, cut to [max] characters,
/// empty when null.
String transcriptLabel(String? value, int max) {
  final clean = (value ?? '').replaceAll(
    RegExp(r'[\u0000-\u001f\u007f-\u009f]'),
    '',
  );
  final runes = clean.runes;
  return runes.length <= max ? clean : String.fromCharCodes(runes.take(max));
}

/// Where the files of the generated transcripts are read and written for sync,
/// without recording anything to sync: what a pulled transcript does. Nothing
/// here throws.
abstract interface class GeneratedTranscriptFiles {
  /// The WebVTT kept for the episode, or null.
  Future<Uint8List?> read(Uri feedUrl, String guid);

  /// Keeps [vtt] as the generated transcript of the episode (checked like a
  /// transcript this device made, and indexed for search). False, keeping
  /// nothing, when it has no text, is too large or the disk refuses.
  Future<bool> write(
    Uri feedUrl,
    String guid,
    Uint8List vtt, {
    String? language,
    String? model,
  });

  /// Keeps [vtt], a transcript pulled from the server, only if
  /// [stillExpected] says so at the moment of the write: it is asked inside
  /// the episode's critical section (the same one a local save or delete
  /// holds), so a regeneration or deletion made meanwhile is never overwritten.
  /// False, keeping nothing, when it said no or [write] would return false.
  Future<bool> writeDownloaded(
    Uri feedUrl,
    String guid,
    Uint8List vtt, {
    required Future<bool> Function() stillExpected,
    String? language,
    String? model,
  });

  /// Deletes the file and the search rows of the episode.
  Future<void> delete(Uri feedUrl, String guid);
}

/// What the sync metadata records of the transcripts this device saves and
/// deletes itself (`generated_transcripts`, in the transaction that stamps the
/// row and queues it). Nothing here throws.
abstract interface class GeneratedTranscriptLedger {
  /// A transcript was generated here: stamps and queues a live row.
  Future<void> recordSaved(
    Uri feedUrl,
    String guid,
    Uint8List vtt, {
    String? language,
    String? model,
  });

  /// The transcript of the episode was deleted here: stamps and queues the
  /// tombstone (nothing when there is no live row).
  Future<void> recordDeleted(Uri feedUrl, String guid);

  /// The same for every episode in [episodes] (delete all).
  Future<void> recordAllDeleted(List<(Uri, String)> episodes);

  /// Every id that has a row (tombstones too).
  Future<Set<String>> recordedIds();

  /// A transcript kept before this device recorded it (the start-up
  /// backfill): a live row, only when the episode has none.
  Future<void> recordExisting(
    Uri feedUrl,
    String guid,
    Uint8List vtt, {
    String? language,
    String? model,
    DateTime? created,
  });
}

/// What this device knows of where a generated transcript comes from.
class GeneratedTranscriptSyncInfo {
  const GeneratedTranscriptSyncInfo({
    required this.originDeviceId,
    required this.fromOtherDevice,
    required this.downloaded,
    this.originPlatform,
  });

  /// The device that generated the text (an opaque id: nothing says whether it
  /// is a Mac).
  final String originDeviceId;

  /// The platform of the device that generated the text (`macos`, `ios`,
  /// `android`, `windows` or `linux`); null when it did not say. With
  /// [fromOtherDevice] it tells "transcribed by your Mac".
  final String? originPlatform;

  /// Generated on a device other than this one.
  final bool fromOtherDevice;

  /// This device holds the text. False while a pulled transcript waits in the
  /// download queue.
  final bool downloaded;
}

/// The device-local state of transcript sync, for the screens.
abstract interface class GeneratedTranscriptSyncState {
  /// Whether the server's transcript quota is full: no transcript uploads
  /// until the user deletes one (or one is deleted on another device).
  Stream<bool> watchQuotaFull();

  /// The synced transcript of the episode, null when there is none (or it was
  /// deleted).
  Future<GeneratedTranscriptSyncInfo?> info(Uri feedUrl, String guid);
}
