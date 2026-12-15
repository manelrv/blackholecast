/// Automatic transcription of new episodes (D35, S7 and S12 of
/// `odd/tasks/auto-transcription.md`): the device-local general setting, and
/// the queue that downloads the audio of the new episodes of the chosen
/// podcasts, transcribes them one at a time and deletes the audio it
/// downloaded. Only the Mac runs it (`PlatformServices.autoTranscription`).
///
/// Pure Dart: the implementation is `data/transcription/auto_transcription_queue.dart`.
library;

import 'podcast.dart';
import 'podcast_repository.dart' show normalizeFeedUrl;

/// The general setting: on from [enabledAt], off when null. Device only,
/// never synced (S12, S13).
class AutoTranscriptionSetting {
  const AutoTranscriptionSetting({this.enabledAt});

  /// When the user turned it on (UTC). Only episodes published after this
  /// moment are transcribed, so turning it on never queues the back catalog.
  final DateTime? enabledAt;

  bool get enabled => enabledAt != null;

  @override
  bool operator ==(Object other) =>
      other is AutoTranscriptionSetting && other.enabledAt == enabledAt;

  @override
  int get hashCode => enabledAt.hashCode;
}

/// Where the general setting is kept.
abstract interface class AutoTranscriptionPreferences {
  /// The setting now, then every change.
  Stream<AutoTranscriptionSetting> watch();

  /// Turns it on (stamping [AutoTranscriptionSetting.enabledAt] with the
  /// current time; nothing changes when it is already on) or off.
  Future<void> setEnabled(bool enabled);
}

/// An episode waiting for, or in, automatic transcription.
class AutoTranscriptionItem {
  const AutoTranscriptionItem(this.podcast, this.episode);

  final Podcast podcast;
  final Episode episode;

  @override
  bool operator ==(Object other) =>
      other is AutoTranscriptionItem &&
      normalizeFeedUrl(other.podcast.feedUrl) ==
          normalizeFeedUrl(podcast.feedUrl) &&
      other.episode.guid == episode.guid;

  @override
  int get hashCode =>
      Object.hash(normalizeFeedUrl(podcast.feedUrl), episode.guid);
}

/// Why an active queue is not working.
enum AutoTranscriptionPauseReason {
  /// The transcripts of this account sync only while signed in.
  notSignedIn,

  /// The server's transcript quota is full: a new transcript could not be
  /// shared. Resumes when it is cleared.
  quotaFull,

  /// Something is waiting to be transcribed (the general setting is on or a
  /// podcast is on Always) but the default model is not ready.
  modelNotReady,

  /// The battery is low (D50: under 20 % and not charging, or Low Power
  /// Mode; macOS only). Nothing new starts; it resumes when it clears. A job
  /// already running finishes.
  lowBattery,
}

sealed class AutoTranscriptionState {
  const AutoTranscriptionState();
}

/// Nothing to do, not wanted (platform, setting), or waiting for a manual
/// transcription to end.
class AutoTranscriptionIdle extends AutoTranscriptionState {
  const AutoTranscriptionIdle();

  @override
  bool operator ==(Object other) => other is AutoTranscriptionIdle;

  @override
  int get hashCode => (AutoTranscriptionIdle).hashCode;
}

class AutoTranscriptionPaused extends AutoTranscriptionState {
  const AutoTranscriptionPaused(this.reason);

  final AutoTranscriptionPauseReason reason;

  @override
  bool operator ==(Object other) =>
      other is AutoTranscriptionPaused && other.reason == reason;

  @override
  int get hashCode => Object.hash(AutoTranscriptionPaused, reason);
}

/// Downloading or transcribing [episode], number [position] of [length] in
/// this run (the length grows when new episodes arrive meanwhile).
class AutoTranscriptionWorking extends AutoTranscriptionState {
  const AutoTranscriptionWorking({
    required this.episode,
    required this.position,
    required this.length,
  });

  final AutoTranscriptionItem episode;
  final int position;
  final int length;

  @override
  bool operator ==(Object other) =>
      other is AutoTranscriptionWorking &&
      other.episode == episode &&
      other.position == position &&
      other.length == length;

  @override
  int get hashCode => Object.hash(episode, position, length);
}

/// The automatic transcription queue of this device.
///
/// Wanted only when the platform has it and the general setting is on or a
/// podcast is on Always (S14: Always rules over the general setting). Wanted
/// without a ready default model: [AutoTranscriptionPaused] with
/// [AutoTranscriptionPauseReason.modelNotReady], no pending. Active: paused
/// when signed out, when the transcript quota is full or while the battery is
/// low (D50; new jobs only, a running one finishes). Not wanted: idle, no
/// pending.
/// Never preempts a manual transcription: it waits for it.
abstract interface class AutoTranscriptionQueue {
  AutoTranscriptionState get state;

  /// [state] on listen, then every change.
  Stream<AutoTranscriptionState> watch();

  /// The episodes waiting, in the order they will be done (newest first),
  /// including the one being worked on. Empty when inactive.
  List<AutoTranscriptionItem> get pending;

  /// [pending] on listen, then every change.
  Stream<List<AutoTranscriptionItem>> watchPending();

  /// Stops the work: a running job is cancelled and the audio that was
  /// downloaded only for it is deleted.
  Future<void> dispose();
}
