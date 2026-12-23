import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/data/errors/file_recent_error_store.dart';
import 'package:blackholecast/domain/recent_errors.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late DateTime clock;
  late FileRecentErrorStore store;

  FileRecentErrorStore make() =>
      FileRecentErrorStore(directory: () async => dir, now: () => clock);

  File file() => File('${dir.path}/${FileRecentErrorStore.fileName}');

  setUp(() {
    dir = Directory.systemTemp.createTempSync('recent_errors_test');
    clock = DateTime.utc(2026, 12, 23, 10, 0);
    store = make();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('starts empty, with no file', () async {
    expect(await store.recent(), isEmpty);
    expect(file().existsSync(), isFalse);
  });

  test('records entries and returns them newest first, in UTC', () async {
    await store.record(source: ErrorSource.player, kind: 'AudioConnectionLost');
    clock = clock.add(const Duration(minutes: 3));
    await store.record(
      source: ErrorSource.player,
      kind: 'PlayerException',
      code: '0',
    );
    clock = clock.add(const Duration(minutes: 3));
    await store.record(source: ErrorSource.app, kind: 'FormatException');
    final recent = await store.recent();
    expect(recent.map((e) => '${e.source.name} ${e.kind} ${e.code}'), [
      'app FormatException null',
      'player PlayerException 0',
      'player AudioConnectionLost null',
    ]);
    expect(recent.first.time, DateTime.utc(2026, 12, 23, 10, 6));
    expect(recent.first.time.isUtc, isTrue);
  });

  test(
    'a second object over the same file reads what the first wrote',
    () async {
      await store.record(source: ErrorSource.app, kind: 'StateError');
      expect((await make().recent()).single.kind, 'StateError');
    },
  );

  test('keeps only the last 20 entries', () async {
    for (var i = 0; i < 25; i++) {
      clock = clock.add(const Duration(minutes: 1));
      await store.record(source: ErrorSource.app, kind: 'E$i');
    }
    final recent = await store.recent();
    expect(recent, hasLength(maxRecentErrors));
    expect(recent.first.kind, 'E24');
    expect(recent.last.kind, 'E5');
    final stored = jsonDecode(file().readAsStringSync()) as List;
    expect(stored, hasLength(maxRecentErrors));
  });

  test('drops entries of 7 days or older, on read and on write', () async {
    await store.record(source: ErrorSource.app, kind: 'Old');
    clock = clock.add(const Duration(days: 6, hours: 23));
    await store.record(source: ErrorSource.app, kind: 'Fresh');
    expect((await store.recent()).map((e) => e.kind), ['Fresh', 'Old']);
    clock = clock.add(const Duration(hours: 1));
    // Read: Old is exactly 7 days old and goes.
    expect((await store.recent()).map((e) => e.kind), ['Fresh']);
    // Write: the file loses it too.
    await store.record(source: ErrorSource.player, kind: 'New');
    final stored = jsonDecode(file().readAsStringSync()) as List;
    expect(stored.map((e) => (e as Map)['k']), ['Fresh', 'New']);
  });

  test(
    'an unreadable file counts as empty and the next write replaces it',
    () async {
      for (final junk in ['not json', '{"a":1}', '[1, "x", {"t": 5}]', '']) {
        file().writeAsStringSync(junk);
        expect(await store.recent(), isEmpty, reason: junk);
      }
      file().writeAsStringSync('not json');
      await store.record(source: ErrorSource.app, kind: 'Fine');
      expect((await store.recent()).single.kind, 'Fine');
    },
  );

  test('a bad entry is skipped and its neighbours kept', () async {
    file().writeAsStringSync(
      jsonEncode([
        {'t': clock.toIso8601String(), 's': 'app', 'k': 'Good'},
        {'t': 'yesterday', 's': 'app', 'k': 'BadTime'},
        {'t': clock.toIso8601String(), 's': 'cloud', 'k': 'BadSource'},
      ]),
    );
    expect((await store.recent()).map((e) => e.kind), ['Good']);
  });

  test('a directory that cannot be resolved never throws', () async {
    final broken = FileRecentErrorStore(
      directory: () async => throw const FileSystemException('no folder'),
      now: () => clock,
    );
    await broken.record(source: ErrorSource.app, kind: 'X');
    expect(await broken.recent(), isEmpty);
  });

  test('writes made together are all kept, in order', () async {
    await Future.wait([
      for (var i = 0; i < 10; i++)
        store.record(source: ErrorSource.app, kind: 'E$i'),
    ]);
    expect((await store.recent()).map((e) => e.kind).toList().reversed, [
      for (var i = 0; i < 10; i++) 'E$i',
    ]);
  });

  test('what is stored has no URL, path or free text characters', () async {
    await store.record(
      source: ErrorSource.player,
      kind: 'PlayerException http://x.test/a.mp3',
      code: '5 /private/file',
    );
    final stored = file().readAsStringSync();
    final entry = (jsonDecode(stored) as List).single as Map;
    expect(entry['k'], matches(RegExp(r'^[A-Za-z0-9_$]+$')));
    expect(entry['c'], matches(RegExp(r'^[A-Za-z0-9_-]+$')));
  });
}
