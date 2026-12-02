import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/auto_transcription.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:blackholecast/domain/transcription_model.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/auto_transcription.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_download_manager.dart';
import '../support/fake_model_manager.dart';
import '../support/fake_podcast_playback_settings_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_transcription_jobs.dart';
import '../support/fake_transcription_speed_store.dart';
import '../support/pump_app.dart';

// android-transcription T4 (S4, L4): before a manual transcription, when the
// measured speed says it takes longer than the audio, say how long and, when
// a desktop device of the account transcribes, suggest it. Never blocks.

AppLocalizations l(String locale) => lookupAppLocalizations(Locale(locale));

Episode _episode(String guid, {Duration? duration}) => Episode(
  guid: guid,
  title: guid,
  enclosure: Enclosure(
    url: Uri.parse('https://cdn.example.com/$guid.mp3'),
    lengthBytes: 48 * 1000 * 1000,
  ),
  duration: duration ?? const Duration(minutes: 60),
);

final _feed = Uri.parse('https://example.com/alpha.xml');

Podcast _podcast(Episode e) =>
    Podcast(feedUrl: _feed, title: 'Alpha', language: 'en', episodes: [e]);

GeneratedTranscriptEntry _entry(String platform, {bool other = true}) =>
    GeneratedTranscriptEntry(
      feedUrl: _feed,
      guid: 'Old',
      size: 100,
      createdAt: DateTime(2026, 11),
      originPlatform: platform,
      fromOtherDevice: other,
    );

/// A phone-sized window whose device has on-device transcription and, when
/// [auto], the desktop queue (it is the one that transcribes).
PlatformServices _services({required bool auto}) => PlatformServices(
  nativeAudioEngine: false,
  androidEffects: false,
  backgroundRefresh: false,
  quickActions: false,
  appIntents: false,
  windowControls: false,
  homeWidget: false,
  desktopWindow: false,
  menuBar: false,
  unifiedTitleBar: false,
  onDeviceTranscription: true,
  autoTranscription: auto,
);

class _Inert implements AutoTranscriptionQueue {
  @override
  AutoTranscriptionState state = const AutoTranscriptionIdle();

  @override
  List<AutoTranscriptionItem> pending = const [];

  @override
  Stream<AutoTranscriptionState> watch() async* {
    yield state;
  }

  @override
  Stream<List<AutoTranscriptionItem>> watchPending() async* {
    yield pending;
  }

  @override
  Future<void> dispose() async {}
}

class _Rig {
  _Rig(this.downloads, this.jobs, this.podcastSettings);
  final FakeDownloadManager downloads;
  final FakeTranscriptionJobs jobs;
  final FakePodcastPlaybackSettingsRepository podcastSettings;
}

Future<_Rig> _open(
  WidgetTester tester, {
  Episode? episode,
  double? factor = 1.52,
  bool downloaded = false,
  List<GeneratedTranscriptEntry> generated = const [],
  DateTime? macSeen,
  bool desktop = false,
  AutoTranscribe? choice,
  String locale = 'en',
}) async {
  final e = episode ?? _episode('Pilot');
  final p = _podcast(e);
  final downloads = FakeDownloadManager([
    if (downloaded)
      EpisodeDownload(
        feedUrl: _feed,
        guid: e.guid,
        status: DownloadStatus.downloaded,
        createdAt: DateTime(2026),
      ),
  ]);
  final jobs = FakeTranscriptionJobs();
  final models = FakeModelManager()
    ..set(TranscriptionModelId.standard, const ModelStatus.ready());
  final settings = FakePodcastPlaybackSettingsRepository();
  if (choice != null) {
    settings.seed(_feed, PodcastPlaybackSettings(autoTranscribe: choice));
  }
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(599, 1300);
  addTearDown(tester.view.reset);
  await pumpApp(
    tester,
    FakePodcastRepository([p]),
    locale: locale,
    downloads: downloads,
    jobs: jobs,
    modelManager: models,
    podcastPlayback: settings,
    generatedTranscripts: generated,
    macSeen: macSeen,
    speedStore: FakeTranscriptionSpeedStore({
      TranscriptionModelId.standard: ?factor,
    }),
    overrides: [
      platformServicesProvider.overrideWithValue(_services(auto: desktop)),
      if (desktop) autoTranscriptionQueueProvider.overrideWithValue(_Inert()),
      transcriptionFreeSpaceProvider.overrideWith((ref) async => null),
    ],
  );
  await tester.tap(libraryPodcast('Alpha'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const ValueKey('tab-all')));
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('tab-all')));
  await tester.pumpAndSettle();
  await tester.longPress(find.widgetWithText(ListTile, e.title));
  await tester.pumpAndSettle();
  await tester.tap(find.text(l(locale).episodeMenuDetails));
  await tester.pumpAndSettle();
  return _Rig(downloads, jobs, settings);
}

