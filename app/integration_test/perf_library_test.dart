// Device performance test of Library (S5 of odd/tasks/release-validation.md):
// imports an OPML of generated feeds, scrolls Library while the covers load,
// plays an episode and scrolls again, and reports frame timings per phase.
//
//   tool/device_perf.sh <device-id>
//
// Needs a physical device in profile mode (an emulator's frame times mean
// nothing). Not part of `flutter test` or CI. Everything is served from
// localhost, so no network is needed.
//
// Data isolation: the app boots over its own database file (`perf_library`,
// recreated empty at the start) and its own cover cache folder, so the data of
// the installed app is not read or written. The run still installs this
// profile build over the app with the same package id.
//
// Semantics: off (a listener without a screen reader never builds the
// semantics tree). Baselines saved before this was added include its cost and
// read higher; take a new baseline after this change.
//
// Orientation: the run locks the app to portrait, so a phone lying sideways
// still builds the compact layout (bottom navigation bar) the phases and the
// baselines of previous runs assume.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:blackholecast/app/app.dart';
import 'package:blackholecast/app/app_info.dart';
import 'package:blackholecast/app/bootstrap.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/images/cover_cache_manager.dart';
import 'package:blackholecast/data/opml/opml_parser.dart';
import 'package:blackholecast/data/widget/widget_publisher.dart';
import 'package:blackholecast/domain/background_refresh.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/state/first_run.dart';
import 'package:blackholecast/state/opml_import_controller.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/state/whats_new.dart';
import 'package:blackholecast/ui/library/library_screen.dart';
import 'package:blackholecast/ui/opml/opml_import_screen.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'support/perf_server.dart';

/// Feeds served and imported: `--dart-define=PERF_FEEDS=<n>`.
const _feedCount = int.fromEnvironment('PERF_FEEDS', defaultValue: 200);

/// Seconds of each Library scroll.
const _scrollSeconds = int.fromEnvironment(
  'PERF_SCROLL_SECONDS',
  defaultValue: 15,
);

const _dbName = 'perf_library';
const _coverKey = 'perfCoverThumbnails';

/// Collects the engine's frame timings of one phase.
class _Phase {
  final builds = <double>[];
  final rasters = <double>[];
  final totals = <double>[];
  final stopwatch = Stopwatch();

  void add(List<FrameTiming> timings) {
    for (final t in timings) {
      builds.add(t.buildDuration.inMicroseconds / 1000);
      rasters.add(t.rasterDuration.inMicroseconds / 1000);
      totals.add(t.totalSpan.inMicroseconds / 1000);
    }
  }
}

double _percentile(List<double> sorted, double p) {
  if (sorted.isEmpty) return 0;
  return sorted[max(0, (p * sorted.length).ceil() - 1)];
}

double _round(double v) => (v * 100).round() / 100;

Map<String, Object> _stats(List<double> values) {
  final s = [...values]..sort();
  return {
    'p50': _round(_percentile(s, 0.5)),
    'p90': _round(_percentile(s, 0.9)),
    'p99': _round(_percentile(s, 0.99)),
    'worst': _round(s.isEmpty ? 0 : s.last),
    'pctOver16ms': _round(
      s.isEmpty ? 0 : 100 * s.where((v) => v > 16).length / s.length,
    ),
  };
}

Map<String, Object> _report(_Phase p) => {
  'frames': p.builds.length,
  'seconds': _round(p.stopwatch.elapsedMilliseconds / 1000),
  'build': _stats(p.builds),
  'raster': _stats(p.rasters),
  // Frames whose build or raster took more than 16 ms.
  'pctFramesOver16ms': _round(
    p.builds.isEmpty
        ? 0
        : 100 *
              [
                for (var i = 0; i < p.builds.length; i++)
                  if (p.builds[i] > 16 || p.rasters[i] > 16) i,
              ].length /
              p.builds.length,
  ),
};

String _line(String name, Map<String, Object> r) {
  final b = r['build']! as Map<String, Object>;
  final a = r['raster']! as Map<String, Object>;
  return 'PERF $name frames=${r['frames']} in ${r['seconds']}s | '
      'build p50/p90/p99/worst ${b['p50']}/${b['p90']}/${b['p99']}/${b['worst']} ms, '
      '>16ms ${b['pctOver16ms']}% | '
      'raster ${a['p50']}/${a['p90']}/${a['p99']}/${a['worst']} ms, '
      '>16ms ${a['pctOver16ms']}% | frames >16ms ${r['pctFramesOver16ms']}%';
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  required Duration timeout,
  required String what,
}) async {
  final end = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(end)) {
      fail('Timed out ($timeout) waiting for $what');
    }
    await tester.pump(const Duration(milliseconds: 250));
  }
}

class _NoRefresh implements BackgroundRefreshScheduler {
  @override
  Future<void> ensureScheduled() async {}
}

class _NoWidgets implements WidgetSink {
  @override
  Future<void> save(Map<String, Object?> values) async {}

  @override
  Future<bool> hasWidgets() async => false;

