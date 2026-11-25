import 'package:blackholecast/data/background/background_refresh_entry.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/feed_refresh.dart';
import 'package:blackholecast/domain/podcast.dart';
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

  Future<void> archive(
    AppDatabase db,
    String feed,
    String guid, {
    bool archived = true,
  }) => db
      .into(db.episodeArchive)
      .insert(
        EpisodeArchiveCompanion.insert(
          feedUrl: feed,
          guid: guid,
          archived: Value(archived),
          updatedAt: DateTime.utc(2026, 5, 1),
          deviceId: 'other-device',
        ),
      );

  NewEpisode recent(String guid, {String feed = 'https://example.com/feed'}) =>
      NewEpisode(
        feedUrl: Uri.parse(feed),
        podcastTitle: 'Podcast',
        episode: Episode(
          guid: guid,
          title: guid,
          enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid')),
        ),
      );

  test('archivedRefsFromDatabase lists the archived episodes only', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await archive(db, 'https://example.com/feed', 'a');
    await archive(db, 'https://example.com/feed', 'b', archived: false);
    await archive(db, 'https://example.com/feed', 'c');
    expect(
      await archivedRefsFromDatabase(db, [
        recent('a'),
        recent('b'),
        recent('c'),
      ]),
      {
        EpisodeRef(Uri.parse('https://example.com/feed'), 'a'),
        EpisodeRef(Uri.parse('https://example.com/feed'), 'c'),
      },
    );
  });

  test('archivedRefsFromDatabase only returns the recent guids', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await archive(db, 'https://example.com/feed', 'a');
    await archive(db, 'https://example.com/feed', 'old');
    expect(await archivedRefsFromDatabase(db, [recent('a')]), {
      EpisodeRef(Uri.parse('https://example.com/feed'), 'a'),
    });
    expect(await archivedRefsFromDatabase(db, const []), isEmpty);
  });

  test(
    'archivedRefsFromDatabase skips a stored URL that does not parse',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await archive(db, 'http://[bad', 'a');
      await archive(db, 'https://example.com/feed', 'b');
      expect(await archivedRefsFromDatabase(db, [recent('a'), recent('b')]), {
        EpisodeRef(Uri.parse('https://example.com/feed'), 'b'),
      });
    },
  );
}
