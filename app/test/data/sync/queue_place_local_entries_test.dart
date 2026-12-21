import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/sync/queue_projection.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:flutter_test/flutter_test.dart';

/// The rule of `QueueProjection.placeLocalEntries`: a run of files stays
/// after the entry that synced before it; runs whose anchor is gone fall back
/// to their old index without ever splitting another run.
void main() {
  const feed = 'https://a.example.com/feed';
  (String, String) e(String g) => (feed, g);
  (String, String) l(String g) => (localFilesFeedUrlText, g);

  List<QueueItemRow> old(List<(String, String)> keys) => [
    for (final (i, k) in keys.indexed)
      QueueItemRow(
        feedUrl: k.$1,
        guid: k.$2,
        position: i,
        addedAt: DateTime.utc(2026),
      ),
  ];

  List<String> place(
    List<(String, String)> before,
    List<(String, String)> merged,
  ) => [
    for (final k in QueueProjection.placeLocalEntries(old(before), merged))
      k.$2,
  ];

  test('consecutive files stay together after their anchor', () {
    expect(
      place([e('g1'), l('A'), l('B'), e('g2')], [e('g2'), e('g1'), e('g3')]),
      ['g2', 'g1', 'A', 'B', 'g3'],
    );
  });

  test('a file that led the queue still leads it', () {
    expect(place([l('A'), e('g1')], [e('g2')]), ['A', 'g2']);
  });

  test('a run whose anchor is gone does not split a surviving run', () {
    expect(
      place(
        [e('g1'), l('A'), l('B'), e('g2'), l('C')],
        [e('g3'), e('g4'), e('g5'), e('g1')],
      ),
      ['g3', 'g4', 'g5', 'g1', 'A', 'B', 'C'],
    );
  });

  test('all anchors gone: each run at its old index, in the old order', () {
    expect(place([e('g1'), l('A'), e('g2'), l('B')], [e('g3')]), [
      'g3',
      'A',
      'B',
    ]);
    expect(
      place([e('g1'), l('A'), l('B'), e('g2'), l('C')], [e('g3'), e('g4')]),
      ['g3', 'A', 'B', 'g4', 'C'],
    );
  });

  test('an empty remote queue keeps every file, in order', () {
    expect(place([l('A'), e('g1'), l('B')], const []), ['A', 'B']);
  });

  test('without files the remote order is what comes out', () {
    expect(place([e('g1'), e('g2')], [e('g2'), e('g3')]), ['g2', 'g3']);
  });
}
