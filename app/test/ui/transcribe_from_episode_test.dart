import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/domain/transcription_jobs.dart';
import 'package:blackholecast/domain/transcription_model.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';
import 'package:blackholecast/ui/player/transcript_sheet.dart';
import 'package:blackholecast/ui/widgets/format_bytes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_download_manager.dart';
import '../support/fake_episode_transcripts.dart';
import '../support/fake_model_manager.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_transcription_jobs.dart';
import '../support/pump_app.dart';

// Transcripts more S3 / T1: "Transcribe" in the episode detail and in the
// episode menus, with download-then-transcribe.

final l10n = lookupAppLocalizations(const Locale('en'));

Episode _episode(
  String guid, {
  int? bytes,
  List<TranscriptRef> transcripts = const [],
}) => Episode(
  guid: guid,
  title: guid,
  enclosure: Enclosure(
    url: Uri.parse('https://cdn.example.com/$guid.mp3'),
    lengthBytes: bytes,
  ),
  duration: const Duration(minutes: 60),
  transcripts: transcripts,
);

Podcast _podcast(List<Episode> episodes) => Podcast(
  feedUrl: Uri.parse('https://example.com/alpha.xml'),
  title: 'Alpha',
  language: 'en',
  episodes: episodes,
);

EpisodeDownload _download(
  Podcast p,
  String guid,
  DownloadStatus status, {
  int bytes = 0,
  int? total,
}) => EpisodeDownload(
  feedUrl: p.feedUrl,
  guid: guid,
  status: status,
  bytes: bytes,
  totalBytes: total,
  createdAt: DateTime(2026),
);

class _Rig {
  _Rig(this.podcast, this.downloads, this.jobs, this.models, this.transcripts);
  final Podcast podcast;
  final FakeDownloadManager downloads;
  final FakeTranscriptionJobs jobs;
  final FakeModelManager models;
  final FakeEpisodeTranscripts transcripts;
}

Future<_Rig> _pump(
  WidgetTester tester, {
  required Podcast podcast,
  List<EpisodeDownload> downloaded = const [],
  FakeTranscriptionJobs? jobs,
  FakeModelManager? models,
  FakeEpisodeTranscripts? transcripts,
  bool onDevice = true,
}) async {
  final fakeDownloads = FakeDownloadManager(downloaded);
  final fakeJobs = jobs ?? FakeTranscriptionJobs();
  final fakeModels = models ?? FakeModelManager();
  final fakeTranscripts = transcripts ?? FakeEpisodeTranscripts();
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(599, 1300);
  addTearDown(tester.view.reset);
  await pumpApp(
    tester,
    FakePodcastRepository([podcast]),
    downloads: fakeDownloads,
    jobs: fakeJobs,
    modelManager: fakeModels,
    transcripts: fakeTranscripts,
    overrides: [
      platformServicesProvider.overrideWithValue(
        platformServicesFor(
          onDevice ? TargetPlatform.iOS : TargetPlatform.fuchsia,
        ),
      ),
      transcriptionFreeSpaceProvider.overrideWith((ref) async => null),
    ],
  );
  await tester.tap(libraryPodcast('Alpha'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const ValueKey('tab-all')));
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('tab-all')));
  await tester.pumpAndSettle();
  return _Rig(podcast, fakeDownloads, fakeJobs, fakeModels, fakeTranscripts);
}

/// Frames for the UI to react; the download spinner never settles.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Finder _row(String title) => find.widgetWithText(ListTile, title);

Future<void> _openMenu(WidgetTester tester, String title) async {
  await tester.longPress(_row(title));
  await tester.pumpAndSettle();
}

Future<void> _openDetail(WidgetTester tester, String title) async {
  await _openMenu(tester, title);
  await tester.tap(find.text(l10n.episodeMenuDetails));
  await tester.pumpAndSettle();
}

Finder get _action => find.byKey(const ValueKey('episode-transcribe'));
Finder get _confirm =>
    find.byKey(const ValueKey('transcribe-download-confirm'));
Finder get _cancel => find.byKey(const ValueKey('transcribe-download-cancel'));
Finder get _menuEntry => find.text(l10n.transcribeEpisodeAction);

