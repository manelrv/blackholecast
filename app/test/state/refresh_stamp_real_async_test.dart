import 'dart:async';
import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/domain/feed_refresh.dart';
import 'package:blackholecast/domain/podcast_repository.dart';
import 'package:blackholecast/state/feed_refresh_controller.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

class _PausedMarker extends QueryInterceptor {
  final entered = Completer<void>();
  final resume = Completer<void>();

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String sql,
    List<Object?> args,
  ) async {
    if (!entered.isCompleted && args.contains('last_full_refresh')) {
      entered.complete();
      await resume.future;
      throw StateError('settings read failed');
    }
    return super.runSelect(executor, sql, args);
  }
}

class _Repository implements PodcastRepository {
  int calls = 0;
  @override
  Future<RefreshSummary> refreshAll({
    void Function(RefreshProgress)? onProgress,
  }) async {
    calls++;
    return const RefreshSummary(newEpisodes: [], failed: 0);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('a real async settings failure releases the refresh gate; a pending read does not block a forced refresh', () async {
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    final interceptor = _PausedMarker();
    final db = AppDatabase(
      NativeDatabase.createInBackground(File('${dir.path}/test.sqlite'))
          .interceptWith(interceptor),
    );
    addTearDown(db.close);
    addTearDown(() {
      if (!interceptor.resume.isCompleted) interceptor.resume.complete();
    });
    final repo = _Repository();
    final controller = FeedRefreshController(
      repo,
      stampStore: SettingsRefreshStampStore(db),
    );
    final automatic = controller.refreshAll(onlyIfStale: true);
    await interceptor.entered.future.timeout(const Duration(seconds: 3));
    expect(repo.calls, 0);
    await controller.refreshAll().timeout(const Duration(seconds: 3));
    expect(repo.calls, 1);
    interceptor.resume.complete();
    await automatic.timeout(const Duration(seconds: 3));
    await FeedRefreshController(
      repo,
      stampStore: SettingsRefreshStampStore(db),
    ).refreshAll(onlyIfStale: true).timeout(const Duration(seconds: 3));
    expect(repo.calls, 2);
  });
}
