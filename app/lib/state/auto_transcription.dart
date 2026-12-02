import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/transcription/auto_transcription_preferences.dart';
import '../data/transcription/auto_transcription_queue.dart';
import '../domain/auto_transcription.dart';
import 'providers.dart';
import 'transcribe_requests.dart';

/// Where the device-local general setting is kept. Tests override it.
final autoTranscriptionPreferencesProvider =
    Provider<AutoTranscriptionPreferences>(
      (ref) =>
          SettingsAutoTranscriptionPreferences(ref.watch(databaseProvider)),
    );

/// The general setting (off until the user turns it on).
final autoTranscriptionSettingProvider =
    StreamProvider<AutoTranscriptionSetting>(
      (ref) => ref.watch(autoTranscriptionPreferencesProvider).watch(),
    );

/// The automatic transcription queue of this device (D35, S7, S12). Inert
/// unless `PlatformServices.autoTranscription` is true. It runs for as long
/// as this provider is read, so whatever shows the queue (or the app shell)
/// must keep it alive. Tests override it.
final autoTranscriptionQueueProvider = Provider<AutoTranscriptionQueue>((ref) {
  // A "transcribe when downloaded" request of the user goes before the queue.
  final manual = StreamController<bool>.broadcast();
  var requested = false;
  ref.listen(pendingTranscriptionsProvider, (_, pending) {
    requested = pending.isNotEmpty;
    manual.add(requested);
  }, fireImmediately: true);
  Stream<bool> manualRequested() async* {
    yield requested;
    yield* manual.stream;
  }

  final queue = EngineAutoTranscriptionQueue(
    platformEnabled: ref.watch(platformServicesProvider).autoTranscription,
    preferences: ref.watch(autoTranscriptionPreferencesProvider),
    account: ref.watch(accountRepositoryProvider).watch(),
    transcripts: ref.watch(generatedTranscriptsProvider),
    podcasts: ref.watch(podcastRepositoryProvider),
    podcastSettings: ref.watch(podcastPlaybackSettingsRepositoryProvider),
    downloads: ref.watch(downloadManagerProvider),
    jobs: ref.watch(transcriptionJobsProvider),
    models: ref.watch(transcriptionModelManagerProvider),
    modelPreferences: ref.watch(transcriptionModelPreferencesProvider),
    manualRequested: manualRequested(),
    deviceLanguage: () => ref.read(deviceLanguageProvider),
  );
  ref.onDispose(() {
    unawaited(queue.dispose());
    unawaited(manual.close());
  });
  return queue;
});

/// What the queue is doing now.
final autoTranscriptionStateProvider = StreamProvider<AutoTranscriptionState>(
  (ref) => ref.watch(autoTranscriptionQueueProvider).watch(),
);

/// The episodes waiting in the queue on this device (empty when inactive).
final autoTranscriptionPendingProvider =
    StreamProvider<List<AutoTranscriptionItem>>(
      (ref) => ref.watch(autoTranscriptionQueueProvider).watchPending(),
    );
