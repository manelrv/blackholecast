import 'dart:async';

import 'package:blackholecast/domain/listening_stats.dart';

/// [ListeningStatsRepository] double for accumulator and widget tests:
/// records every [add] call, can fail, and serves a fixed [stats] answer.
class FakeListeningStatsRepository implements ListeningStatsRepository {
  FakeListeningStatsRepository([this.stats = const ListeningStats()]);

  /// Every successful [add], in order (one list per call).
  final batches = <List<StatsIncrement>>[];

  /// Every [add] call, failed ones included.
  var addCalls = 0;

  /// Thrown by [add] while set.
  Object? addError;

  /// What [watch] emits.
  ListeningStats stats;

  /// When set, answers [watch] instead of [stats].
  ListeningStats Function(StatsRange range, StatsBucket bucket)? statsFor;

  /// The ranges asked for, in order.
  final watched = <(StatsRange, StatsBucket)>[];

  /// Everything added so far, summed per `(day, feed URL)` in milliseconds:
  /// `[listened, speedSaved, skipSaved]`.
  Map<(String, Uri), List<int>> get totals {
    final out = <(String, Uri), List<int>>{};
    for (final i in batches.expand((b) => b)) {
      final t = out.putIfAbsent((i.day, i.feedUrl), () => [0, 0, 0]);
      t[0] += i.listened.inMilliseconds;
      t[1] += i.speedSaved.inMilliseconds;
      t[2] += i.skipSaved.inMilliseconds;
    }
    return out;
  }

  /// Everything added so far as trim saved, per `(day, feed URL)` in ms.
  Map<(String, Uri), int> get trimTotals {
    final out = <(String, Uri), int>{};
    for (final i in batches.expand((b) => b)) {
      out.update(
        (i.day, i.feedUrl),
        (v) => v + i.trimSaved.inMilliseconds,
        ifAbsent: () => i.trimSaved.inMilliseconds,
      );
    }
    return out;
  }

  @override
  Future<void> add(Iterable<StatsIncrement> increments) async {
    addCalls++;
    final error = addError;
    if (error != null) throw error;
    batches.add(List.of(increments));
  }

  @override
  Stream<ListeningStats> watch(
    StatsRange range, {
    StatsBucket bucket = StatsBucket.day,
  }) {
    watched.add((range, bucket));
    return Stream.value(statsFor?.call(range, bucket) ?? stats);
  }
}