void main() {
  group('detail action', () {
    testWidgets('no transcript: "Transcribe" is offered', (tester) async {
      await _pump(tester, podcast: _podcast([_episode('Pilot')]));
      await _openDetail(tester, 'Pilot');
      expect(find.byType(EpisodeDetailScreen), findsOneWidget);
      expect(
        find.descendant(
          of: _action,
          matching: find.text(l10n.transcribeEpisodeAction),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a feed transcript hides it', (tester) async {
      final ref = TranscriptRef(
        url: Uri.parse('https://example.com/t.vtt'),
        mimeType: 'text/vtt',
      );
      await _pump(
        tester,
        podcast: _podcast([
          _episode('Pilot', transcripts: [ref]),
        ]),
      );
      await _openDetail(tester, 'Pilot');
      expect(_action, findsNothing);
    });

    testWidgets('a generated transcript hides it', (tester) async {
      final transcripts = FakeEpisodeTranscripts()
        ..generated['Pilot'] = [
          const TranscriptSegment(
            start: Duration.zero,
            end: Duration(seconds: 2),
            text: 'Hi',
          ),
        ];
      await _pump(
        tester,
        podcast: _podcast([_episode('Pilot')]),
        transcripts: transcripts,
      );
      await _openDetail(tester, 'Pilot');
      expect(_action, findsNothing);
    });

    testWidgets('platform without on-device transcription: no action and no '
        'menu entry', (tester) async {
      await _pump(
        tester,
        podcast: _podcast([_episode('Pilot')]),
        onDevice: false,
      );
      await _openMenu(tester, 'Pilot');
      expect(_menuEntry, findsNothing);
      await tester.tap(find.text(l10n.episodeMenuDetails));
      await tester.pumpAndSettle();
      expect(find.byType(EpisodeDetailScreen), findsOneWidget);
      expect(_action, findsNothing);
    });

    testWidgets('downloaded: opens the transcript sheet of this episode, '
        'which is not playing', (tester) async {
      final p = _podcast([_episode('Pilot')]);
      await _pump(
        tester,
        podcast: p,
        downloaded: [_download(p, 'Pilot', DownloadStatus.downloaded)],
      );
      await _openDetail(tester, 'Pilot');
      await tester.tap(_action);
      await tester.pumpAndSettle();
      expect(find.byType(TranscriptSheet), findsOneWidget);
      expect(find.byKey(const ValueKey('transcribe-start')), findsOneWidget);
      expect(_confirm, findsNothing);
    });

    testWidgets('downloaded with a ready model: Start runs the job of that '
        'episode', (tester) async {
      final p = _podcast([_episode('Pilot')]);
      final models = FakeModelManager()
        ..set(TranscriptionModelId.standard, const ModelStatus.ready());
      final rig = await _pump(
        tester,
        podcast: p,
        downloaded: [_download(p, 'Pilot', DownloadStatus.downloaded)],
        models: models,
      );
      await _openDetail(tester, 'Pilot');
      await tester.tap(_action);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('transcribe-start')));
      await tester.pumpAndSettle();
      expect(rig.jobs.starts.map((s) => s.$2), ['Pilot']);
    });

    testWidgets('not downloaded: confirms with the size, nothing is '
        'downloaded before the answer', (tester) async {
      final rig = await _pump(
        tester,
        podcast: _podcast([_episode('Pilot', bytes: 48 * 1000 * 1000)]),
      );
      await _openDetail(tester, 'Pilot');
      await tester.tap(_action);
      await tester.pumpAndSettle();
      expect(
        find.text(
          l10n.transcribeDownloadFirstSize(formatBytes(48 * 1000 * 1000, 'en')),
        ),
        findsOneWidget,
      );
      expect(rig.downloads.enqueueCalls, isEmpty);
    });

    testWidgets('unknown size: the dialog has no size', (tester) async {
      await _pump(tester, podcast: _podcast([_episode('Pilot')]));
      await _openDetail(tester, 'Pilot');
      await tester.tap(_action);
      await tester.pumpAndSettle();
      expect(find.text(l10n.transcribeDownloadFirst), findsOneWidget);
    });

    testWidgets('cancelling the confirmation does nothing', (tester) async {
      final rig = await _pump(
        tester,
        podcast: _podcast([_episode('Pilot', bytes: 48 * 1000 * 1000)]),
      );
      await _openDetail(tester, 'Pilot');
      await tester.tap(_action);
      await tester.pumpAndSettle();
      await tester.tap(_cancel);
      await tester.pumpAndSettle();
      expect(rig.downloads.enqueueCalls, isEmpty);
      expect(rig.jobs.starts, isEmpty);
      expect(
        find.descendant(
          of: _action,
          matching: find.text(l10n.transcribeEpisodeAction),
        ),
        findsOneWidget,
      );
    });

    testWidgets('confirming enqueues the download and shows the waiting '
        'state; when it completes the job starts by itself', (tester) async {
      final p = _podcast([_episode('Pilot', bytes: 48 * 1000 * 1000)]);
      final models = FakeModelManager()
        ..set(TranscriptionModelId.standard, const ModelStatus.ready());
      final rig = await _pump(tester, podcast: p, models: models);
      await _openDetail(tester, 'Pilot');
      await tester.tap(_action);
      await _settle(tester);
      await tester.tap(_confirm);
      await _settle(tester);
      expect(rig.downloads.enqueueCalls.map((c) => c.$2.guid), ['Pilot']);
      expect(rig.jobs.starts, isEmpty);
      expect(
        find.descendant(
          of: _action,
          matching: find.text(l10n.transcribeDownloadingFor(0)),
        ),
        findsOneWidget,
      );

      rig.downloads.seed(
        _download(
          p,
          'Pilot',
          DownloadStatus.downloading,
          bytes: 24 * 1000 * 1000,
          total: 48 * 1000 * 1000,
        ),
      );
      await _settle(tester);
      expect(
        find.descendant(
          of: _action,
          matching: find.text(l10n.transcribeDownloadingFor(50)),
        ),
        findsOneWidget,
      );
      expect(rig.jobs.starts, isEmpty);

      rig.downloads.seed(_download(p, 'Pilot', DownloadStatus.downloaded));
      await _settle(tester);
      expect(rig.jobs.starts.map((s) => (s.$2, s.$3, s.$4)), [
        ('Pilot', TranscriptionModelId.standard, 'en'),
      ]);
      expect(
        find.descendant(
          of: _action,
          matching: find.text(l10n.transcribeRunning(0)),
        ),
        findsOneWidget,
      );
    });

    testWidgets('download completes with no model ready: no job, the action '
        'is back and the sheet asks for the model', (tester) async {
      final p = _podcast([_episode('Pilot')]);
      final rig = await _pump(tester, podcast: p);
      await _openDetail(tester, 'Pilot');
      await tester.tap(_action);
      await _settle(tester);
      await tester.tap(_confirm);
      await _settle(tester);
      rig.downloads.seed(_download(p, 'Pilot', DownloadStatus.downloaded));
      await _settle(tester);
      expect(rig.jobs.starts, isEmpty);
      // The user is told, with a way to the sheet for that episode.
      expect(find.text(l10n.transcribeNeedsChoice), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.text(l10n.transcribeEpisodeAction),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TranscriptSheet), findsOneWidget);
      expect(find.byKey(const ValueKey('transcribe-start')), findsOneWidget);
    });

    testWidgets('a failed download ends the intent', (tester) async {
      final p = _podcast([_episode('Pilot')]);
      final models = FakeModelManager()
        ..set(TranscriptionModelId.standard, const ModelStatus.ready());
      final rig = await _pump(tester, podcast: p, models: models);
      await _openDetail(tester, 'Pilot');
      await tester.tap(_action);
      await _settle(tester);
      await tester.tap(_confirm);
      await _settle(tester);
      rig.downloads.seed(_download(p, 'Pilot', DownloadStatus.failed));
      await _settle(tester);
      rig.downloads.seed(_download(p, 'Pilot', DownloadStatus.downloaded));
      await _settle(tester);
      expect(rig.jobs.starts, isEmpty);
    });

    testWidgets('waiting for the download: tapping opens the sheet with the '
        'wait; "Don\'t transcribe" drops the intent, not the download', (
      tester,
    ) async {
      final p = _podcast([_episode('Pilot')]);
      final models = FakeModelManager()
        ..set(TranscriptionModelId.standard, const ModelStatus.ready());
      final rig = await _pump(tester, podcast: p, models: models);
      await _openDetail(tester, 'Pilot');
      await tester.tap(_action);
      await _settle(tester);
      await tester.tap(_confirm);
      await _settle(tester);
      await tester.tap(_action);
      await _settle(tester);
      expect(find.byType(TranscriptSheet), findsOneWidget);
      expect(
        find.byKey(const ValueKey('transcribe-waiting-progress')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('transcribe-waiting-cancel')));
      await _settle(tester);
      expect(rig.downloads.cancelCalls, isEmpty);
      rig.downloads.seed(_download(p, 'Pilot', DownloadStatus.downloaded));
      await _settle(tester);
      expect(rig.jobs.starts, isEmpty);
    });

    testWidgets('a job running: shows the percent and opens the sheet', (
      tester,
    ) async {
      final p = _podcast([_episode('Pilot')]);
      final jobs = FakeTranscriptionJobs()
        ..set(
          p.feedUrl,
          'Pilot',
          const TranscriptionJobState.running(
            progress: 0.38,
            chunk: 3,
            chunkCount: 8,
          ),
        );
      await _pump(
        tester,
        podcast: p,
        downloaded: [_download(p, 'Pilot', DownloadStatus.downloaded)],
        jobs: jobs,
      );
      await _openDetail(tester, 'Pilot');
      expect(
        find.descendant(
          of: _action,
          matching: find.text(l10n.transcribeRunning(38)),
        ),
        findsOneWidget,
      );
      await tester.tap(_action);
      await tester.pumpAndSettle();
      expect(find.byType(TranscriptSheet), findsOneWidget);
      expect(find.byKey(const ValueKey('transcribe-cancel')), findsOneWidget);
    });

    testWidgets('another episode is being transcribed: the busy explanation, '
        'no confirmation and no download', (tester) async {
      final p = _podcast([_episode('Pilot'), _episode('Other')]);
      final jobs = FakeTranscriptionJobs()
        ..set(
          p.feedUrl,
          'Other',
          const TranscriptionJobState.running(
            progress: 0.1,
            chunk: 1,
            chunkCount: 8,
          ),
        );
      final rig = await _pump(tester, podcast: p, jobs: jobs);
      await _openDetail(tester, 'Pilot');
      await tester.tap(_action);
      await tester.pumpAndSettle();
      expect(find.byType(TranscriptSheet), findsOneWidget);
      expect(find.text(l10n.transcribeBusy('Other')), findsOneWidget);
      expect(_confirm, findsNothing);
      expect(rig.downloads.enqueueCalls, isEmpty);
    });
  });

  group('episode menu', () {
    testWidgets('lists "Transcribe" for an episode without transcript', (
      tester,
    ) async {
      await _pump(tester, podcast: _podcast([_episode('Pilot')]));
      await _openMenu(tester, 'Pilot');
      expect(_menuEntry, findsOneWidget);
    });

    testWidgets('hidden when the feed has a transcript', (tester) async {
      final ref = TranscriptRef(
        url: Uri.parse('https://example.com/t.vtt'),
        mimeType: 'text/vtt',
      );
      await _pump(
        tester,
        podcast: _podcast([
          _episode('Pilot', transcripts: [ref]),
        ]),
      );
      await _openMenu(tester, 'Pilot');
      expect(find.text(l10n.episodeMenuDetails), findsOneWidget);
      expect(_menuEntry, findsNothing);
    });

    testWidgets('hidden when a transcript was generated', (tester) async {
      final transcripts = FakeEpisodeTranscripts()
        ..generated['Pilot'] = [
          const TranscriptSegment(
            start: Duration.zero,
            end: Duration(seconds: 2),
            text: 'Hi',
          ),
        ];
      await _pump(
        tester,
        podcast: _podcast([_episode('Pilot')]),
        transcripts: transcripts,
      );
      await _openMenu(tester, 'Pilot');
      expect(find.text(l10n.episodeMenuDetails), findsOneWidget);
      expect(_menuEntry, findsNothing);
    });

    testWidgets('not downloaded: same flow, confirm then download', (
      tester,
    ) async {
      final rig = await _pump(
        tester,
        podcast: _podcast([_episode('Pilot', bytes: 48 * 1000 * 1000)]),
      );
      await _openMenu(tester, 'Pilot');
      await tester.tap(_menuEntry);
      await tester.pumpAndSettle();
      expect(
        find.text(
          l10n.transcribeDownloadFirstSize(formatBytes(48 * 1000 * 1000, 'en')),
        ),
        findsOneWidget,
      );
      await tester.tap(_confirm);
      await _settle(tester);
      expect(rig.downloads.enqueueCalls.map((c) => c.$2.guid), ['Pilot']);
    });

    testWidgets('downloaded: opens the sheet', (tester) async {
      final p = _podcast([_episode('Pilot')]);
      await _pump(
        tester,
        podcast: p,
        downloaded: [_download(p, 'Pilot', DownloadStatus.downloaded)],
      );
      await _openMenu(tester, 'Pilot');
      await tester.tap(_menuEntry);
      await tester.pumpAndSettle();
      expect(find.byType(TranscriptSheet), findsOneWidget);
    });

    testWidgets('preserved: the existing entries are still there', (
      tester,
    ) async {
      await _pump(tester, podcast: _podcast([_episode('Pilot')]));
      await _openMenu(tester, 'Pilot');
      expect(find.text(l10n.episodeDownload), findsOneWidget);
      expect(find.text(l10n.episodeMenuMarkPlayed), findsOneWidget);
      expect(find.text(l10n.episodeMenuDetails), findsOneWidget);
    });
  });
}
