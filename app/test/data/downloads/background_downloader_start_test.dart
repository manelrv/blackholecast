import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:blackholecast/data/downloads/background_downloader.dart';
import 'package:blackholecast/domain/downloader.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';

/// Records how the dependency is started; nothing touches a platform channel.
class _StartSpy implements FileDownloader {
  final configured = <Object?>[];
  var starts = 0;
  bool? doTrackTasks;
  bool? markDownloadedComplete;
  bool? doRescheduleKilledTasks;
  bool? autoCleanDatabase;
  var updatesListened = false;
  final order = <String>[];

  @override
  Stream<TaskUpdate> get updates {
    order.add('updates');
    updatesListened = true;
    return const Stream.empty();
  }

  @override
  Future<List<(String, String)>> configure({
    dynamic globalConfig,
    dynamic androidConfig,
    dynamic iOSConfig,
    dynamic desktopConfig,
  }) async {
    order.add('configure');
    configured.add(globalConfig);
    return const [];
  }

  @override
  Future<void> start({
    bool doTrackTasks = true,
    bool markDownloadedComplete = true,
    bool doRescheduleKilledTasks = true,
    bool autoCleanDatabase = false,
  }) async {
    order.add('start');
    starts++;
    this.doTrackTasks = doTrackTasks;
    this.markDownloadedComplete = markDownloadedComplete;
    this.doRescheduleKilledTasks = doRescheduleKilledTasks;
    this.autoCleanDatabase = autoCleanDatabase;
  }

  Task? enqueued;

  @override
  Future<bool> enqueue(Task task) async {
    enqueued = task;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  test('start never lets the dependency adopt existing files as complete', () async {
    final spy = _StartSpy();
    final downloader = BackgroundDownloader(downloader: () => spy);
    addTearDown(downloader.dispose);
    await downloader.start();

    expect(spy.starts, 1);
    // background_downloader 9.6.6 would otherwise emit `complete` for any file
    // already at the destination of a tracked, unfinished task (adoption).
    expect(spy.markDownloadedComplete, isFalse);
  });

  test('the other start options are explicit', () async {
    final spy = _StartSpy();
    final downloader = BackgroundDownloader(downloader: () => spy);
    addTearDown(downloader.dispose);
    await downloader.start();
    expect(spy.doTrackTasks, isTrue, reason: 'records survive restarts');
    // The dependency would run a killed task again under the same id and
    // destination (file_downloader.dart rescheduleKilledTasks), which can
    // overwrite a completed copy; the manager recovers lost tasks itself, as
    // fresh attempts.
    expect(spy.doRescheduleKilledTasks, isFalse);
    expect(spy.autoCleanDatabase, isTrue);
  });

  test(
    'it listens to updates before starting and limits concurrency first',
    () async {
      final spy = _StartSpy();
      final downloader = BackgroundDownloader(downloader: () => spy);
      addTearDown(downloader.dispose);
      await downloader.start();
      expect(spy.order, ['updates', 'configure', 'start']);
      expect(spy.configured.single, isNotNull);
    },
  );

  test(
    'only a Windows download runs the TLS hook in its task isolate',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      expect(
        downloadTaskOptionsFor(TargetPlatform.windows)!.beforeTaskStartCallBack,
        same(installWindowsTlsInTaskIsolate),
      );
      for (final platform in TargetPlatform.values) {
        if (platform == TargetPlatform.windows) continue;
        expect(downloadTaskOptionsFor(platform), isNull, reason: '$platform');
      }
      // The hook starts the task and, off Windows, installs nothing.
      final spy = _StartSpy();
      expect(
        await installWindowsTlsInTaskIsolate(
          DownloadTask(url: 'https://a.test/'),
        ),
        isNull,
      );
      expect(HttpOverrides.current, isNull);

      // enqueue follows the running platform (macOS, set above).
      final downloader = BackgroundDownloader(downloader: () => spy);
      addTearDown(downloader.dispose);
      await downloader.enqueue(
        DownloadRequest(
          taskId: 't1',
          url: Uri.parse('https://example.com/a.mp3'),
          fileName: 'a.mp3',
        ),
      );
      expect(spy.enqueued!.options, isNull);
    },
  );
}
