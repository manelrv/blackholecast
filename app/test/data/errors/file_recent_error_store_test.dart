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
      await store.record(
        source: ErrorSource.app,
        kind: 'StateError',
        code: 'E$i',
      );
    }
    final recent = await store.recent();
    expect(recent, hasLength(maxRecentErrors));
    expect(recent.first.code, 'E24');
    expect(recent.last.code, 'E5');
    final stored = jsonDecode(file().readAsStringSync()) as List;
    expect(stored, hasLength(maxRecentErrors));
  });

  test('drops entries of 7 days or older, on read and on write', () async {
    await store.record(source: ErrorSource.app, kind: 'StateError');
    clock = clock.add(const Duration(days: 6, hours: 23));
    await store.record(source: ErrorSource.app, kind: 'FormatException');
    expect((await store.recent()).map((e) => e.kind), [
      'FormatException',
      'StateError',
    ]);
    clock = clock.add(const Duration(hours: 1));
    // Read: Old is exactly 7 days old and goes.
    expect((await store.recent()).map((e) => e.kind), ['FormatException']);
    // Write: the file loses it too.
    await store.record(source: ErrorSource.player, kind: 'TypeError');
    final stored = jsonDecode(file().readAsStringSync()) as List;
    expect(stored.map((e) => (e as Map)['k']), [
      'FormatException',
      'TypeError',
    ]);
  });

  test(
    'an unreadable file counts as empty and the next write replaces it',
    () async {
      for (final junk in ['not json', '{"a":1}', '[1, "x", {"t": 5}]', '']) {
        file().writeAsStringSync(junk);
        expect(await store.recent(), isEmpty, reason: junk);
        expect(file().readAsStringSync(), '[]', reason: 'purged: $junk');
      }
      file().writeAsStringSync('not json');
      await store.record(source: ErrorSource.app, kind: 'StateError');
      expect((await store.recent()).single.kind, 'StateError');
    },
  );

  test('a bad entry is skipped and its neighbours kept', () async {
    file().writeAsStringSync(
      jsonEncode([
        {'t': clock.toIso8601String(), 's': 'app', 'k': 'StateError'},
        {'t': 'yesterday', 's': 'app', 'k': 'FormatException'},
        {'t': clock.toIso8601String(), 's': 'cloud', 'k': 'TypeError'},
      ]),
    );
    expect((await store.recent()).map((e) => e.kind), ['StateError']);
  });

  test('a directory that cannot be resolved never throws', () async {
    final broken = FileRecentErrorStore(
      directory: () async => throw const FileSystemException('no folder'),
      now: () => clock,
    );
    await broken.record(source: ErrorSource.app, kind: 'StateError');
    expect(await broken.recent(), isEmpty);
  });

  test('writes made together are all kept, in order', () async {
    await Future.wait([
      for (var i = 0; i < 10; i++)
        store.record(source: ErrorSource.app, kind: 'StateError', code: 'E$i'),
    ]);
    expect((await store.recent()).map((e) => e.code).toList().reversed, [
      for (var i = 0; i < 10; i++) 'E$i',
    ]);
  });

  test('free text given to record never reaches the file', () async {
    await store.record(
      source: ErrorSource.player,
      kind: 'PlayerException http://x.test/a.mp3',
      code: '5 /private/file',
    );
    final stored = file().readAsStringSync();
    final entry = (jsonDecode(stored) as List).single as Map;
    expect(entry['k'], 'Other');
    expect(entry.containsKey('c'), isFalse);
    expect(stored, isNot(contains('x.test')));
  });

  test('a malformed kind is not turned into a reportable token', () async {
    file().writeAsStringSync(
      jsonEncode([
        {'t': clock.toIso8601String(), 's': 'app', 'k': 'Bearer abc.def-123'},
        {'t': clock.toIso8601String(), 's': 'app', 'k': 'https://x.test/a'},
        {'t': clock.toIso8601String(), 's': 'app', 'k': 'FormatException'},
        {
          't': clock.toIso8601String(),
          's': 'player',
          'k': 'PlayerException',
          'c': 'a b',
        },
        {'t': 'nope', 's': 'app', 'k': 'StateError'},
      ]),
    );
    expect((await store.recent()).map((e) => e.kind), ['FormatException']);
  });

  test('a kind outside the allowlist is recorded as Other', () async {
    await store.record(source: ErrorSource.app, kind: 'Bearer');
    expect((await store.recent()).single.kind, 'Other');
  });

  test(
    'an entry exactly 7 days old is gone from the file after a read',
    () async {
      await store.record(source: ErrorSource.app, kind: 'StateError');
      clock = clock.add(recentErrorsMaxAge);
      expect(await store.recent(), isEmpty);
      expect(jsonDecode(file().readAsStringSync()), isEmpty);
    },
  );

  test('a future-dated entry (clock rolled back) is dropped and purged, one '
      'minute of skew is allowed', () async {
    file().writeAsStringSync(
      jsonEncode([
        {
          't': clock.add(const Duration(minutes: 1)).toIso8601String(),
          's': 'app',
          'k': 'StateError',
        },
        {
          't': clock.add(const Duration(minutes: 2)).toIso8601String(),
          's': 'app',
          'k': 'FormatException',
        },
      ]),
    );
    expect((await store.recent()).map((e) => e.kind), ['StateError']);
    expect(
      (jsonDecode(file().readAsStringSync()) as List).map(
        (e) => (e as Map)['k'],
      ),
      ['StateError'],
    );
  });

  test('the file lives in the folder given, and the copy an earlier version '
      'left in the other folder is deleted', () async {
    final old = Directory.systemTemp.createTempSync('recent_errors_old');
    addTearDown(() => old.deleteSync(recursive: true));
    File('${old.path}/${FileRecentErrorStore.fileName}')
        .writeAsStringSync('[]');
    File('${old.path}/${FileRecentErrorStore.fileName}.tmp')
        .writeAsStringSync('[]');
    final moved = FileRecentErrorStore(
      directory: () async => dir,
      legacyDirectory: () async => old,
      now: () => clock,
    );
    await moved.record(source: ErrorSource.app, kind: 'StateError');
    expect(file().existsSync(), isTrue);
    expect(old.listSync(), isEmpty);
  });

  test('the legacy folder being the same folder deletes nothing', () async {
    final same = FileRecentErrorStore(
      directory: () async => dir,
      legacyDirectory: () async => dir,
      now: () => clock,
    );
    await same.record(source: ErrorSource.app, kind: 'StateError');
    expect((await same.recent()).single.kind, 'StateError');
  });

  test(
    'a time that only parses by normalization is dropped and purged',
    () async {
      file().writeAsStringSync(
        jsonEncode([
          {'t': '2026-12-23T23:60:00.000Z', 's': 'app', 'k': 'StateError'},
          {'t': '2026-12-23T09:30:00.000Z', 's': 'app', 'k': 'FormatException'},
          {'t': '2026-12-23T09:30:00Z', 's': 'app', 'k': 'TypeError'},
        ]),
      );
      expect((await store.recent()).map((e) => e.kind), ['FormatException']);
      expect(
        (jsonDecode(file().readAsStringSync()) as List).map(
          (e) => (e as Map)['k'],
        ),
        ['FormatException'],
      );
    },
  );

  test(
    'reading alone deletes the copy an earlier version left behind',
    () async {
      final old = Directory.systemTemp.createTempSync('recent_errors_old');
      addTearDown(() => old.deleteSync(recursive: true));
      File('${old.path}/${FileRecentErrorStore.fileName}')
          .writeAsStringSync('[]');
      final moved = FileRecentErrorStore(
        directory: () async => dir,
        legacyDirectory: () async => old,
        now: () => clock,
      );
      expect(await moved.recent(), isEmpty);
      expect(old.listSync(), isEmpty);
    },
  );
}
