import 'dart:async';

import 'package:blackholecast/domain/auto_transcription.dart';
import 'package:blackholecast/domain/generated_transcript_sync.dart';
import 'package:blackholecast/domain/podcast_repository.dart';

/// In-memory [AutoTranscriptionPreferences]: [enabledAt] null is off.
class FakeAutoTranscriptionPreferences implements AutoTranscriptionPreferences {
  FakeAutoTranscriptionPreferences([this._enabledAt]);

  DateTime? _enabledAt;
  final _changes = StreamController<void>.broadcast();
  final setEnabledCalls = <bool>[];
  DateTime Function() clock = DateTime.now;

  void set(DateTime? enabledAt) {
    _enabledAt = enabledAt;
    _changes.add(null);
  }

  @override
  Stream<AutoTranscriptionSetting> watch() async* {
    yield AutoTranscriptionSetting(enabledAt: _enabledAt);
    await for (final _ in _changes.stream) {
      yield AutoTranscriptionSetting(enabledAt: _enabledAt);
    }
  }

  @override
  Future<void> setEnabled(bool enabled) async {
    setEnabledCalls.add(enabled);
    set(enabled ? clock() : null);
  }
}

/// In-memory [GeneratedTranscriptSyncState]: the episodes with a generated
/// transcript ([generated]) and the quota flag ([setQuotaFull]).
class FakeGeneratedTranscriptSyncState implements GeneratedTranscriptSyncState {
  final generated = <(Uri, String)>{};
  var _quotaFull = false;
  final _quota = StreamController<bool>.broadcast();

  void add(Uri feedUrl, String guid) =>
      generated.add((normalizeFeedUrl(feedUrl), guid));

  void setQuotaFull(bool value) {
    _quotaFull = value;
    _quota.add(value);
  }

  @override
  Stream<bool> watchQuotaFull() async* {
    yield _quotaFull;
    yield* _quota.stream;
  }

  @override
  Future<GeneratedTranscriptSyncInfo?> info(Uri feedUrl, String guid) async =>
      generated.contains((normalizeFeedUrl(feedUrl), guid))
      ? const GeneratedTranscriptSyncInfo(
          originDeviceId: 'this',
          fromOtherDevice: false,
          downloaded: true,
        )
      : null;
}
