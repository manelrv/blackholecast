import 'dart:async';

import '../../domain/account_repository.dart';
import '../../domain/auto_transcription.dart';
import '../../domain/download.dart';
import '../../domain/download_manager.dart';
import '../../domain/generated_transcript_sync.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_playback_settings.dart';
import '../../domain/podcast_repository.dart';
import '../../domain/transcription_jobs.dart';
import '../../domain/transcription_model.dart';

/// [AutoTranscriptionQueue] over the download manager and the transcription
/// job runner.
///
/// Everything it needs is recomputed whenever an input changes (the setting,
/// the account, the quota, the subscriptions, the per-podcast choices, the
/// model, a manual request); one episode at a time is then taken from the
/// head of the pending list. Per episode: the audio is downloaded if it is
/// not (marked temporary in the download manager, which forgets the mark when
/// the user asks for the same download), the job runs with the podcast
/// language rule, and afterwards the audio is deleted only if it is still
/// marked temporary. An episode that fails, or has no usable language, is not
/// tried again until the app restarts.
class EngineAutoTranscriptionQueue implements AutoTranscriptionQueue {
  /// [platformEnabled] is `PlatformServices.autoTranscription`; when false
  /// nothing is listened to and the queue stays idle and empty.
  /// [lowBattery] is whether the battery is low (D50).
  /// [manualRequested] says whether the user has a transcription waiting for
  /// its download (that one goes first, like a running manual job).
  EngineAutoTranscriptionQueue({
    required bool platformEnabled,
    required AutoTranscriptionPreferences preferences,
    required Stream<AccountState> account,
    required this._transcripts,
    required PodcastRepository podcasts,
    required PodcastPlaybackSettingsRepository podcastSettings,
    required this._downloads,
    required this._jobs,
    required this._models,
    required TranscriptionModelPreferences modelPreferences,
    required Stream<bool> manualRequested,
    required Stream<bool> lowBattery,
    required this._deviceLanguage,
    required this._settingsStamp,
  }) : _podcastSettingsRepository = podcastSettings {
    if (!platformEnabled) return;
    _subs.addAll([
      preferences.watch().listen((s) {
        _setting = s;
        _poke();
      }),
      account.listen((a) {
        _account = a;
        _poke();
      }),
      _transcripts.watchQuotaFull().listen((full) {
        _quotaFull = full;
        _poke();
      }),
      podcasts.watchSubscriptions().listen((list) {
        _podcasts = list;
        _syncPodcastSettings(list);
        _poke();
      }),
      _models.watch().listen((_) => _poke()),
      modelPreferences.watchDefault().listen((id) {
        _defaultModel = id;
        _poke();
      }),
      manualRequested.listen((requested) {
        _manual = requested;
        _poke();
      }),
      lowBattery.listen((low) {
        _lowBattery = low;
        _poke();
      }),
    ]);
    _poke();
  }

  final GeneratedTranscriptSyncState _transcripts;
  final PodcastPlaybackSettingsRepository _podcastSettingsRepository;
  final DownloadManager _downloads;
  final TranscriptionJobs _jobs;
  final ModelManager _models;
  final String Function() _deviceLanguage;

  /// When the settings of the podcast with this normalized feed URL last
  /// changed (their sync stamp); null when it has none. For a podcast on
  /// Always, it is the earliest moment the choice can have been made.
  final Stream<DateTime?> Function(Uri feedUrl) _settingsStamp;

  final _subs = <StreamSubscription<Object?>>[];
  final _settingSubs = <Uri, StreamSubscription<PodcastPlaybackSettings>>{};
  final _settings = <Uri, PodcastPlaybackSettings>{};
  final _stampSubs = <Uri, StreamSubscription<DateTime?>>{};
  final _stamps = <Uri, DateTime>{};

