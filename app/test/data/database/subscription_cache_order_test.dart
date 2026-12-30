import 'dart:async';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _ReadSnapshots extends QueryInterceptor {
  bool armed = false;
  int count = 0;
  final entered = List.generate(2, (_) => Completer<void>());
  final release = List.generate(2, (_) => Completer<void>());

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String sql,
    List<Object?> args,
  ) async {
    final rows = await super.runSelect(executor, sql, args);
    final upper = sql.toUpperCase();
    if (armed &&
        upper.contains('"EPISODES"') &&
        upper.contains(' IN (') &&
        upper.contains('ORDER BY') &&
        count < 2) {
      final i = count++;
      entered[i].complete();
      await release[i].future;
    }
    return rows;
  }
}

void main() {
  test('a shared older batch cannot replace a feed fetched at a newer signature', () async {
    final gate = _ReadSnapshots();
    final db = AppDatabase(NativeDatabase.memory().interceptWith(gate));
    addTearDown(db.close);
    addTearDown(() {
      for (final c in gate.release) {
        if (!c.isCompleted) c.complete();
      }
    });
    final changed = Uri.parse('https://example.test/changed');
    final stable = Uri.parse('https://example.test/stable');
    var changedGuid = 'old';
    final repo = DriftPodcastRepository(
      db,
      FeedFetcher(
        userAgent: 'test',
        client: MockClient((r) async {
          final guid = r.url == changed ? changedGuid : 'stable';
          return http.Response(
            '<rss version="2.0"><channel>'
            '<title>${r.url == changed ? 'Alpha' : 'Zulu'}</title>'
            '<item><title>$guid</title><guid>$guid</guid>'
            '<enclosure url="https://example.test/$guid.mp3" type="audio/mpeg"/>'
            '</item></channel></rss>',
            200,
          );
        }),
      ),
    );
    await repo.subscribe(changed);
    await repo.subscribe(stable);
    gate.armed = true;
    final preRefresh = repo.watchSubscriptions().first;
    await gate.entered[0].future.timeout(const Duration(seconds: 3));
    changedGuid = 'new';
    await repo.refresh(changed);
    final afterRefresh = repo.watchSubscriptions().first;
    await gate.entered[1].future.timeout(const Duration(seconds: 3));
    final overlapping = repo.watchSubscriptions().first;
    await pumpEventQueue();
    for (final c in gate.release) {
      c.complete();
    }
    final result = await Future.wait([preRefresh, afterRefresh, overlapping]);
    expect(result[0].first.episodes.single.guid, 'old');
    expect(result[1].first.episodes.single.guid, 'new');
    expect(result[2].first.episodes.single.guid, 'new');
  });
}
