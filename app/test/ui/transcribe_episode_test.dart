import 'dart:async';

import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/network_status.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/domain/transcription_jobs.dart';
import 'package:blackholecast/domain/transcription_model.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/l10n/generated/app_localizations_es.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/episode/transcribe_episode.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/player/transcript_card.dart';
import 'package:blackholecast/ui/player/transcript_generate_panel.dart';
import 'package:blackholecast/ui/player/transcript_sheet.dart';
import 'package:blackholecast/ui/widgets/format_bytes.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_download_manager.dart';
import '../support/fake_episode_player.dart';
import '../support/fake_episode_transcripts.dart';
import '../support/fake_model_manager.dart';
import '../support/local_file_samples.dart';
import '../support/fake_network_status.dart';
import '../support/fake_playback_settings_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_transcription_jobs.dart';
import '../support/fake_transcription_speed_store.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

Episode episode(String guid, {List<TranscriptRef> transcripts = const []}) =>
    Episode(
      guid: guid,
      title: guid,
      enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
      duration: const Duration(minutes: 60),
      transcripts: transcripts,
    );

Podcast podcast({String? language, List<Episode>? episodes}) => Podcast(
  feedUrl: Uri.parse('https://example.com/alpha.xml'),
  title: 'Alpha',
  language: language,
  episodes: episodes ?? [episode('Pilot'), episode('Other')],
);

EpisodeDownload downloaded(Podcast p, String guid) => EpisodeDownload(
  feedUrl: p.feedUrl,
  guid: guid,
  status: DownloadStatus.downloaded,
  createdAt: DateTime(2026),
);

const running38 = TranscriptionJobState.running(
  progress: 0.38,
  chunk: 3,
  chunkCount: 8,
  remaining: Duration(minutes: 10),
);

class Rig {
  Rig(this.podcast, this.jobs, this.manager, this.player, this.transcripts);
  final Podcast podcast;
  final FakeTranscriptionJobs jobs;
  final FakeModelManager manager;
  final FakeEpisodePlayer player;
  final FakeEpisodeTranscripts transcripts;
  Episode get pilot => podcast.episodes.first;
}

/// Pumps the app on a phone with the first episode of [podcast] playing.
Future<Rig> open(
  WidgetTester tester, {
  Podcast? podcastValue,
  bool isDownloaded = true,
  bool openPlayer = true,
  double width = 599,
  FakeTranscriptionJobs? jobs,
  FakeModelManager? manager,
  FakeEpisodeTranscripts? transcripts,
  FakeNetworkStatus? network,
  FakePlaybackSettingsRepository? settings,
  int? freeSpace,
  bool onDevice = true,
  TargetPlatform? platform,
}) async {
  final p = podcastValue ?? podcast();
  final fakeJobs = jobs ?? FakeTranscriptionJobs();
  final fakeManager = manager ?? FakeModelManager();
  final fakeTranscripts = transcripts ?? FakeEpisodeTranscripts();
  final player = FakeEpisodePlayer();
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 1300);
  addTearDown(tester.view.reset);
  await pumpApp(
    tester,
    FakePodcastRepository([p]),
    player: player,
    jobs: fakeJobs,
    modelManager: fakeManager,
    transcripts: fakeTranscripts,
    network: network,
    settings: settings,
    downloads: FakeDownloadManager([if (isDownloaded) downloaded(p, 'Pilot')]),
    tab: width >= 840 ? ShellTab.home : ShellTab.library,
    overrides: [
      // iOS has on-device transcription, the test default (Windows) has not.
      platformServicesProvider.overrideWithValue(
        platformServicesFor(
          platform ?? (onDevice ? TargetPlatform.iOS : TargetPlatform.fuchsia),
        ),
      ),
      transcriptionFreeSpaceProvider.overrideWith((ref) async => freeSpace),
    ],
  );
  player.emit(
    PlaybackState(
      podcast: p,
      episode: p.episodes.first,
      playing: true,
      position: const Duration(minutes: 5),
      duration: const Duration(minutes: 60),
    ),
  );
  await tester.pumpAndSettle();
  if (openPlayer && width < 840) {
    await tester.tap(find.byType(MiniPlayer));
    await tester.pumpAndSettle();
  }
  return Rig(p, fakeJobs, fakeManager, player, fakeTranscripts);
}

Finder key(String k) => find.byKey(ValueKey(k));
Finder get generateCard => key('transcript-generate-card');
Finder get needsDownloadCard => key('transcript-needs-download-card');
Finder get runningCard => key('transcript-running-card');
Finder get plainCard => key('transcript-card');
Finder get sheet => find.byType(TranscriptSheet);

Finder inSheet(String text) =>
    find.descendant(of: sheet, matching: find.text(text));

/// Opens the sheet from the generate card.
Future<void> openSheet(WidgetTester tester) async {
  await tester.tap(
    generateCard.evaluate().isNotEmpty
        ? generateCard
        : runningCard.evaluate().isNotEmpty
        ? runningCard
        : plainCard,
  );
  await tester.pumpAndSettle();
}

String size(TranscriptionModelId id) =>
    formatBytes(transcriptionModel(id).bytes, 'en');