  var _setting = const AutoTranscriptionSetting();
  AccountState? _account;
  var _quotaFull = false;
  var _podcasts = const <Podcast>[];
  var _defaultModel = TranscriptionModelId.standard;
  var _manual = false;
  var _lowBattery = false;

  AutoTranscriptionState _state = const AutoTranscriptionIdle();
  List<AutoTranscriptionItem> _pending = const [];
  final _stateChanges = StreamController<AutoTranscriptionState>.broadcast();
  final _pendingChanges =
      StreamController<List<AutoTranscriptionItem>>.broadcast();

  var _disposed = false;
  var _dirty = false;
  var _recomputing = false;

  /// Episodes done, failed or skipped in this session (normalized feed URL,
  /// GUID): never taken again.
  final _handled = <(Uri, String)>{};

  AutoTranscriptionItem? _current;
  Future<void>? _work;
  var _batchDone = 0;
  var _abort = Completer<void>();
  StreamSubscription<TranscriptionJobState>? _activeWatch;

  @override
  AutoTranscriptionState get state => _state;

  @override
  List<AutoTranscriptionItem> get pending => _pending;

  @override
  Stream<AutoTranscriptionState> watch() async* {
    yield _state;
    yield* _stateChanges.stream;
  }

  @override
  Stream<List<AutoTranscriptionItem>> watchPending() async* {
    yield _pending;
    yield* _pendingChanges.stream;
  }

  void _setState(AutoTranscriptionState next) {
    if (next == _state) return;
    _state = next;
    if (!_stateChanges.isClosed) _stateChanges.add(next);
  }

  void _setPending(List<AutoTranscriptionItem> next) {
    if (_sameItems(next, _pending)) return;
    _pending = List.unmodifiable(next);
    if (!_pendingChanges.isClosed) _pendingChanges.add(_pending);
  }

