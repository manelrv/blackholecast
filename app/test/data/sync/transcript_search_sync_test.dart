import 'package:blackholecast/data/database/transcript_search_index.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// The transcript index (T1 of `odd/tasks/transcripts.md`, S4) follows a
/// subscription that another device removed.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final feed = Uri.parse('https://a.example.com/feed');
  late FakeSyncServer server;
  late SyncDevice a;
  late SyncDevice b;
  late DateTime truth;

  setUp(() {
    truth = syncEpoch;
    server = FakeSyncServer(clock: () => truth);
    a = SyncDevice(server);
    b = SyncDevice(server);
  });

  void tick() {
    const by = Duration(minutes: 1);
    truth = truth.add(by);
    a.now = a.now.add(by);
    b.now = b.now.add(by);
  }

  Future<List<String>> lines(SyncDevice d) async => [
    for (final r
        in await d.db
            .customSelect(
              'SELECT DISTINCT guid FROM transcript_lines ORDER BY guid',
            )
            .get())
      r.read<String>('guid'),
  ];

  test('a remote unsubscribe removes the transcript lines', () async {
    await a.podcasts.subscribe(feed);
    await a.sync();
    await b.sync();
    final index = DriftTranscriptIndex(b.db);
    const text = Transcript(
      synced: true,
      segments: [TranscriptSegment(start: Duration.zero, text: 'hola')],
    );
    await index.replace(feed, 'g1', text);
    await index.replace(feed, 'g2', text);
    expect(await lines(b), ['g1', 'g2']);

    tick();
    await a.podcasts.unsubscribe(feed);
    await a.sync();
    tick();
    await b.sync();
    expect(await lines(b), isEmpty);
    expect(await index.entry(feed, 'g1'), isNull);
  });
}