  @override
  Future<void> refresh() async {}
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets(
    'Library performance: import, first scroll, scroll while playing',
    (tester) async {
      final server = await PerfServer.start(feedCount: _feedCount);
      addTearDown(server.stop);

      // Fresh database file of this test only (never `blackholecast`).
      final docs = await getApplicationDocumentsDirectory();
      for (final suffix in ['.sqlite', '.sqlite-wal', '.sqlite-shm']) {
        final file = File('${docs.path}/$_dbName$suffix');
        if (file.existsSync()) file.deleteSync();
      }
      final db = AppDatabase(
        driftDatabase(
          name: _dbName,
          native: DriftNativeOptions(
            shareAcrossIsolates: true,
            setup: (d) => d.execute('PRAGMA busy_timeout = 5000'),
          ),
        ),
      );
      await SettingsWelcomeRepository(db).markSeen();
      // This build's What's new counts as seen: with the welcome seen, a fresh
      // database reads as an updated install and the sheet would cover the
      // navigation bar.
      await SettingsWhatsNewRepository(db).record(appBuild);

      // Own cover cache (folder and metadata), emptied now.
      final covers = CoverCacheManager(
        repo: JsonCacheInfoRepository(databaseName: _coverKey),
        fileSystem: IOFileSystem(_coverKey),
      );
      await covers.emptyCache();

      final container = ProviderContainer(
        overrides: [
          ...await bootstrapAudio(
            database: db,
            refreshScheduler: _NoRefresh(),
            widgetSink: _NoWidgets(),
          ),
          coverCacheManagerProvider.overrideWithValue(covers),
        ],
      );
      addTearDown(container.dispose);
      // Portrait only, whatever way the phone is held (see the header).
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
      addTearDown(() => SystemChrome.setPreferredOrientations(const []));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const BlackholeCastApp(locale: Locale('en')),
        ),
      );
      await tester.pumpAndSettle();
      // A rotation reaches the engine asynchronously: wait for the portrait
      // layout before looking for its navigation bar.
      await _pumpUntil(
        tester,
        () => find.byType(NavigationBar).evaluate().isNotEmpty,
        timeout: const Duration(seconds: 10),
        what: 'the portrait layout',
      );

      final report = <String, Object>{};
      final summary = <String>[];
      Future<void> phase(String name, Future<void> Function() action) async {
        final p = _Phase();
        void onTimings(List<FrameTiming> t) => p.add(t);
        binding.addTimingsCallback(onTimings);
        p.stopwatch.start();
        await action();
        p.stopwatch.stop();
        // The engine reports timings in batches, a little after the frames.
        await tester.pump(const Duration(seconds: 2));
        binding.removeTimingsCallback(onTimings);
        report[name] = _report(p);
        summary.add(_line(name, report[name]! as Map<String, Object>));
        debugPrint(summary.last);
      }

      Future<void> scrollLibrary() async {
        final list = find.descendant(
          of: find.byType(LibraryScreen),
          matching: find.byType(CustomScrollView),
        );
        final end = DateTime.now().add(Duration(seconds: _scrollSeconds));
        final half = DateTime.now().add(Duration(seconds: _scrollSeconds ~/ 2));
        while (DateTime.now().isBefore(end)) {
          // Down the list for the first half, back up for the second.
          final dy = DateTime.now().isBefore(half) ? -900.0 : 900.0;
          await tester.fling(list.first, Offset(0, dy), 3000);
          await tester.pump(const Duration(milliseconds: 1200));
        }
      }

      // (a) Import: the same controller and screen as the UI; only the
      // system file picker is bypassed.
      final feeds = parseOpml(
        Uint8List.fromList(server.opml(_feedCount).codeUnits),
      );
      expect(feeds, hasLength(_feedCount));
      final controller = OpmlImportController(
        repository: container.read(podcastRepositoryProvider),
        feeds: feeds,
        subscribed: const {},
        states: container.read(episodeStateRepositoryProvider),
        coverPreloader: container.read(coverPreloaderProvider),
      );
      final navigator = Navigator.of(
        tester.element(find.byType(NavigationBar)),
        rootNavigator: true,
      );
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(
            builder: (_) => OpmlImportScreen(controller: controller),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await phase('import', () async {
        final done = controller.start();
        await _pumpUntil(
          tester,
          () => controller.phase == OpmlImportPhase.done,
          timeout: const Duration(minutes: 60),
          what: 'the import',
        );
        await done;
      });
      expect(controller.failed, isEmpty, reason: 'every feed imports');
      expect(controller.added, hasLength(_feedCount));
      navigator.pop();
      await tester.pumpAndSettle();

      // (b) First scroll; the cover preload that the import starts is still
      // filling the cache.
      await tester.tap(find.byIcon(Icons.library_music_outlined));
      await tester.pumpAndSettle();
      await phase('scroll_loading_covers', scrollLibrary);

      // (c) Covers cached, an episode playing.
      // Waits for the preload the import started (or runs an empty one).
      await container
          .read(coverPreloaderProvider)
          .preload(const [])
          .timeout(const Duration(minutes: 15));
      final podcast =
          (await container
                  .read(podcastRepositoryProvider)
                  .watchSubscriptions()
                  .first)
              .first;
      await container
          .read(queueAdvancerProvider)
          .playNow(podcast, podcast.episodes.first);
      PlaybackState state() => container.read(episodePlayerProvider).state;
      await _pumpUntil(
        tester,
        () => state().playing && state().position > const Duration(seconds: 2),
        timeout: const Duration(seconds: 60),
        what: 'playback',
      );
      expect(state().error, isNull);
      await phase('scroll_playing', scrollLibrary);
      expect(state().playing, isTrue);

      binding.reportData = {
        'feeds': _feedCount,
        'scrollSeconds': _scrollSeconds,
        'phases': report,
        'summary': summary,
      };
    },
    // testWidgets builds the semantics tree by default; a listener without a
    // screen reader has none, and flushing it was ~27 % of the frame work in
    // the loading-covers scroll (timeline on the emulator).
    semanticsEnabled: false,
    timeout: const Timeout(Duration(minutes: 90)),
  );
}
