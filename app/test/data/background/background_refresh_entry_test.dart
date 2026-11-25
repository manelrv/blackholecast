import 'package:blackholecast/data/background/background_refresh_entry.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _Db extends AppDatabase {
  _Db({this.closeFails = false}) : super(NativeDatabase.memory());
  final bool closeFails;
  var closeCalls = 0;

  @override
  Future<void> close() async {
    closeCalls++;
    await super.close();
    if (closeFails) throw StateError('close failed');
  }
}

class _Client extends http.BaseClient {
  _Client({this.closeFails = false});
  final bool closeFails;
  var closeCalls = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      throw UnimplementedError();

  @override
  void close() {
    closeCalls++;
    if (closeFails) throw StateError('close failed');
  }
}

void main() {
  test('a good run returns the result and closes both', () async {
    final db = _Db();
    final client = _Client();
    expect(
      await executeBackgroundRefresh(
        openDatabase: () => db,
        createClient: () => client,
        run: (_, _) async => true,
      ),
      isTrue,
    );
    expect(db.closeCalls, 1);
    expect(client.closeCalls, 1);
  });

  test('a run that reports failure stays false', () async {
    expect(
      await executeBackgroundRefresh(
        openDatabase: _Db.new,
        createClient: _Client.new,
        run: (_, _) async => false,
      ),
      isFalse,
    );
  });

  test('a database that cannot open returns false', () async {
    final client = _Client();
    expect(
      await executeBackgroundRefresh(
        openDatabase: () => throw StateError('no database'),
        createClient: () => client,
        run: (_, _) async => true,
      ),
      isFalse,
    );
  });

  test(
    'a client that cannot be created returns false and closes the db',
    () async {
      final db = _Db();
      expect(
        await executeBackgroundRefresh(
          openDatabase: () => db,
          createClient: () => throw StateError('no client'),
          run: (_, _) async => true,
        ),
        isFalse,
      );
      expect(db.closeCalls, 1);
    },
  );

  test('a throwing run returns false and still cleans up', () async {
    final db = _Db();
    final client = _Client();
    expect(
      await executeBackgroundRefresh(
        openDatabase: () => db,
        createClient: () => client,
        run: (_, _) async => throw StateError('boom'),
      ),
      isFalse,
    );
    expect(db.closeCalls, 1);
    expect(client.closeCalls, 1);
  });

  test('a client close that throws does not leak the database', () async {
    final db = _Db();
    expect(
      await executeBackgroundRefresh(
        openDatabase: () => db,
        createClient: () => _Client(closeFails: true),
        run: (_, _) async => true,
      ),
      isFalse,
    );
    expect(db.closeCalls, 1);
  });

  test('a database close that throws returns false, client closed', () async {
    final client = _Client();
    expect(
      await executeBackgroundRefresh(
        openDatabase: () => _Db(closeFails: true),
        createClient: () => client,
        run: (_, _) async => true,
      ),
      isFalse,
    );
    expect(client.closeCalls, 1);
  });

  test('archivedRefsFromDatabase lists the archived episodes only', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final at = DateTime.utc(2026, 5, 1);
    for (final (guid, archived) in [('a', true), ('b', false), ('c', true)]) {
      await db
          .into(db.episodeArchive)
          .insert(
            EpisodeArchiveCompanion.insert(
              feedUrl: 'https://example.com/feed',
              guid: guid,
              archived: Value(archived),
              updatedAt: at,
              deviceId: 'other-device',
            ),
          );
    }
    expect(await archivedRefsFromDatabase(db), {
      EpisodeRef(Uri.parse('https://example.com/feed'), 'a'),
      EpisodeRef(Uri.parse('https://example.com/feed'), 'c'),
    });
  });
}
