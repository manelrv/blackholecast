/// Companion files of an episode: small files the feed points to (chapters
/// and transcripts) that are saved next to a download so they work
/// offline.
library;

import 'dart:typed_data';

import 'transcript.dart' show transcriptMaxBytes;

/// Room for the header line of a saved transcript.
const transcriptHeaderBytes = 4096;

/// What a companion file holds. The kind decides its name and size cap.
enum CompanionKind {
  /// The `podcast:chapters` JSON file (S8).
  chapters('chapters.json', 1024 * 1024),

  /// The chosen transcript (S14): a one-line header that says which file it
  /// is, then the file as received (up to 5 MiB).
  transcript('transcript.bin', transcriptMaxBytes + transcriptHeaderBytes);

  const CompanionKind(this.fileSuffix, this.maxBytes);

  /// Ends the file name: `<episode hash>.<fileSuffix>`.
  final String fileSuffix;

  /// Larger content is neither fetched, saved nor read.
  final int maxBytes;
}

/// Where the companion files of downloaded episodes are kept.
///
/// A companion belongs to a DOWNLOADED episode: it exists only while the
/// episode's download does, and goes with it whenever the download is
/// removed (by the user, by unsubscribing, by the automatic rules). It is
/// never part of the audio file: its size is not counted in the download's.
/// Keys are the normalized feed URL and the GUID, like downloads.
abstract interface class EpisodeCompanionStore {
  /// The saved file, or null when there is none, the episode is not
  /// downloaded, or the file is unreadable or over [CompanionKind.maxBytes].
  Future<Uint8List?> readCompanion(
    Uri feedUrl,
    String guid,
    CompanionKind kind,
  );

  /// Saves [bytes] for a downloaded episode, replacing an earlier file.
  /// Returns false, saving nothing, when the episode is not downloaded (any
  /// other state, or no download), [bytes] is empty or over
  /// [CompanionKind.maxBytes], or the disk refuses.
  Future<bool> saveCompanion(
    Uri feedUrl,
    String guid,
    CompanionKind kind,
    List<int> bytes,
  );

  /// Deletes the companion file of [kind] of the episode, whatever the state
  /// of its download. Nothing if there is none; never follows a link.
  Future<void> deleteCompanion(Uri feedUrl, String guid, CompanionKind kind);
}