  static bool _sameItems(
    List<AutoTranscriptionItem> a,
    List<AutoTranscriptionItem> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _syncPodcastSettings(List<Podcast> list) {
    final keys = {for (final p in list) normalizeFeedUrl(p.feedUrl)};
    for (final gone
        in _settingSubs.keys.where((k) => !keys.contains(k)).toList()) {
      unawaited(_settingSubs.remove(gone)!.cancel());
      _settings.remove(gone);
      unawaited(_stampSubs.remove(gone)?.cancel());
      _stamps.remove(gone);
    }
    for (final key in keys) {
      _settingSubs[key] ??= _podcastSettingsRepository.watch(key).listen((s) {
        _settings[key] = s;
        _poke();
      });
      _stampSubs[key] ??= _settingsStamp(key).listen((at) {
        if (at == null) {
          _stamps.remove(key);
        } else {
          _stamps[key] = at;
        }
        _poke();
      });
    }
  }

  void _poke() {
    if (_disposed) return;
    _dirty = true;
    if (!_recomputing) unawaited(_recomputeLoop());
  }

  Future<void> _recomputeLoop() async {
    _recomputing = true;
    try {
      while (_dirty && !_disposed) {
        _dirty = false;
        try {
          await _recompute();
        } catch (_) {
          // A failing input read is retried on the next change.
        }
      }
    } finally {
      _recomputing = false;
    }
  }

  /// Something is to be transcribed: the general setting is on, or a podcast
  /// is on Always (which rules over the general setting, S14).
  bool get _wanted =>
      _setting.enabled ||
      _settings.values.any((s) => s.autoTranscribe == AutoTranscribe.always);

  bool get _modelReady =>
      _models.status(_defaultModel).phase == ModelPhase.ready;

  Future<void> _recompute() async {
    if (!_wanted || !_modelReady) {
      if (_current != null && !_abort.isCompleted) _abort.complete();
      _setPending(const []);
      if (_current == null) {
        _setState(
          _wanted
              ? const AutoTranscriptionPaused(
                  AutoTranscriptionPauseReason.modelNotReady,
                )
              : const AutoTranscriptionIdle(),
        );
      }
      return;
    }
    final pending = await _computePending();
    if (_disposed) return;
    _setPending(pending);
    if (_current != null) {
      _publishWorking();
      return;
    }
    if (pending.isEmpty) {
      _batchDone = 0;
      _setState(const AutoTranscriptionIdle());
      return;
    }
    if (_account is! SignedIn) {
      _setState(
        const AutoTranscriptionPaused(AutoTranscriptionPauseReason.notSignedIn),
      );
      return;
    }
    if (_quotaFull) {
      _setState(
        const AutoTranscriptionPaused(AutoTranscriptionPauseReason.quotaFull),
      );
      return;
    }
    if (_lowBattery) {
      // D50: no new job while the battery is low. A running one finished
      // above (`_current != null` returns early); a manual one is not ours.
      _setState(
        const AutoTranscriptionPaused(AutoTranscriptionPauseReason.lowBattery),
      );
      return;
    }
    final active = _jobs.active;
    if (_manual || active != null) {
      // Never preempt a manual transcription: wait for it.
      _setState(const AutoTranscriptionIdle());
      if (active != null) _wakeWhenInactive(active);
      return;
    }
    _begin(pending.first);
  }

  void _wakeWhenInactive(({Uri feedUrl, String guid}) job) {
    if (_activeWatch != null) return;
    _activeWatch = _jobs.watch(job.feedUrl, job.guid).listen((state) {
      if (state.isActive) return;
      final sub = _activeWatch;
      _activeWatch = null;
      unawaited(sub?.cancel());
      _poke();
    });
  }

  Future<List<AutoTranscriptionItem>> _computePending() async {
    final general = _setting.enabledAt;
    final found = <AutoTranscriptionItem>[];
    for (final podcast in _podcasts) {
      final feed = normalizeFeedUrl(podcast.feedUrl);
      final settings = _settings[feed];
      if (settings == null) continue;
      // Always and never are the podcast's own choice; no choice follows the
      // general setting. Always counts only what was published after the
      // later of the general setting's start and the podcast's own setting
      // change, so choosing it does not queue the back catalogue.
      final DateTime? since;
      switch (settings.autoTranscribe) {
        case AutoTranscribe.never:
          continue;
        case AutoTranscribe.always:
          final own = _stamps[feed];
          since = general == null
              ? own
              : (own != null && own.isAfter(general) ? own : general);
        case null:
          since = general;
      }
      if (since == null) continue;
      for (final episode in podcast.episodes) {
        final published = episode.publishedAt;
        if (published == null || !published.isAfter(since)) continue;
        if (episode.transcripts.isNotEmpty) continue;
        if (_handled.contains((feed, episode.guid))) continue;
        if (await _transcripts.info(podcast.feedUrl, episode.guid) != null) {
          continue;
        }
        found.add(AutoTranscriptionItem(podcast, episode));
      }
    }
    // Newest first; a stable sort keeps the subscription order for ties.
    final indexed = found.indexed.toList()
      ..sort((a, b) {
        final byDate = b.$2.episode.publishedAt!.compareTo(
          a.$2.episode.publishedAt!,
        );
        return byDate != 0 ? byDate : a.$1.compareTo(b.$1);
      });
    return [for (final e in indexed) e.$2];
  }

  void _publishWorking() {
    final item = _current!;
    _setState(
      AutoTranscriptionWorking(
        episode: item,
        position: _batchDone + 1,
        length: _batchDone + (_pending.isEmpty ? 1 : _pending.length),
      ),
    );
  }

  void _begin(AutoTranscriptionItem item) {
    _current = item;
    _abort = Completer<void>();
    _publishWorking();
    _work = _process(item).whenComplete(() {
      _handled.add((normalizeFeedUrl(item.podcast.feedUrl), item.episode.guid));
      _current = null;
      _batchDone++;
      _poke();
    });
  }

  /// [future]'s value, or null once the work is aborted.
  Future<T?> _unlessAborted<T>(Future<T> future) =>
      Future.any<T?>([future, _abort.future.then((_) => null)]);

  Future<void> _process(AutoTranscriptionItem item) async {
    final feed = item.podcast.feedUrl;
    final guid = item.episode.guid;
    var started = false;
    try {
      final language = whisperLanguageFor(
        feedLanguage: item.podcast.language,
        appLocale: _deviceLanguage(),
      );
      if (language == null) return;
      final existing = await _downloads.get(feed, guid);
      if (existing?.status != DownloadStatus.downloaded) {
        await _downloads.enqueue(item.podcast, item.episode, temporary: true);
        if (await _unlessAborted(_awaitDownload(feed, guid)) != true) return;
      }
      final model = _defaultModel;
      while (!_abort.isCompleted) {
        final result = await _jobs.start(
          feed,
          item.episode,
          modelId: model,
          language: language,
        );
        if (result == TranscriptionStart.started) {
          started = true;
          await _unlessAborted(_awaitJobEnd(feed, guid));
          return;
        }
        if (result == TranscriptionStart.alreadyRunning) {
          // The user started this episode meanwhile: it is theirs, so the
          // audio stays.
          await _downloads.enqueue(item.podcast, item.episode);
          return;
        }
        final other = _jobs.active;
        if (result != TranscriptionStart.busy || other == null) return;
        await _unlessAborted(_awaitJobInactive(other));
      }
    } catch (_) {
      // Handled below: the audio goes and the episode is not retried.
    } finally {
      if (started && _jobs.stateOf(feed, guid).isActive) {
        await _jobs.cancel(feed, guid);
      }
      try {
        await _downloads.deleteTemporary(feed, guid);
      } catch (_) {
        // The download manager reconciles leftovers at the next start.
      }
      if (started) _jobs.dismiss(feed, guid);
    }
  }

  /// True when the download is complete; false when it failed or is gone.
  Future<bool> _awaitDownload(Uri feed, String guid) async {
    final key = normalizeFeedUrl(feed);
    final done = Completer<bool>();
    final sub = _downloads.watchAll().listen((all) {
      EpisodeDownload? download;
      for (final d in all) {
        if (normalizeFeedUrl(d.feedUrl) == key && d.guid == guid) download = d;
      }
      if (done.isCompleted) return;
      if (download == null || download.status == DownloadStatus.failed) {
        done.complete(false);
      } else if (download.status == DownloadStatus.downloaded) {
        done.complete(true);
      }
    });
    try {
      return await done.future;
    } finally {
      await sub.cancel();
    }
  }

  Future<void> _awaitJobEnd(Uri feed, String guid) async {
    var seenActive = false;
    final done = Completer<void>();
    final sub = _jobs.watch(feed, guid).listen((state) {
      if (state.isActive) {
        seenActive = true;
      } else if (seenActive ||
          state.phase == TranscriptionJobPhase.done ||
          state.phase == TranscriptionJobPhase.failed) {
        if (!done.isCompleted) done.complete();
      }
    });
    try {
      await done.future;
    } finally {
      await sub.cancel();
    }
  }

  Future<void> _awaitJobInactive(({Uri feedUrl, String guid}) job) async {
    final done = Completer<void>();
    final sub = _jobs.watch(job.feedUrl, job.guid).listen((state) {
      if (!state.isActive && !done.isCompleted) done.complete();
    });
    try {
      await done.future;
    } finally {
      await sub.cancel();
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    if (!_abort.isCompleted) _abort.complete();
    // Not awaited: cancelling a generator-based stream that is waiting for
    // its next event only completes at that event.
    for (final sub in [
      ..._subs,
      ..._settingSubs.values,
      ..._stampSubs.values,
      ?_activeWatch,
    ]) {
      unawaited(sub.cancel());
    }
    await _work;
    await _stateChanges.close();
    await _pendingChanges.close();
  }
}
