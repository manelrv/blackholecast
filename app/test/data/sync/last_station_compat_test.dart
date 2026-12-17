import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:blackholecast/data/api/generated/exports.dart';
import 'package:blackholecast/domain/data_export.dart';
import 'package:blackholecast/data/export/archive_import_reader.dart';
import 'package:blackholecast/data/export/export_documents.dart';
import 'package:blackholecast/data/sync/sync_transport.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

class NewServer implements SyncTransport {
  NewServer(this.server, this.value);
  final FakeSyncServer server;
  final Object? value;

  @override
  Future<SyncResponse> sync(String token, SyncRequest request) async {
    final r = await server.sync(token, request);
    final wire = jsonDecode(jsonEncode(r.toJson())) as Map<String, Object?>;
    final changes = wire['changes']! as Map<String, Object?>;
    (changes['settings']! as List).add({
      'key': 'last_station',
      'value': value,
      'device_id': 'other',
      'updated_at': ms(syncEpoch),
    });
    final decoded = decodeSyncResponse(wire);
    expect(decoded.changes.settings.last.value, value);
    return decoded;
  }
}

void main() {
  test('a pull carrying last_station (a station or null) decodes on the wire and keeps the other settings', () async {
    final server = FakeSyncServer(clock: () => syncEpoch);
    for (final value in [
      {
        'id': 's',
        'name': 'S',
        'stream_url': 'https://r.test/live',
        'favicon': null,
        'country_code': null,
        'languages': [],
        'hls': false,
        'played_at': ms(syncEpoch),
      },
      null,
    ]) {
      server.seedSetting(
        'u1',
        key: 'skip_back_seconds',
        value: 30,
        updatedAt: ms(syncEpoch),
      );
      final d = SyncDevice(server, transport: NewServer(server, value));
      await d.sync();
      expect(await d.setting('skip_back_seconds'), '30');
      // An app from before T12 skips the key (SyncEngine._applySetting); this
      // build stores it, which last_station_sync_test.dart covers.
      expect(await d.setting('last_station'), isNotNull);
    }
  });

  test('archive excludes last_station and ignores it on import', () async {
    final d = SyncDevice(FakeSyncServer(clock: () => syncEpoch));
    await d.db.customStatement(
      'INSERT INTO settings (key, value) VALUES (?, ?)',
      ['last_station', 'null'],
    );
    await d.settings.setSkipBack(30);
    final docs = await buildExportDocuments(d.db, syncEpoch);
    final settings = docs['settings.json']!['settings']! as List;
    expect(settings.map((s) => (s as Map)['key']), ['skip_back_seconds']);
    settings.add({
      'key': 'last_station',
      'value': 'null',
      'updatedAt': syncEpoch.toIso8601String(),
      'deviceId': 'other',
    });
    docs['transcripts/index.json'] = {
      'formatVersion': exportFormatVersion,
      'transcripts': [],
    };
    final zip = Archive()..addFile(ArchiveFile.bytes('README.md', [65]));
    for (final e in docs.entries) {
      final bytes = utf8.encode(jsonEncode(e.value));
      zip.addFile(ArchiveFile.bytes(e.key, bytes));
    }
    final dir = await Directory.systemTemp.createTemp('last_station_import');
    addTearDown(() => dir.delete(recursive: true));
    final imported = readDataArchive(
      Uint8List.fromList(ZipEncoder().encode(zip)),
      dir.path,
    );
    expect(
      (imported.changes['settings']! as List).map((s) => (s as Map)['key']),
      ['skip_back_seconds'],
    );
  });
}