Finder _byKey(String id) => find.byKey(ValueKey(id));

/// Starts the transcription the way the detail does.
Future<void> _transcribe(WidgetTester tester, {bool downloaded = false}) async {
  await tester.tap(_byKey('episode-transcribe'));
  await _settle(tester);
  if (downloaded) {
    // The sheet: the model is ready, Start runs it.
    await tester.tap(_byKey('transcribe-start'));
    await _settle(tester);
  }
}

/// A few frames for the streams and the dialog to arrive.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  final en = l('en');

  group('the notice', () {
    testWidgets('slower than the audio (not downloaded): says how long before '
        'anything is downloaded; "Transcribe anyway" goes on to the download '
        'question', (tester) async {
      final rig = await _open(tester);
      await _transcribe(tester);
      expect(find.text(en.transcribeSlowTitle), findsOneWidget);
      // 60 min at 1.52 = 91 min, shown to the nearest 5 minutes.
      expect(find.text(en.transcribeSlowBody('1 h 30 min')), findsOneWidget);
      expect(_byKey('transcribe-download-confirm'), findsNothing);
      expect(rig.downloads.enqueueCalls, isEmpty);

      await tester.tap(_byKey('transcribe-slow-anyway'));
      await _settle(tester);
      expect(_byKey('transcribe-download-confirm'), findsOneWidget);
      await tester.tap(_byKey('transcribe-download-confirm'));
      await tester.pump();
      expect(rig.downloads.enqueueCalls.length, 1);
    });

    testWidgets('downloaded: the notice comes at Start in the sheet and '
        'anyway runs the job', (tester) async {
      final rig = await _open(tester, downloaded: true);
      await _transcribe(tester, downloaded: true);
      expect(find.text(en.transcribeSlowTitle), findsOneWidget);
      expect(rig.jobs.starts, isEmpty);
      await tester.tap(_byKey('transcribe-slow-anyway'));
      await _settle(tester);
      expect(rig.jobs.starts.map((s) => s.$2), ['Pilot']);
    });

    testWidgets('the notice uses the model that will run: Cancel stops it', (
      tester,
    ) async {
      final rig = await _open(tester, downloaded: true);
      await _transcribe(tester, downloaded: true);
      await tester.tap(_byKey('transcribe-slow-cancel'));
      await _settle(tester);
      expect(rig.jobs.starts, isEmpty);
      expect(rig.downloads.enqueueCalls, isEmpty);
      expect(find.text(en.transcribeSlowTitle), findsNothing);
    });

    testWidgets('no measured speed: no notice, as before', (tester) async {
      final rig = await _open(tester, factor: null, downloaded: true);
      await _transcribe(tester, downloaded: true);
      expect(find.text(en.transcribeSlowTitle), findsNothing);
      expect(rig.jobs.starts.length, 1);
    });

    for (final factor in [1.0, 0.1]) {
      testWidgets('as fast as the audio or faster ($factor): no notice', (
        tester,
      ) async {
        final rig = await _open(tester, factor: factor, downloaded: true);
        await _transcribe(tester, downloaded: true);
        expect(find.text(en.transcribeSlowTitle), findsNothing);
        expect(rig.jobs.starts.length, 1);
      });
    }

    testWidgets('an episode of unknown length: nothing to estimate, no '
        'notice', (tester) async {
      final e = Episode(
        guid: 'Pilot',
        title: 'Pilot',
        enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/p.mp3')),
      );
      final rig = await _open(tester, episode: e, downloaded: true);
      await _transcribe(tester, downloaded: true);
      expect(find.text(en.transcribeSlowTitle), findsNothing);
      expect(rig.jobs.starts.length, 1);
    });

    testWidgets('short estimates are in minutes', (tester) async {
      await _open(
        tester,
        episode: _episode('Pilot', duration: const Duration(minutes: 30)),
      );
      await _transcribe(tester);
      expect(find.text(en.transcribeSlowBody('46 min')), findsOneWidget);
    });
  });

  group('"Let your computer do it"', () {
    testWidgets('a Mac of the account made a transcript: offered, with an '
        'honest explanation; the action sets the podcast to Always and '
        'transcribes nothing here', (tester) async {
      final rig = await _open(tester, generated: [_entry('macos')]);
      await _transcribe(tester);
      expect(find.text(en.transcribeSlowDesktopTitle), findsOneWidget);
      expect(find.text(en.transcribeSlowDesktopBody), findsOneWidget);
      await tester.tap(_byKey('transcribe-slow-desktop'));
      await _settle(tester);
      expect(rig.podcastSettings.autoTranscribeCalls, [
        (_feed, AutoTranscribe.always),
      ]);
      expect(rig.downloads.enqueueCalls, isEmpty);
      expect(rig.jobs.starts, isEmpty);
      expect(find.text(en.transcribeSlowDesktopDone('Alpha')), findsOneWidget);
      expect(find.text(en.transcribeSlowTitle), findsNothing);
    });

    for (final platform in ['windows', 'linux']) {
      testWidgets('a $platform computer counts too', (tester) async {
        await _open(tester, generated: [_entry(platform)]);
        await _transcribe(tester);
        expect(find.text(en.transcribeSlowDesktopTitle), findsOneWidget);
      });
    }

    testWidgets('a desktop that was only seen (macLastSeen) counts', (
      tester,
    ) async {
      await _open(tester, macSeen: DateTime(2026, 12));
      await _transcribe(tester);
      expect(find.text(en.transcribeSlowDesktopTitle), findsOneWidget);
    });

    testWidgets('only phones made transcripts: not offered, the notice '
        'stays', (tester) async {
      await _open(tester, generated: [_entry('ios'), _entry('android')]);
      await _transcribe(tester);
      expect(find.text(en.transcribeSlowTitle), findsOneWidget);
      expect(find.text(en.transcribeSlowDesktopTitle), findsNothing);
      expect(_byKey('transcribe-slow-desktop'), findsNothing);
    });

    testWidgets('a transcript this device made on a Mac does not count '
        '(it is not another device)', (tester) async {
      await _open(tester, generated: [_entry('macos', other: false)]);
      await _transcribe(tester);
      expect(find.text(en.transcribeSlowDesktopTitle), findsNothing);
    });

    testWidgets('never on a desktop itself', (tester) async {
      await _open(tester, desktop: true, generated: [_entry('macos')]);
      await _transcribe(tester);
      expect(find.text(en.transcribeSlowTitle), findsOneWidget);
      expect(find.text(en.transcribeSlowDesktopTitle), findsNothing);
    });

    testWidgets('the podcast is already on Always: it would not pick this '
        'episode up either, so it is not offered', (tester) async {
      await _open(
        tester,
        generated: [_entry('macos')],
        choice: AutoTranscribe.always,
      );
      await _transcribe(tester);
      expect(find.text(en.transcribeSlowDesktopTitle), findsNothing);
    });

    testWidgets('still never blocks: "Transcribe anyway" is there', (
      tester,
    ) async {
      final rig = await _open(
        tester,
        downloaded: true,
        generated: [_entry('macos')],
      );
      await _transcribe(tester, downloaded: true);
      await tester.tap(_byKey('transcribe-slow-anyway'));
      await _settle(tester);
      expect(rig.jobs.starts.length, 1);
      expect(rig.podcastSettings.autoTranscribeCalls, isEmpty);
    });
  });

  testWidgets('in Spanish and Catalan', (tester) async {
    final es = l('es');
    await _open(tester, locale: 'es', generated: [_entry('macos')]);
    await _transcribe(tester);
    expect(
      es.transcribeSlowBody('1 h 30 min'),
      'Este episodio tardaría unas 1 h 30 min en este dispositivo.',
    );
    expect(find.text(es.transcribeSlowBody('1 h 30 min')), findsOneWidget);
    expect(es.transcribeSlowDesktopTitle, 'Mejor que lo haga tu ordenador');
    expect(find.text(es.transcribeSlowDesktopTitle), findsOneWidget);
    final ca = l('ca');
    expect(
      ca.transcribeSlowDesktopTitle,
      'Millor que ho faci el teu ordinador',
    );
    expect(
      ca.transcribeSlowBody('2 h'),
      'Aquest episodi trigaria unes 2 h en aquest dispositiu.',
    );
  });
}
