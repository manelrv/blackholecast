import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_bookmark_repository.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late DriftBookmarkRepository bookmarks;
  late DateTime now;

  final feed = Uri.parse('https://a.example.com/feed');
  final otherFeed = Uri.parse('https://b.example.com/feed');

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime.utc(2026, 5, 1, 8);
    bookmarks = DriftBookmarkRepository(db, clock: () => now);
  });
  tearDown(() => db.close());

  Future<Set<(String, String)>> outbox() async => {
    for (final r in await db.select(db.syncOutbox).get()) (r.kind, r.itemKey),
  };

  Future<List<Bookmark>> all([String query = '']) =>
      bookmarks.watchAll(query: query).first;

  Future<Bookmark> add({
    String? feedUrl,
    String guid = 'ep-1',
    int positionMs = 61000,
    String note = '',
  }) => bookmarks.add(
    feedUrl: feedUrl ?? feed.toString(),
    guid: guid,
    positionMs: positionMs,
    note: note,
  );

  Future<void> expectRefused(
    Future<Object?> Function() call,
    BookmarkIssue issue,
  ) async {
    final rowsBefore = await db.select(db.bookmarks).get();
    final outboxBefore = await outbox();
    final stampBefore = await db.lastStamp();
    await expectLater(
      call(),
      throwsA(
        isA<InvalidBookmarkException>().having(
          (e) => e.issues,
          'issues',
          contains(issue),
        ),
      ),
    );
    expect(await db.select(db.bookmarks).get(), rowsBefore);
    expect(await outbox(), outboxBefore);
    expect(await db.lastStamp(), stampBefore);
  }

  test('no bookmarks: empty, nothing queued', () async {
    expect(await all(), isEmpty);
    expect(await bookmarks.watchForEpisode(feed, 'ep-1').first, isEmpty);
    expect(await outbox(), isEmpty);
  });

  test('add stores an instant bookmark with a stamp and queues it', () async {
    final b = await add();
    expect(
      b.id,
      matches(RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$')),
    );
    expect(b.feedUrl, feed);
    expect(b.guid, 'ep-1');
    expect(b.position, const Duration(milliseconds: 61000));
    expect(b.note, '');
    expect(b.createdAt, now);
    expect(await all(), [b]);
    final row = await db.select(db.bookmarks).getSingle();
    expect(row.id, b.id);
    expect(row.feedUrl, feed.toString());
    expect(row.guid, 'ep-1');
    expect(row.positionMs, 61000);
    expect(row.note, '');
    expect(row.removed, isFalse);
    expect(row.createdAt.isAtSameMomentAs(now), isTrue);
    expect(row.updatedAt.isAtSameMomentAs(now), isTrue);
    expect(row.deviceId, await db.deviceId());
    expect(await outbox(), {(SyncKind.bookmark, b.id)});
  });

  test('add keeps a note given with it', () async {
    final b = await add(note: 'great point\nabout\ttabs');
    expect(b.note, 'great point\nabout\ttabs');
  });

  test('position 0 and 2^53-1 are accepted', () async {
    await add(positionMs: 0);
    await add(positionMs: 9007199254740991);
    expect(await all(), hasLength(2));
  });

  test('a negative or too large position is refused, nothing stored', () async {
    await expectRefused(() => add(positionMs: -1), BookmarkIssue.position);
    await expectRefused(
      () => add(positionMs: 9007199254740992),
      BookmarkIssue.position,
    );
  });

  test('a note of 1000 characters counted as runes is accepted', () async {
    final b = await add(note: '😀' * 1000);
    expect(b.note.runes.length, 1000);
    expect(b.note.length, 2000);
  });

  test('a note of 1001 characters is refused as given', () async {
    await expectRefused(() => add(note: 'a' * 1001), BookmarkIssue.note);
    await expectRefused(() => add(note: '😀' * 1001), BookmarkIssue.note);
  });

  test('control characters other than LF, CR and tab are refused', () async {
    for (final c in [
      '\u0000',
      '\u0008',
      '\u000b',
      '\u001b',
      '\u007f',
      '\u0085',
    ]) {
      await expectRefused(() => add(note: 'a${c}b'), BookmarkIssue.note);
    }
    final ok = await add(note: 'a\nb\rc\td');
    expect(ok.note, 'a\nb\rc\td');
  });

  test('a note is never trimmed or normalised', () async {
    final b = await add(note: '  spaced  \n');
    expect(b.note, '  spaced  \n');
    expect((await db.select(db.bookmarks).getSingle()).note, '  spaced  \n');
  });

  test('a bad feed URL or GUID is refused', () async {
    await expectRefused(
      () => add(feedUrl: 'ftp://a.example.com/feed'),
      BookmarkIssue.feedUrl,
    );
    await expectRefused(
      () => add(feedUrl: 'https://u:p@a.example.com/feed'),
      BookmarkIssue.feedUrl,
    );
    await expectRefused(() => add(guid: ''), BookmarkIssue.guid);
    await expectRefused(() => add(guid: 'a\u0000b'), BookmarkIssue.guid);
    await expectRefused(() => add(guid: 'g' * 1025), BookmarkIssue.guid);
  });

  test('setNote replaces the note, restamps and queues', () async {
    final b = await add();
    now = now.add(const Duration(minutes: 1));
    await bookmarks.setNote(b.id, 'remember this');
    expect(await all(), [b.copyWith(note: 'remember this')]);
    final row = await db.select(db.bookmarks).getSingle();
    expect(row.updatedAt.isAtSameMomentAs(now), isTrue);
    expect(row.createdAt.isAtSameMomentAs(b.createdAt), isTrue);
    expect(await outbox(), {(SyncKind.bookmark, b.id)});
  });

  test('setNote can clear the note', () async {
    final b = await add(note: 'x');
    await bookmarks.setNote(b.id, '');
    expect((await all()).single.note, '');
  });

  test('an invalid note leaves the stored bookmark and outbox alone', () async {
    final b = await add(note: 'keep');
    await db.customStatement('DELETE FROM sync_outbox');
    await expectRefused(
      () => bookmarks.setNote(b.id, 'a' * 1001),
      BookmarkIssue.note,
    );
    await expectRefused(
      () => bookmarks.setNote(b.id, 'a\u0000'),
      BookmarkIssue.note,
    );
    expect((await all()).single.note, 'keep');
  });

  test('the same note or an unknown id changes nothing', () async {
    final b = await add(note: 'same');
    await db.customStatement('DELETE FROM sync_outbox');
    final stamp = await db.lastStamp();
    await bookmarks.setNote(b.id, 'same');
    await bookmarks.setNote('3f2504e0-4f89-41d3-9a0c-0305e82c3301', 'x');
    expect(await outbox(), isEmpty);
    expect(await db.lastStamp(), stamp);
  });

  test('delete leaves a tombstone, hides it and queues it', () async {
    final b = await add(note: 'gone');
    await db.customStatement('DELETE FROM sync_outbox');
    now = now.add(const Duration(minutes: 1));
    await bookmarks.delete(b.id);
    expect(await all(), isEmpty);
    expect(await bookmarks.watchForEpisode(feed, 'ep-1').first, isEmpty);
    final row = await db.select(db.bookmarks).getSingle();
    expect(row.removed, isTrue);
    expect(row.note, 'gone');
    expect(row.updatedAt.isAtSameMomentAs(now), isTrue);
    expect(await outbox(), {(SyncKind.bookmark, b.id)});
  });

  test('deleting twice or an unknown id changes nothing', () async {
    final b = await add();
    await bookmarks.delete(b.id);
    await db.customStatement('DELETE FROM sync_outbox');
    final stamp = await db.lastStamp();
    await bookmarks.delete(b.id);
    await bookmarks.delete('3f2504e0-4f89-41d3-9a0c-0305e82c3301');
    expect(await outbox(), isEmpty);
    expect(await db.lastStamp(), stamp);
  });

  test('setNote on a deleted bookmark is ignored', () async {
    final b = await add(note: 'old');
    await bookmarks.delete(b.id);
    await bookmarks.setNote(b.id, 'new');
    expect((await db.select(db.bookmarks).getSingle()).note, 'old');
    expect(await all(), isEmpty);
  });

  test('restore brings a deleted bookmark back and queues it', () async {
    final b = await add(note: 'back');
    await bookmarks.delete(b.id);
    await db.customStatement('DELETE FROM sync_outbox');
    now = now.add(const Duration(minutes: 1));
    await bookmarks.restore(b.id);
    expect(await all(), [b]);
    final row = await db.select(db.bookmarks).getSingle();
    expect(row.removed, isFalse);
    expect(row.updatedAt.isAtSameMomentAs(now), isTrue);
    expect(await outbox(), {(SyncKind.bookmark, b.id)});
  });

  test('restoring a live or unknown bookmark changes nothing', () async {
    final b = await add();
    await db.customStatement('DELETE FROM sync_outbox');
    await bookmarks.restore(b.id);
    await bookmarks.restore('3f2504e0-4f89-41d3-9a0c-0305e82c3301');
    expect(await outbox(), isEmpty);
  });

  test('watchForEpisode: that episode only, by position', () async {
    final late = await add(positionMs: 90000);
    now = now.add(const Duration(seconds: 1));
    final early = await add(positionMs: 5000);
    await add(guid: 'ep-2', positionMs: 1);
    await add(feedUrl: otherFeed.toString(), positionMs: 2);
    expect(await bookmarks.watchForEpisode(feed, 'ep-1').first, [early, late]);
  });

  test('watchAll: newest first, deleted excluded', () async {
    final first = await add(guid: 'a');
    now = now.add(const Duration(minutes: 1));
    final second = await add(guid: 'b');
    now = now.add(const Duration(minutes: 1));
    final third = await add(guid: 'c');
    await bookmarks.delete(second.id);
    expect(await all(), [third, first]);
  });

  test('watchAll with a query searches the notes, ignoring case', () async {
    final a = await add(guid: 'a', note: 'Remember the Milk');
    now = now.add(const Duration(minutes: 1));
    await add(guid: 'b', note: 'other');
    now = now.add(const Duration(minutes: 1));
    final c = await add(guid: 'c', note: 'milk again');
    await add(guid: 'd');
    expect(await all('MILK'), [c, a]);
    expect(await all('nothing'), isEmpty);
    expect(await all(''), hasLength(4));
  });

  test('watchAll with a query ignores accents on both sides', () async {
    final a = await add(guid: 'a', note: 'La escóbula de la brújula');
    now = now.add(const Duration(minutes: 1));
    final b = await add(guid: 'b', note: 'cafe con leche');
    await add(guid: 'c', note: 'other');
    expect(await all('escobula'), [a]);
    expect(await all('BRÚJULA'), [a]);
    expect(await all('café'), [b]);
  });

  test('watchAll emits again after a change', () async {
    final stream = bookmarks.watchAll();
    final emitted = <int>[];
    final sub = stream.listen((l) => emitted.add(l.length));
    await pumpEventQueue();
    await add();
    await pumpEventQueue();
    await sub.cancel();
    expect(emitted, [0, 1]);
  });

  test('a feed URL is checked as given: an empty userinfo marker is refused, '
      'nothing is stored', () async {
    await expectRefused(
      () => add(feedUrl: 'https://@a.example.com/feed'),
      BookmarkIssue.feedUrl,
    );
    expect(await db.select(db.bookmarks).get(), isEmpty);
    expect(await outbox(), isEmpty);
  });

  test('Go-valid feed URLs are accepted: escaped UTF-8 host, raw '
      'non-breaking space in the path', () async {
    for (final url in [
      'https://%C3%A9.example/rss',
      'https://a.example.com/a\u00a0b',
    ]) {
      final b = await add(feedUrl: url, guid: url);
      expect(b.guid, url);
    }
    expect(await outbox(), hasLength(2));
  });

  test('a feed URL alias finds the bookmark of the same episode', () async {
    final b = await add(feedUrl: 'HTTPS://A.EXAMPLE.COM:443/feed');
    expect(await bookmarks.watchForEpisode(feed, 'ep-1').first, [b]);
  });
}