void main() {
  group('My files', () {
    final file = localFileOf(
      'a',
      title: 'Lecture',
      duration: const Duration(minutes: 40),
    );

    /// The app with [file] playing and nothing downloaded.
    Future<Rig> openWithFile(WidgetTester tester) async {
      final rig = await open(tester, isDownloaded: false, openPlayer: false);
      rig.player.emit(
        PlaybackState(
          podcast: file.podcast,
          episode: file.episode,
          playing: true,
          duration: file.duration,
        ),
      );
      await tester.pumpAndSettle();
      return rig;
    }

    testWidgets('the player offers "Transcribe" for a file with no download, '
        'and it opens the sheet', (tester) async {
      await openWithFile(tester);
      await tester.tap(find.byType(MiniPlayer));
      await tester.pumpAndSettle();
      expect(generateCard, findsOneWidget);
      expect(needsDownloadCard, findsNothing);
      await tester.tap(generateCard);
      await tester.pumpAndSettle();
      expect(sheet, findsOneWidget);
    });

    testWidgets('the Transcribe action of a menu opens the sheet without '
        'asking to download', (tester) async {
      await openWithFile(tester);
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .push<void>(
            MaterialPageRoute(
              builder: (_) => Scaffold(
                body: Consumer(
                  builder: (context, ref, _) => TextButton(
                    key: const ValueKey('run-transcribe'),
                    onPressed: () => unawaited(
                      transcribeEpisode(
                        context,
                        ref,
                        file.podcast,
                        file.episode,
                      ),
                    ),
                    child: const Text('go'),
                  ),
                ),
              ),
            ),
          );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('run-transcribe')));
      await tester.pumpAndSettle();
      expect(sheet, findsOneWidget);
      expect(find.text(l10n.transcribeDownloadConfirm), findsNothing);
    });
  });

  group('player card', () {
    testWidgets('downloaded, no transcript: "Transcribe this episode" card '
        'opens the sheet', (tester) async {
      await open(tester);
      expect(generateCard, findsOneWidget);
      expect(
        find.descendant(
          of: generateCard,
          matching: find.text(l10n.transcribeAction),
        ),
        findsOneWidget,
      );
      expect(plainCard, findsNothing);
      expect(needsDownloadCard, findsNothing);
      await tester.tap(generateCard);
      await tester.pumpAndSettle();
      expect(sheet, findsOneWidget);
    });

    testWidgets('not downloaded: a muted card that is not actionable', (
      tester,
    ) async {
      await open(tester, isDownloaded: false);
      expect(needsDownloadCard, findsOneWidget);
      expect(
        find.descendant(
          of: needsDownloadCard,
          matching: find.text(l10n.transcribeNeedsDownload),
        ),
        findsOneWidget,
      );
      expect(generateCard, findsNothing);
      expect(
        find.descendant(of: needsDownloadCard, matching: find.byType(InkWell)),
        findsNothing,
      );
      await tester.tap(needsDownloadCard);
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
    });

    testWidgets('a feed transcript wins: the normal card, nothing to '
        'generate', (tester) async {
      final ref = TranscriptRef(
        url: Uri.parse('https://example.com/t.vtt'),
        mimeType: 'text/vtt',
      );
      await open(
        tester,
        podcastValue: podcast(
          episodes: [
            episode('Pilot', transcripts: [ref]),
          ],
        ),
        isDownloaded: false,
      );
      expect(plainCard, findsOneWidget);
      expect(generateCard, findsNothing);
      expect(needsDownloadCard, findsNothing);
    });

    testWidgets('a job running: the card shows progress, its border draws '
        'it, and it opens the sheet', (tester) async {
      final jobs = FakeTranscriptionJobs();
      final p = podcast();
      jobs.set(p.feedUrl, 'Pilot', running38);
      await open(tester, podcastValue: p, jobs: jobs);
      expect(runningCard, findsOneWidget);
      expect(
        find.descendant(
          of: runningCard,
          matching: find.text(l10n.transcribeRunning(38)),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: runningCard,
          matching: find.text(l10n.transcribeRemaining(10)),
        ),
        findsOneWidget,
      );
      final border = tester.widget<TranscriptCardBorder>(
        find.descendant(
          of: runningCard,
          matching: find.byType(TranscriptCardBorder),
        ),
      );
      expect(border.progress, closeTo(0.38, 1e-9));
      expect(border.paused, isFalse);
      await tester.tap(runningCard);
      await tester.pumpAndSettle();
      expect(sheet, findsOneWidget);
    });

    testWidgets('paused for heat: the card says so and keeps the progress', (
      tester,
    ) async {
      final jobs = FakeTranscriptionJobs();
      final p = podcast();
      jobs.set(
        p.feedUrl,
        'Pilot',
        const TranscriptionJobState.pausedHot(
          progress: 0.52,
          chunk: 4,
          chunkCount: 8,
        ),
      );
      await open(tester, podcastValue: p, jobs: jobs);
      expect(runningCard, findsOneWidget);
      expect(
        find.descendant(
          of: runningCard,
          matching: find.text(l10n.transcribePausedHotCard(52)),
        ),
        findsOneWidget,
      );
      final border = tester.widget<TranscriptCardBorder>(
        find.descendant(
          of: runningCard,
          matching: find.byType(TranscriptCardBorder),
        ),
      );
      expect(border.progress, closeTo(0.52, 1e-9));
      expect(border.paused, isTrue);
    });

    testWidgets('paused in the background: the card says it continues when '
        'you come back, with the muted ring', (tester) async {
      final jobs = FakeTranscriptionJobs();
      final p = podcast();
      jobs.set(
        p.feedUrl,
        'Pilot',
        const TranscriptionJobState.pausedBackground(
          progress: 0.52,
          chunk: 4,
          chunkCount: 8,
        ),
      );
      await open(tester, podcastValue: p, jobs: jobs);
      expect(
        find.descendant(
          of: runningCard,
          matching: find.text(l10n.transcribePausedBackgroundCard(52)),
        ),
        findsOneWidget,
      );
      final border = tester.widget<TranscriptCardBorder>(
        find.descendant(
          of: runningCard,
          matching: find.byType(TranscriptCardBorder),
        ),
      );
      expect(border.progress, closeTo(0.52, 1e-9));
      expect(border.paused, isTrue);
    });

    testWidgets('the card follows the job: running, then done is the normal '
        'transcript card', (tester) async {
      final jobs = FakeTranscriptionJobs();
      final transcripts = FakeEpisodeTranscripts();
      final p = podcast();
      jobs.set(p.feedUrl, 'Pilot', running38);
      await open(tester, podcastValue: p, jobs: jobs, transcripts: transcripts);
      expect(runningCard, findsOneWidget);
      transcripts.generated['Pilot'] = [
        const TranscriptSegment(start: Duration.zero, text: 'Hola'),
      ];
      jobs.set(p.feedUrl, 'Pilot', const TranscriptionJobState.done());
      await tester.pumpAndSettle();
      expect(runningCard, findsNothing);
      expect(generateCard, findsNothing);
      expect(plainCard, findsOneWidget);
    });

    testWidgets('an episode with a generated transcript already saved: the '
        'normal card', (tester) async {
      final transcripts = FakeEpisodeTranscripts()
        ..generated['Pilot'] = [
          const TranscriptSegment(start: Duration.zero, text: 'Hola'),
        ];
      await open(tester, transcripts: transcripts);
      expect(plainCard, findsOneWidget);
      expect(generateCard, findsNothing);
    });
  });

  group('sheet: model choice and download', () {
    testWidgets('no model: choose, download, then the job starts', (
      tester,
    ) async {
      final rig = await open(tester, freeSpace: 14200000000);
      await openSheet(tester);
      expect(inSheet(l10n.transcribeAction), findsOneWidget);
      expect(inSheet(l10n.transcribeAudioStays), findsOneWidget);
      // Both sizes with their sizes from the catalogue.
      expect(
        find.textContaining(size(TranscriptionModelId.standard)),
        findsWidgets,
      );
      expect(
        find.textContaining(size(TranscriptionModelId.best)),
        findsWidgets,
      );
      // Wi-Fi notice (the setting is off by default) and the free space.
      expect(
        find.textContaining(l10n.transcribeNetworkWifiOnlyConnected),
        findsOneWidget,
      );
      expect(
        find.textContaining(l10n.transcribeFreeSpace('14.2 GB')),
        findsOneWidget,
      );
      // Standard is the default and recommended (the podcast has no language).
      expect(
        find.text(
          l10n.transcribeDownloadAndStart(size(TranscriptionModelId.standard)),
        ),
        findsOneWidget,
      );
      await tester.tap(key('transcribe-start'));
      await tester.pump();
      expect(rig.manager.downloads, [TranscriptionModelId.standard]);
      expect(rig.jobs.starts, isEmpty);

      rig.manager.set(
        TranscriptionModelId.standard,
        const ModelStatus.downloading(received: 95000000, total: 190085487),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('49%'), findsWidgets);
      expect(key('transcribe-cancel-download'), findsOneWidget);
      expect(rig.jobs.starts, isEmpty);

      rig.manager.paths[TranscriptionModelId.standard] = '/m/small.bin';
      rig.manager.set(TranscriptionModelId.standard, const ModelStatus.ready());
      await tester.pumpAndSettle();
      expect(rig.jobs.starts, hasLength(1));
      final start = rig.jobs.starts.single;
      expect(start.$2, 'Pilot');
      expect(start.$3, TranscriptionModelId.standard);
      expect(start.$4, 'en');
      // The sheet now shows the running job.
      expect(inSheet(l10n.transcribeRunningTitle), findsOneWidget);
    });

    testWidgets('"Not now" closes the sheet and downloads nothing', (
      tester,
    ) async {
      final rig = await open(tester);
      await openSheet(tester);
      await tester.tap(key('transcribe-not-now'));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(rig.manager.downloads, isEmpty);
    });

    testWidgets('Catalan podcast: Best quality is chosen and recommended, '
        'the job speaks Catalan', (tester) async {
      final rig = await open(tester, podcastValue: podcast(language: 'ca-ES'));
      await openSheet(tester);
      expect(
        find.textContaining(l10n.transcribeRecommendedCatalan),
        findsOneWidget,
      );
      expect(
        find.text(
          l10n.transcribeDownloadAndStart(size(TranscriptionModelId.best)),
        ),
        findsOneWidget,
      );
      await tester.tap(key('transcribe-start'));
      await tester.pump();
      expect(rig.manager.downloads, [TranscriptionModelId.best]);
      rig.manager.paths[TranscriptionModelId.best] = '/m/large.bin';
      rig.manager.set(TranscriptionModelId.best, const ModelStatus.ready());
      await tester.pumpAndSettle();
      expect(rig.jobs.starts.single.$3, TranscriptionModelId.best);
      expect(rig.jobs.starts.single.$4, 'ca');
    });

    testWidgets('the other model can be chosen', (tester) async {
      final rig = await open(tester);
      await openSheet(tester);
      await tester.tap(key('transcribe-model-best'));
      await tester.pump();
      expect(
        find.text(
          l10n.transcribeDownloadAndStart(size(TranscriptionModelId.best)),
        ),
        findsOneWidget,
      );
      await tester.tap(key('transcribe-start'));
      await tester.pump();
      expect(rig.manager.downloads, [TranscriptionModelId.best]);
    });

    testWidgets('mobile data allowed: the notice says so', (tester) async {
      await open(
        tester,
        settings: FakePlaybackSettingsRepository(
          const PlaybackSettings(allowMobileData: true),
        ),
      );
      await openSheet(tester);
      expect(
        find.textContaining(l10n.transcribeNetworkAnyNetwork),
        findsOneWidget,
      );
    });

    testWidgets('on mobile data with the switch off: the notice warns', (
      tester,
    ) async {
      await open(tester, network: FakeNetworkStatus(NetworkType.mobile));
      await openSheet(tester);
      expect(
        find.textContaining(l10n.transcribeNetworkWifiOnlyOnMobile),
        findsOneWidget,
      );
    });

    testWidgets('a failed download shows its reason and can be retried', (
      tester,
    ) async {
      final manager = FakeModelManager()
        ..set(
          TranscriptionModelId.standard,
          const ModelStatus.absent(
            failure: ModelFailure.insufficientSpace,
            neededBytes: 290085487,
          ),
        );
      final rig = await open(tester, manager: manager);
      await openSheet(tester);
      expect(
        find.text(l10n.modelFailureInsufficientSpace('290.1 MB')),
        findsOneWidget,
      );
      await tester.tap(key('transcribe-start'));
      await tester.pump();
      expect(rig.manager.downloads, [TranscriptionModelId.standard]);
    });

    testWidgets('cancel the download discards the partial file', (
      tester,
    ) async {
      final manager = FakeModelManager()
        ..set(
          TranscriptionModelId.standard,
          const ModelStatus.downloading(received: 1000, total: 190085487),
        );
      final rig = await open(tester, manager: manager);
      await openSheet(tester);
      await tester.tap(key('transcribe-cancel-download'));
      await tester.pump();
      expect(rig.manager.cancels, [TranscriptionModelId.standard]);
    });

    testWidgets('a model already on the device: start directly, or change it', (
      tester,
    ) async {
      final manager = FakeModelManager()
        ..paths[TranscriptionModelId.standard] = '/m/small.bin'
        ..set(TranscriptionModelId.standard, const ModelStatus.ready());
      final rig = await open(tester, manager: manager);
      await openSheet(tester);
      expect(
        find.text(l10n.transcribeStartWith(l10n.modelNameStandard)),
        findsOneWidget,
      );
      expect(key('transcribe-change-model'), findsOneWidget);
      expect(rig.manager.downloads, isEmpty);
      await tester.tap(key('transcribe-start'));
      await tester.pumpAndSettle();
      expect(rig.jobs.starts.single.$3, TranscriptionModelId.standard);
      expect(rig.manager.downloads, isEmpty);
    });

    testWidgets('change model: choose the other one, which is downloaded '
        'first', (tester) async {
      final manager = FakeModelManager()
        ..paths[TranscriptionModelId.standard] = '/m/small.bin'
        ..set(TranscriptionModelId.standard, const ModelStatus.ready());
      final rig = await open(tester, manager: manager);
      await openSheet(tester);
      await tester.tap(key('transcribe-change-model'));
      await tester.pumpAndSettle();
      await tester.tap(key('transcribe-model-best'));
      await tester.pump();
      await tester.tap(key('transcribe-start'));
      await tester.pump();
      expect(rig.manager.downloads, [TranscriptionModelId.best]);
      expect(rig.jobs.starts, isEmpty);
    });

    testWidgets('the start is refused as busy: the sheet says so', (
      tester,
    ) async {
      final manager = FakeModelManager()
        ..paths[TranscriptionModelId.standard] = '/m/small.bin'
        ..set(TranscriptionModelId.standard, const ModelStatus.ready());
      final jobs = FakeTranscriptionJobs()
        ..startResult = TranscriptionStart.busy;
      await open(tester, manager: manager, jobs: jobs);
      await openSheet(tester);
      await tester.tap(key('transcribe-start'));
      await tester.pumpAndSettle();
      expect(inSheet(l10n.transcribeBusyGeneric), findsOneWidget);
    });
  });

  group('sheet: language', () {
    Future<void> pumpPanel(
      WidgetTester tester,
      FakeTranscriptionJobs jobs,
      FakeModelManager manager, {
      String? feedLanguage,
      String? appLocale,
    }) async {
      final p = podcast(language: feedLanguage);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            transcriptionJobsProvider.overrideWithValue(jobs),
            transcriptionModelManagerProvider.overrideWithValue(manager),
            transcriptionSpeedStoreProvider.overrideWithValue(
              FakeTranscriptionSpeedStore(),
            ),
            transcriptionModelPreferencesProvider.overrideWithValue(
              FakeTranscriptionModelPreferences(),
            ),
            networkStatusProvider.overrideWithValue(FakeNetworkStatus()),
            playbackSettingsRepositoryProvider.overrideWithValue(
              FakePlaybackSettingsRepository(),
            ),
            subscriptionsProvider.overrideWith((ref) => Stream.value([p])),
            transcriptionFreeSpaceProvider.overrideWith((ref) async => null),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            home: Scaffold(
              body: GenerateTranscriptPanel(
                podcast: p,
                episode: p.episodes.first,
                appLocale: appLocale,
                onGenerated: () {},
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('neither the feed nor the app locale is a language whisper '
        'knows: a picker, and the choice is what the job speaks', (
      tester,
    ) async {
      final jobs = FakeTranscriptionJobs();
      final manager = FakeModelManager()
        ..paths[TranscriptionModelId.standard] = '/m/small.bin'
        ..set(TranscriptionModelId.standard, const ModelStatus.ready());
      await pumpPanel(tester, jobs, manager, feedLanguage: 'xx');
      expect(key('transcribe-language-picker'), findsOneWidget);
      // Nothing is guessed: no start until a language is picked.
      expect(
        tester.widget<FilledButton>(key('transcribe-start')).onPressed,
        isNull,
      );
      await tester.tap(key('transcribe-language-picker'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Català').last);
      await tester.pumpAndSettle();
      await tester.tap(key('transcribe-start'));
      await tester.pumpAndSettle();
      expect(jobs.starts.single.$4, 'ca');
    });

    testWidgets('a known feed language: no picker', (tester) async {
      final manager = FakeModelManager()
        ..paths[TranscriptionModelId.standard] = '/m/small.bin'
        ..set(TranscriptionModelId.standard, const ModelStatus.ready());
      await pumpPanel(
        tester,
        FakeTranscriptionJobs(),
        manager,
        feedLanguage: 'es-MX',
      );
      expect(key('transcribe-language-picker'), findsNothing);
    });

    testWidgets('no feed language: the app locale is used', (tester) async {
      final jobs = FakeTranscriptionJobs();
      final manager = FakeModelManager()
        ..paths[TranscriptionModelId.standard] = '/m/small.bin'
        ..set(TranscriptionModelId.standard, const ModelStatus.ready());
      await pumpPanel(tester, jobs, manager, appLocale: 'es-ES');
      expect(key('transcribe-language-picker'), findsNothing);
      await tester.tap(key('transcribe-start'));
      await tester.pumpAndSettle();
      expect(jobs.starts.single.$4, 'es');
    });
  });

  group('sheet: running, paused, cancel, failure, done, busy', () {
    Future<Rig> openRunning(
      WidgetTester tester, [
      TranscriptionJobState state = running38,
    ]) async {
      final jobs = FakeTranscriptionJobs();
      final p = podcast();
      jobs.set(p.feedUrl, 'Pilot', state);
      final rig = await open(tester, podcastValue: p, jobs: jobs);
      await openSheet(tester);
      return rig;
    }

    testWidgets('throttled: a quiet hint; not throttled: none', (tester) async {
      await openRunning(
        tester,
        const TranscriptionJobState.running(
          progress: 0.38,
          chunk: 3,
          chunkCount: 8,
          throttled: true,
        ),
      );
      expect(inSheet(l10n.transcribeThrottled), findsOneWidget);
    });

    testWidgets('running: one heading only, not also the sheet title', (
      tester,
    ) async {
      await openRunning(tester);
      expect(inSheet(l10n.transcribeRunningTitle), findsOneWidget);
      expect(inSheet(l10n.transcribeAction), findsNothing);
    });

    testWidgets('running on a desktop (Linux; macOS takes the same branch): '
        'one desktop hint instead of the phone ones, the job never pauses '
        'there', (tester) async {
      final jobs = FakeTranscriptionJobs();
      final p = podcast();
      jobs.set(p.feedUrl, 'Pilot', running38);
      await open(
        tester,
        podcastValue: p,
        jobs: jobs,
        platform: TargetPlatform.linux,
      );
      await openSheet(tester);
      expect(inSheet(l10n.transcribeHintListening), findsOneWidget);
      expect(inSheet(l10n.transcribeHintOpenDesktop), findsOneWidget);
      expect(inSheet(l10n.transcribeHintOpen), findsNothing);
      expect(inSheet(l10n.transcribeHintPlugged), findsNothing);
    });

    testWidgets('running: progress, estimate, chunk and the three hints', (
      tester,
    ) async {
      await openRunning(tester);
      expect(inSheet(l10n.transcribeRunningTitle), findsOneWidget);
      expect(inSheet('38%'), findsOneWidget);
      expect(inSheet(l10n.transcribeRemaining(10)), findsOneWidget);
      expect(inSheet(l10n.transcribeChunk(3, 8)), findsOneWidget);
      expect(inSheet(l10n.transcribeThrottled), findsNothing);
      expect(inSheet(l10n.transcribeHintListening), findsOneWidget);
      expect(inSheet(l10n.transcribeHintOpen), findsOneWidget);
      expect(inSheet(l10n.transcribeHintPlugged), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(key('transcribe-progress'))
            .value,
        closeTo(0.38, 1e-9),
      );
      expect(inSheet(l10n.transcribePausedHot), findsNothing);
    });

    testWidgets('preparing: no estimate yet', (tester) async {
      await openRunning(
        tester,
        const TranscriptionJobState.running(
          progress: 0,
          chunk: 0,
          chunkCount: 0,
        ),
      );
      expect(inSheet(l10n.transcribePreparing), findsOneWidget);
    });

    testWidgets('paused for heat: the message and that it resumes by '
        'itself', (tester) async {
      await openRunning(
        tester,
        const TranscriptionJobState.pausedHot(
          progress: 0.52,
          chunk: 4,
          chunkCount: 8,
        ),
      );
      expect(inSheet(l10n.transcribePausedHot), findsOneWidget);
      expect(inSheet(l10n.transcribePausedHotDetail(52)), findsOneWidget);
      expect(key('transcribe-cancel'), findsOneWidget);
    });

    testWidgets('paused in the background: the message, and a cancel', (
      tester,
    ) async {
      await openRunning(
        tester,
        const TranscriptionJobState.pausedBackground(
          progress: 0.52,
          chunk: 4,
          chunkCount: 8,
        ),
      );
      expect(inSheet(l10n.transcribePausedBackground), findsOneWidget);
      expect(
        inSheet(l10n.transcribePausedBackgroundDetail(52)),
        findsOneWidget,
      );
      expect(inSheet(l10n.transcribePausedHot), findsNothing);
      expect(key('transcribe-cancel'), findsOneWidget);
    });

    testWidgets('the background message in Spanish says it goes on when you '
        'come back', (tester) async {
      expect(
        AppLocalizationsEs().transcribePausedBackground,
        'Pausado: la transcripción sigue cuando vuelvas a la app',
      );
    });

    testWidgets('cancel asks first; "Keep going" changes nothing', (
      tester,
    ) async {
      final rig = await openRunning(tester);
      await tester.tap(key('transcribe-cancel'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.transcribeCancelTitle), findsOneWidget);
      expect(find.text(l10n.transcribeCancelBody), findsOneWidget);
      expect(rig.jobs.cancels, isEmpty);
      await tester.tap(key('transcribe-cancel-keep'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.transcribeCancelTitle), findsNothing);
      expect(rig.jobs.cancels, isEmpty);
      expect(inSheet(l10n.transcribeRunningTitle), findsOneWidget);
    });

    testWidgets('confirming the cancel discards the job and goes back to the '
        'start', (tester) async {
      final rig = await openRunning(tester);
      await tester.tap(key('transcribe-cancel'));
      await tester.pumpAndSettle();
      await tester.tap(key('transcribe-cancel-confirm'));
      await tester.pumpAndSettle();
      expect(rig.jobs.cancels, [(rig.podcast.feedUrl, 'Pilot')]);
      expect(inSheet(l10n.transcribeRunningTitle), findsNothing);
      expect(key('transcribe-start'), findsOneWidget);
    });

    testWidgets('failure: the reason and a retry that starts again', (
      tester,
    ) async {
      final manager = FakeModelManager()
        ..paths[TranscriptionModelId.standard] = '/m/small.bin'
        ..set(TranscriptionModelId.standard, const ModelStatus.ready());
      final jobs = FakeTranscriptionJobs();
      final p = podcast();
      jobs.set(
        p.feedUrl,
        'Pilot',
        const TranscriptionJobState.failed(
          TranscriptionJobFailure.audioUnsupported,
          'detail for the log',
        ),
      );
      await open(tester, podcastValue: p, jobs: jobs, manager: manager);
      await openSheet(tester);
      expect(inSheet(l10n.transcribeFailedTitle), findsOneWidget);
      expect(inSheet(l10n.transcribeFailureAudioUnsupported), findsOneWidget);
      expect(find.textContaining('detail for the log'), findsNothing);
      await tester.tap(key('transcribe-retry'));
      await tester.pumpAndSettle();
      expect(jobs.starts, hasLength(1));
      expect(inSheet(l10n.transcribeRunningTitle), findsOneWidget);
    });

    testWidgets('every failure has its own text', (tester) async {
      final texts = {
        for (final f in TranscriptionJobFailure.values)
          f: transcribeFailureText(l10n, f),
      };
      expect(texts.values.toSet(), hasLength(texts.length));
      expect(texts.values.every((t) => t.isNotEmpty), isTrue);
    });

    testWidgets('done: the transcript with its label, line times and the '
        'searchable note', (tester) async {
      final jobs = FakeTranscriptionJobs();
      final transcripts = FakeEpisodeTranscripts();
      final p = podcast();
      jobs.set(p.feedUrl, 'Pilot', running38);
      await open(tester, podcastValue: p, jobs: jobs, transcripts: transcripts);
      await openSheet(tester);
      transcripts.generated['Pilot'] = [
        const TranscriptSegment(
          start: Duration(minutes: 18, seconds: 36),
          text: 'El problema del lloguer',
        ),
        const TranscriptSegment(
          start: Duration(minutes: 18, seconds: 42),
          text: 'I els que hi ha',
        ),
      ];
      jobs.set(p.feedUrl, 'Pilot', const TranscriptionJobState.done());
      await tester.pumpAndSettle();
      expect(inSheet(l10n.transcribeGeneratedLabel), findsOneWidget);
      expect(inSheet(l10n.transcribeGeneratedNote), findsOneWidget);
      expect(inSheet(l10n.transcribeSearchable), findsOneWidget);
      expect(inSheet('El problema del lloguer'), findsOneWidget);
      expect(inSheet('18:36'), findsOneWidget);
      expect(inSheet('18:42'), findsOneWidget);
      expect(inSheet(l10n.transcribeRunningTitle), findsNothing);
      // The outcome was shown: the job goes back to idle.
      expect(jobs.dismissals, [(p.feedUrl, 'Pilot')]);
    });

    testWidgets('a generated transcript saved earlier opens as a transcript', (
      tester,
    ) async {
      final transcripts = FakeEpisodeTranscripts()
        ..generated['Pilot'] = [
          const TranscriptSegment(start: Duration(seconds: 5), text: 'Hola'),
        ];
      await open(tester, transcripts: transcripts);
      await openSheet(tester);
      expect(inSheet(l10n.transcribeGeneratedLabel), findsOneWidget);
      expect(inSheet('Hola'), findsOneWidget);
      expect(key('transcribe-start'), findsNothing);
    });

    testWidgets('another episode is being transcribed: says which and offers '
        'to open it; start is not offered', (tester) async {
      final jobs = FakeTranscriptionJobs();
      final p = podcast();
      jobs.set(p.feedUrl, 'Other', running38);
      await open(tester, podcastValue: p, jobs: jobs);
      await openSheet(tester);
      expect(inSheet(l10n.transcribeBusy('Other')), findsOneWidget);
      expect(key('transcribe-start'), findsNothing);
      expect(key('transcribe-busy-open'), findsOneWidget);
      await tester.tap(key('transcribe-busy-open'));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      // The episode screen of the other episode.
      expect(find.text('Other'), findsWidgets);
    });
  });

  group('platform without on-device transcription (Android until tested)', () {
    testWidgets(
      'card: downloaded, no transcript: no card of any transcribe kind',
      (tester) async {
        await open(tester, onDevice: false);
        expect(generateCard, findsNothing);
        expect(needsDownloadCard, findsNothing);
        expect(runningCard, findsNothing);
        expect(plainCard, findsNothing);
      },
    );

    testWidgets('card: not downloaded shows no muted card', (tester) async {
      await open(tester, isDownloaded: false, onDevice: false);
      expect(needsDownloadCard, findsNothing);
      expect(plainCard, findsNothing);
    });

    testWidgets('card: a feed transcript keeps the normal card', (
      tester,
    ) async {
      final ref = TranscriptRef(
        url: Uri.parse('https://example.com/t.vtt'),
        mimeType: 'text/vtt',
      );
      await open(
        tester,
        podcastValue: podcast(
          episodes: [
            episode('Pilot', transcripts: [ref]),
          ],
        ),
        onDevice: false,
      );
      expect(plainCard, findsOneWidget);
    });

    testWidgets('card: a generated transcript saved earlier still works', (
      tester,
    ) async {
      final transcripts = FakeEpisodeTranscripts()
        ..generated['Pilot'] = [
          const TranscriptSegment(start: Duration.zero, text: 'Hola'),
        ];
      await open(tester, transcripts: transcripts, onDevice: false);
      expect(plainCard, findsOneWidget);
      expect(generateCard, findsNothing);
      await tester.tap(plainCard);
      await tester.pumpAndSettle();
      expect(inSheet('Hola'), findsOneWidget);
    });

    testWidgets('buttons: none in Now Playing and player-only', (tester) async {
      await open(tester, width: 1300, onDevice: false);
      expect(key('now-playing-transcript'), findsNothing);
      await tester.tap(find.byTooltip(l10n.shellPlayerOnlyEnter));
      await tester.pumpAndSettle();
      expect(key('player-only-transcript'), findsNothing);
    });

    testWidgets('sheet: opened with nothing to read, it never offers the '
        'generate flow', (tester) async {
      await open(tester, onDevice: false);
      unawaited(
        showTranscriptSheet(tester.element(find.byType(Scaffold).first)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(GenerateTranscriptPanel), findsNothing);
      expect(sheet, findsNothing);
    });
  });

  group('transcript buttons', () {
    testWidgets('Now Playing column: transcribe, progress, none when not '
        'downloaded', (tester) async {
      final jobs = FakeTranscriptionJobs();
      final p = podcast();
      final rig = await open(tester, podcastValue: p, jobs: jobs, width: 1300);
      final button = key('now-playing-transcript');
      expect(button, findsOneWidget);
      expect(find.byTooltip(l10n.transcribeAction), findsOneWidget);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(sheet, findsOneWidget);
      Navigator.of(tester.element(sheet)).pop();
      await tester.pumpAndSettle();

      rig.jobs.set(p.feedUrl, 'Pilot', running38);
      await tester.pumpAndSettle();
      expect(find.byTooltip(l10n.transcribeRunning(38)), findsOneWidget);
      expect(key('now-playing-transcript-progress'), findsOneWidget);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(sheet, findsOneWidget);
    });

    testWidgets('Now Playing column: no button when not downloaded', (
      tester,
    ) async {
      await open(tester, isDownloaded: false, width: 1300);
      expect(key('now-playing-transcript'), findsNothing);
    });

    testWidgets('player-only: transcribe entry opens the sheet', (
      tester,
    ) async {
      await open(tester, width: 1300);
      await tester.tap(find.byTooltip(l10n.shellPlayerOnlyEnter));
      await tester.pumpAndSettle();
      final button = key('player-only-transcript');
      expect(button, findsOneWidget);
      expect(find.byTooltip(l10n.transcribeAction), findsOneWidget);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(sheet, findsOneWidget);
    });

    testWidgets('player-only: no entry when not downloaded', (tester) async {
      await open(tester, isDownloaded: false, width: 1300);
      await tester.tap(find.byTooltip(l10n.shellPlayerOnlyEnter));
      await tester.pumpAndSettle();
      expect(key('player-only-transcript'), findsNothing);
    });
  });
  group('generated transcripts are kept (transcripts-more S4)', () {
    final saved = [
      const TranscriptSegment(start: Duration(seconds: 5), text: 'Hola'),
    ];

    testWidgets('a streamed episode (not downloaded) shows its generated '
        'transcript: normal card, the sheet reads it', (tester) async {
      final transcripts = FakeEpisodeTranscripts()..generated['Pilot'] = saved;
      await open(tester, transcripts: transcripts, isDownloaded: false);
      expect(plainCard, findsOneWidget);
      expect(needsDownloadCard, findsNothing);
      await openSheet(tester);
      expect(inSheet(l10n.transcribeGeneratedLabel), findsOneWidget);
      expect(inSheet('Hola'), findsOneWidget);
    });

    testWidgets('a feed transcript wins over a generated one', (tester) async {
      final feedRef = TranscriptRef(
        url: Uri.parse('https://example.com/t.vtt'),
        mimeType: 'text/vtt',
      );
      final p = podcast(
        episodes: [
          episode('Pilot', transcripts: [feedRef]),
        ],
      );
      final transcripts = FakeEpisodeTranscripts()
        ..generated['Pilot'] = saved
        ..set(
          feedRef.url,
          const Transcript(
            segments: [
              TranscriptSegment(start: Duration(seconds: 1), text: 'Del feed'),
            ],
            synced: true,
          ),
        );
      await open(tester, podcastValue: p, transcripts: transcripts);
      await openSheet(tester);
      expect(inSheet('Del feed'), findsOneWidget);
      expect(inSheet('Hola'), findsNothing);
      // The menu only offers Share for a transcript of the feed.
      await tester.tap(key('transcript-menu'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.transcriptShareAction), findsOneWidget);
      expect(find.text(l10n.transcriptDeleteAction), findsNothing);
    });

    testWidgets('a generated transcript has the delete menu', (tester) async {
      final transcripts = FakeEpisodeTranscripts()..generated['Pilot'] = saved;
      await open(tester, transcripts: transcripts);
      await openSheet(tester);
      expect(key('transcript-menu'), findsOneWidget);
    });

    testWidgets('"Delete transcript" asks first; cancelling keeps it', (
      tester,
    ) async {
      final transcripts = FakeEpisodeTranscripts()..generated['Pilot'] = saved;
      await open(tester, transcripts: transcripts);
      await openSheet(tester);
      await tester.tap(key('transcript-menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.transcriptDeleteAction));
      await tester.pumpAndSettle();
      expect(find.text(l10n.transcriptDeleteTitle), findsOneWidget);
      expect(find.text(l10n.transcriptDeleteBody), findsOneWidget);
      await tester.tap(find.text(l10n.dialogCancel));
      await tester.pumpAndSettle();
      expect(transcripts.deletedGenerated, isEmpty);
      expect(inSheet('Hola'), findsOneWidget);
    });

    testWidgets('confirming deletes it and closes the sheet; the card goes '
        'back to offering the transcription', (tester) async {
      final transcripts = FakeEpisodeTranscripts()..generated['Pilot'] = saved;
      final rig = await open(tester, transcripts: transcripts);
      await openSheet(tester);
      await tester.tap(key('transcript-menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.transcriptDeleteAction));
      await tester.pumpAndSettle();
      await tester.tap(key('transcript-delete-confirm'));
      await tester.pumpAndSettle();
      expect(transcripts.deletedGenerated, [(rig.podcast.feedUrl, 'Pilot')]);
      expect(sheet, findsNothing);
      expect(generateCard, findsOneWidget);
      expect(plainCard, findsNothing);
    });

    testWidgets('the dialog says it is deleted on all your devices', (
      tester,
    ) async {
      final transcripts = FakeEpisodeTranscripts()..generated['Pilot'] = saved;
      await open(tester, transcripts: transcripts);
      await openSheet(tester);
      await tester.tap(key('transcript-menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.transcriptDeleteAction));
      await tester.pumpAndSettle();
      expect(find.textContaining('all your devices'), findsOneWidget);
    });

    testWidgets('a failed sync tombstone shows an error; the transcript is '
        'gone here and the sheet closes', (tester) async {
      final transcripts = _ThrowingDeleteTranscripts()
        ..generated['Pilot'] = saved;
      await open(tester, transcripts: transcripts);
      await openSheet(tester);
      await tester.tap(key('transcript-menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.transcriptDeleteAction));
      await tester.pumpAndSettle();
      await tester.tap(key('transcript-delete-confirm'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text(l10n.transcriptsDeleteFailed), findsOneWidget);
      expect(sheet, findsNothing);
    });

    testWidgets('strings exist in es and ca', (tester) async {
      for (final locale in ['es', 'ca']) {
        final t = lookupAppLocalizations(Locale(locale));
        expect(t.transcriptDeleteAction, isNot(l10n.transcriptDeleteAction));
        expect(t.transcriptDeleteTitle, isNot(l10n.transcriptDeleteTitle));
        expect(t.transcriptDeleteBody, isNot(l10n.transcriptDeleteBody));
      }
    });
  });
}

class _ThrowingDeleteTranscripts extends FakeEpisodeTranscripts {
  @override
  Future<void> deleteGenerated(Uri feedUrl, Episode episode) async {
    await super.deleteGenerated(feedUrl, episode);
    throw StateError('tombstone failed');
  }
}
