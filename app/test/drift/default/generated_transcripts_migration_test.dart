import 'dart:io';

import 'package:blackholecast/data/chapters/companion_http.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_generated_transcripts.dart';
import 'package:blackholecast/data/transcripts/generated_transcript_store.dart';
import 'package:blackholecast/data/transcripts/transcripts_service.dart';
import 'package:blackholecast/domain/generated_transcript_sync.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_credential_store.dart';
import '../../support/fake_download_manager.dart';
import '../../support/fake_transcript_index.dart';
import 'generated/schema.dart';

/// v17 to v18 (D35, S9 of `odd/tasks/auto-transcription.md`): the table of
/// generated transcript metadata. The migration only creates it; the rows of
/// the transcripts kept before are recorded lazily at start-up (the files are
/// not the database's to read), which this test runs after the migration.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final verifier = SchemaVerifier(GeneratedHelper());

  final feed = Uri.parse('https://a.test/feed');

  test('v17 to v18 adds an empty table and touches nothing else; start-up '
      'then records a row for every transcript kept before', () async {
    final dir = await Directory.systemTemp.createTemp('v18_migration');
    addTearDown(() => dir.delete(recursive: true));
    final store = GeneratedTranscriptStore(
      directory: () async => Directory('${dir.path}/generated_transcripts'),
    );
    // A transcript an earlier build kept: files only.
    await TranscriptsService(
      http: CompanionHttp(
        client: MockClient.streaming(
          (request, _) async =>
              http.StreamedResponse(const Stream.empty(), 404),
        ),
        userAgent: 'test',
      ),
      store: FakeDownloadManager(),
      credentials: FakeCredentialStore(),
      deviceLanguage: () => 'en',
      generated: store,
    ).saveGenerated(
      feed,
      Episode(
        guid: 'g1',
        title: 'E',
        enclosure: Enclosure(url: Uri.parse('https://cdn.test/g1.mp3')),
      ),
      [
        TranscriptSegment(
          start: Duration.zero,
          end: const Duration(seconds: 2),
          text: 'Hola',
        ),
      ],
      language: 'es',
      model: 'standard',
    );

    final schema = await verifier.schemaAt(17);
    final raw = schema.rawDatabase;
    raw.execute(
      'INSERT INTO podcasts (feed_url, title, type, added_at, removed, '
      'updated_at, device_id) VALUES (?, ?, ?, ?, 0, ?, ?)',
      [
        'https://a.test/feed',
        'Podcast',
        'episodic',
        '2026-01-01T00:00:00.000Z',
        '2026-01-01T00:00:00.000Z',
        'dev',
      ],
    );
    raw.execute(
      'INSERT INTO transcript_indexed (feed_url, guid, source, line_count, '
      "file_stamp) VALUES ('https://a.test/feed', 'g1', 'generated', 1, 's')",
    );
    final before = {
      for (final t in ['podcasts', 'transcript_indexed', 'settings'])
        t: raw.select('SELECT * FROM $t').toList(),
    };

    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 18);

    expect(await db.select(db.generatedTranscripts).get(), isEmpty);
    expect(await db.select(db.syncOutbox).get(), isEmpty);
    for (final t in before.keys) {
      expect(
        [
          for (final r in await db.customSelect('SELECT * FROM $t').get())
            r.data,
        ],
        [for (final r in before[t]!) Map<String, Object?>.of(r)],
        reason: t,
      );
    }

    // Start-up (the sync pass of the transcript service) records the rows.
    final service = TranscriptsService(
      http: CompanionHttp(
        client: MockClient.streaming(
          (request, _) async =>
              http.StreamedResponse(const Stream.empty(), 404),
        ),
        userAgent: 'test',
      ),
      store: FakeDownloadManager(),
      credentials: FakeCredentialStore(),
      deviceLanguage: () => 'en',
      index: FakeTranscriptIndex(),
      generated: store,
      ledger: DriftGeneratedTranscripts(db),
    );
    await service.syncGenerated();

    final rows = await db.select(db.generatedTranscripts).get();
    expect(rows, hasLength(1));
    expect(rows.single.id, generatedTranscriptId(feed, 'g1'));
    expect(rows.single.language, 'es');
    expect(rows.single.model, 'standard');
    expect(rows.single.downloaded, isTrue);
    expect(
      rows.single.sha256,
      transcriptSha256((await store.read(feed, 'g1'))!),
    );
    expect(
      [
        for (final r in await db.select(db.syncOutbox).get())
          (r.kind, r.itemKey),
      ],
      [('generated_transcript', generatedTranscriptId(feed, 'g1'))],
    );
  });

  test('v17 to v18 adds auto_transcribe to the podcast settings: every row '
      'keeps its values and follows the general setting', () async {
    final schema = await verifier.schemaAt(17);
    schema.rawDatabase.execute(
      'INSERT INTO podcast_playback_settings (feed_url, speed, '
      'skip_intro_seconds, skip_outro_seconds, trim_level, voice_boost, '
      'skip_sponsor_chapters, updated_at, device_id) VALUES '
      "('https://a.test/feed', 1.5, 30, 15, 'light', 1, 0, "
      "'2026-01-01T00:00:00.000Z', 'dev')",
    );
    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 18);

    final row = await db.select(db.podcastPlaybackSettings).getSingle();
    expect(row.feedUrl, 'https://a.test/feed');
    expect(
      [
        row.speed,
        row.skipIntroSeconds,
        row.skipOutroSeconds,
        row.trimLevel,
        row.voiceBoost,
        row.skipSponsorChapters,
        row.deviceId,
      ],
      [1.5, 30, 15, 'light', true, false, 'dev'],
    );
    expect(row.autoTranscribe, isNull);
    expect(await db.select(db.syncOutbox).get(), isEmpty);
  });

  test('a fresh install creates exactly the v20 schema with an empty '
      'transcript table', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 20);
    expect(await db.select(db.generatedTranscripts).get(), isEmpty);
  });
}
