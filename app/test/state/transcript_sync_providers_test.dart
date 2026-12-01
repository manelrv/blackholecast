import 'dart:typed_data';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_generated_transcripts.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the transcript screens read of transcript sync (D35): the quota state
/// and where a transcript came from.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  final feed = Uri.parse('https://a.example.com/feed');

  test('the quota state follows the device setting; a transcript made here '
      'is not from another device, a missing one has no info', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);

    final states = <bool>[];
    container.listen(
      transcriptQuotaFullProvider,
      (_, next) => next.whenData(states.add),
      fireImmediately: true,
    );
    await container.read(transcriptQuotaFullProvider.future);
    await db.setTranscriptQuotaFull();
    await pumpEventQueue();
    await db.clearTranscriptQuotaFull();
    await pumpEventQueue();
    expect(states, [false, true, false]);

    await container
        .read(generatedTranscriptsProvider)
        .recordSaved(feed, 'g1', Uint8List.fromList([1, 2, 3]));
    final info = (await container.read(
      generatedTranscriptSyncInfoProvider((feed, 'g2')).future,
    ));
    expect(info, isNull);
    final own = (await container.read(
      generatedTranscriptSyncInfoProvider((feed, 'g1')).future,
    ))!;
    expect(own.fromOtherDevice, isFalse);
    expect(own.downloaded, isTrue);
  });
}
