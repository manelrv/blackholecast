import 'dart:async';

import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_repository.dart';
import 'package:blackholecast/domain/transcription_jobs.dart';
import 'package:blackholecast/domain/transcription_model.dart';

/// In-memory [TranscriptionJobs] for widget tests: the test sets states with
/// [set] and reads the calls the UI made. [start] answers [startResult] and,
/// when it is `started`, moves the episode to a running state.
class FakeTranscriptionJobs implements TranscriptionJobs {
  final _states = <(Uri, String), TranscriptionJobState>{};
  final _changes = StreamController<(Uri, String)>.broadcast();

  /// Every call to [start]: (feed, guid, model, language).
  final starts = <(Uri, String, TranscriptionModelId, String)>[];
  final cancels = <(Uri, String)>[];
  final dismissals = <(Uri, String)>[];

  TranscriptionStart startResult = TranscriptionStart.started;

  (Uri, String) _key(Uri feedUrl, String guid) =>
      (normalizeFeedUrl(feedUrl), guid);

  void set(Uri feedUrl, String guid, TranscriptionJobState state) {
    final key = _key(feedUrl, guid);
    _states[key] = state;
    _changes.add(key);
  }

  @override
  Stream<TranscriptionJobState> watch(Uri feedUrl, String guid) async* {
    final key = _key(feedUrl, guid);
    yield stateOf(feedUrl, guid);
    await for (final changed in _changes.stream) {
      if (changed == key) yield stateOf(feedUrl, guid);
    }
  }

  @override
  TranscriptionJobState stateOf(Uri feedUrl, String guid) =>
      _states[_key(feedUrl, guid)] ?? const TranscriptionJobState.idle();

  @override
  ({Uri feedUrl, String guid})? get active {
    for (final entry in _states.entries) {
      if (entry.value.isActive) {
        return (feedUrl: entry.key.$1, guid: entry.key.$2);
      }
    }
    return null;
  }

  @override
  Future<TranscriptionStart> start(
    Uri feedUrl,
    Episode episode, {
    required TranscriptionModelId modelId,
    required String language,
  }) async {
    starts.add((feedUrl, episode.guid, modelId, language));
    if (startResult == TranscriptionStart.started) {
      set(
        feedUrl,
        episode.guid,
        const TranscriptionJobState.running(
          progress: 0,
          chunk: 0,
          chunkCount: 0,
        ),
      );
    }
    return startResult;
  }

  @override
  Future<void> cancel(Uri feedUrl, String guid) async {
    cancels.add((feedUrl, guid));
    if (stateOf(feedUrl, guid).isActive) {
      set(feedUrl, guid, const TranscriptionJobState.idle());
    }
  }

  @override
  void dismiss(Uri feedUrl, String guid) {
    dismissals.add((feedUrl, guid));
    set(feedUrl, guid, const TranscriptionJobState.idle());
  }
}
