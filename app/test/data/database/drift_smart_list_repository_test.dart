import 'dart:convert';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_smart_list_repository.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late DriftSmartListRepository lists;
  late DateTime now;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime.utc(2026, 5, 1, 8);
    lists = DriftSmartListRepository(db, clock: () => now);
  });
  tearDown(() => db.close());

  Future<Set<(String, String)>> outbox() async => {
    for (final r in await db.select(db.syncOutbox).get()) (r.kind, r.itemKey),
  };

  Future<List<SmartList>> all() => lists.watchAll().first;

  Future<SmartList> make([String name = 'Morning']) => lists.create(
    name: name,
    colour: SmartListColour.sage,
    definition: const SmartListDefinition(limit: 10),
  );

  test('no lists: empty, nothing queued', () async {
    expect(await all(), isEmpty);
    expect(await outbox(), isEmpty);
    expect(await lists.get('3f2504e0-4f89-41d3-9a0c-0305e82c3301'), isNull);
  });

  test('create stores the list with a UUID, a stamp and queues it', () async {
    final list = await make('  Morning  ');
    expect(list.id, matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect(list.isValid, isTrue);
    expect(list.name, 'Morning');
    expect(await all(), [list]);
    expect(await lists.get(list.id), list);
    final row = await db.select(db.smartLists).getSingle();
    expect(row.id, list.id);
    expect(row.name, 'Morning');
    expect(row.colour, 'sage');
    expect(row.removed, isFalse);
    expect(row.updatedAt.isAtSameMomentAs(now), isTrue);
    expect(row.deviceId, await db.deviceId());
    expect(
      SmartListDefinition.fromJson(jsonDecode(row.definitionJson)),
      list.definition,
    );
    expect(await outbox(), {(SyncKind.smartList, list.id)});
  });

  test('create normalizes the definition', () async {
    final list = await lists.create(
      name: 'N',
      colour: SmartListColour.mist,
      definition: const SmartListDefinition(
        podcasts: ['HTTPS://A.Example:443/f.xml#x'],
        includeWords: [' word '],
      ),
    );
    expect(list.definition.podcasts, ['https://a.example/f.xml']);
    expect(list.definition.includeWords, ['word']);
  });

  test('create refuses an invalid list: nothing stored or queued', () async {
    await expectLater(
      lists.create(
        name: '',
        colour: SmartListColour.mist,
        definition: const SmartListDefinition(limit: 0),
      ),
      throwsA(
        isA<InvalidSmartListException>().having((e) => e.issues, 'issues', {
          SmartListIssue.name,
          SmartListIssue.limit,
        }),
      ),
    );
    expect(await db.select(db.smartLists).get(), isEmpty);
    expect(await outbox(), isEmpty);
    expect(await db.lastStamp(), 0);
  });

  test('create refuses a definition over the server size limit (review '
      'R1-001): nothing stored or queued', () async {
    final urls = [
      for (var i = 0; i < 400; i++)
        'https://feeds.example.com/${'p' * 150}/show-$i.xml',
    ];
    await expectLater(
      lists.create(
        name: 'Big',
        colour: SmartListColour.mist,
        definition: SmartListDefinition(podcasts: urls),
      ),
      throwsA(
        isA<InvalidSmartListException>().having(
          (e) => e.issues,
          'issues',
          contains(SmartListIssue.tooLarge),
        ),
      ),
    );
    expect(await db.select(db.smartLists).get(), isEmpty);
    expect(await outbox(), isEmpty);
  });

  // Input the server would refuse is refused as given, never repaired
  // (verifier): each case on create and on update.
  const url = 'https://example.test/';
  final invalid = <(String, String, SmartListDefinition, SmartListIssue)>[
    (
      'leading newline',
      '\nname',
      const SmartListDefinition(),
      SmartListIssue.name,
    ),
    (
      'credentials',
      'ok',
      const SmartListDefinition(podcasts: ['https://user:pass@example.test/f']),
      SmartListIssue.podcasts,
    ),
    (
      'empty userinfo',
      'ok',
      const SmartListDefinition(podcasts: ['https://@example.test/f']),
      SmartListIssue.podcasts,
    ),
    (
      'U+00A0 in URL',
      'ok',
      const SmartListDefinition(podcasts: ['${url}x\u00a0y']),
      SmartListIssue.podcasts,
    ),
    (
      'U+2003 in URL',
      'ok',
      const SmartListDefinition(podcasts: ['${url}x\u2003y']),
      SmartListIssue.podcasts,
    ),
    (
      'U+0085 in URL',
      'ok',
      const SmartListDefinition(podcasts: ['${url}x\u0085y']),
      SmartListIssue.podcasts,
    ),
    (
      'U+009F in URL',
      'ok',
      const SmartListDefinition(podcasts: ['${url}x\u009fy']),
      SmartListIssue.podcasts,
    ),
    (
      'escape in host',
      'ok',
      const SmartListDefinition(podcasts: ['https://a%2Fb.test/rss']),
      SmartListIssue.podcasts,
    ),
    (
      'malformed escape',
      'ok',
      const SmartListDefinition(podcasts: ['${url}f%zz']),
      SmartListIssue.podcasts,
    ),
    (
      'duplicate states',
      'ok',
      const SmartListDefinition(
        states: [SmartListState.played, SmartListState.played],
      ),
      SmartListIssue.states,
    ),
    (
      'empty include word',
      'ok',
      const SmartListDefinition(includeWords: ['']),
      SmartListIssue.words,
    ),
    (
      'blank exclude word',
      'ok',
      const SmartListDefinition(excludeWords: ['  ']),
      SmartListIssue.words,
    ),
  ];
  for (final (label, name, definition, issue) in invalid) {
    test('create and update refuse as given, not repaired: $label', () async {
      final good = await make('Good');
      await (db.delete(db.syncOutbox)).go();
      final stamp = await db.lastStamp();
      final rows = await db.select(db.smartLists).get();
      Matcher refused() => throwsA(
        isA<InvalidSmartListException>().having(
          (e) => e.issues,
          'issues',
          contains(issue),
        ),
      );
      await expectLater(
        lists.create(
          name: name,
          colour: SmartListColour.sky,
          definition: definition,
        ),
        refused(),
      );
      await expectLater(
        lists.update(good.copyWith(name: name, definition: definition)),
        refused(),
      );
      expect(await db.select(db.smartLists).get(), rows);
      expect(await lists.get(good.id), good);
      expect(await outbox(), isEmpty);
      expect(await db.lastStamp(), stamp);
    });
  }

  test('valid input is still normalized on create and update', () async {
    final list = await make();
    const messy = SmartListDefinition(
      podcasts: ['HTTPS://A.Example:443/a%20b.xml#x'],
      includeWords: [' word ', 'word'],
    );
    final created = await lists.create(
      name: '  Padded  ',
      colour: SmartListColour.sky,
      definition: messy,
    );
    expect(created.name, 'Padded');
    expect(created.definition.podcasts, ['https://a.example/a%20b.xml']);
    expect(created.definition.includeWords, ['word']);
    await lists.update(list.copyWith(definition: messy));
    expect((await lists.get(list.id))!.definition.includeWords, ['word']);
  });

  test('lists come by name, case-insensitive, then id', () async {
    await make('beta');
    await make('Alpha');
    await make('Charlie');
    expect([for (final l in await all()) l.name], ['Alpha', 'beta', 'Charlie']);
  });

  test('update replaces the fields, stamps again and queues', () async {
    final list = await make();
    now = DateTime.utc(2026, 5, 2);
    await lists.update(
      list.copyWith(
        name: 'Evening',
        colour: SmartListColour.rose,
        definition: const SmartListDefinition(
          sort: SmartListSort.longest,
          states: [SmartListState.played],
        ),
      ),
    );
    final back = (await lists.get(list.id))!;
    expect(back.name, 'Evening');
    expect(back.colour, SmartListColour.rose);
    expect(back.definition.sort, SmartListSort.longest);
    final row = await db.select(db.smartLists).getSingle();
    expect(row.updatedAt.isAtSameMomentAs(now), isTrue);
    expect(await all(), hasLength(1));
  });

  test('update of an equal list changes nothing: no stamp, no queue', () async {
    final list = await make();
    await (db.delete(db.syncOutbox)).go();
    final stamp = await db.lastStamp();
    await lists.update(list);
    expect(await db.lastStamp(), stamp);
    expect(await outbox(), isEmpty);
  });

  test('update refuses an invalid list and keeps the stored one', () async {
    final list = await make();
    await (db.delete(db.syncOutbox)).go();
    await expectLater(
      lists.update(list.copyWith(name: 'x' * 81)),
      throwsA(isA<InvalidSmartListException>()),
    );
    expect((await lists.get(list.id))!.name, 'Morning');
    expect(await outbox(), isEmpty);
  });

  test('update of an unknown list is ignored', () async {
    await lists.update(
      const SmartList(
        id: '3f2504e0-4f89-41d3-9a0c-0305e82c3301',
        name: 'Ghost',
        colour: SmartListColour.sky,
        definition: SmartListDefinition(),
      ),
    );
    expect(await db.select(db.smartLists).get(), isEmpty);
    expect(await outbox(), isEmpty);
  });

  test(
    'delete is a tombstone with the full definition, stamped and queued',
    () async {
      final list = await make();
      await (db.delete(db.syncOutbox)).go();
      now = DateTime.utc(2026, 5, 3);
      await lists.delete(list.id);
      expect(await all(), isEmpty);
      expect(await lists.get(list.id), isNull);
      final row = await db.select(db.smartLists).getSingle();
      expect(row.removed, isTrue);
      expect(row.name, 'Morning');
      expect(
        SmartListDefinition.fromJson(jsonDecode(row.definitionJson)),
        list.definition,
      );
      expect(row.updatedAt.isAtSameMomentAs(now), isTrue);
      expect(await outbox(), {(SyncKind.smartList, list.id)});
    },
  );

  test('delete of an unknown or deleted list changes nothing', () async {
    final list = await make();
    await lists.delete(list.id);
    await (db.delete(db.syncOutbox)).go();
    final stamp = await db.lastStamp();
    await lists.delete(list.id);
    await lists.delete('3f2504e0-4f89-41d3-9a0c-0305e82c3302');
    expect(await db.lastStamp(), stamp);
    expect(await outbox(), isEmpty);
  });

  test('update of a deleted list is ignored', () async {
    final list = await make();
    await lists.delete(list.id);
    await lists.update(list.copyWith(name: 'Back'));
    expect(await all(), isEmpty);
    expect((await db.select(db.smartLists).getSingle()).removed, isTrue);
  });

  test('watchAll emits after each change', () async {
    final seen = <List<String>>[];
    final sub = lists.watchAll().listen(
      (l) => seen.add([for (final x in l) x.name]),
    );
    await pumpEventQueue();
    final a = await make('A');
    await pumpEventQueue();
    await lists.update(a.copyWith(name: 'B'));
    await pumpEventQueue();
    await lists.delete(a.id);
    await pumpEventQueue();
    await sub.cancel();
    expect(seen, [
      <String>[],
      ['A'],
      ['B'],
      <String>[],
    ]);
  });

  test('a stored row that cannot be read is left out', () async {
    final list = await make();
    await db.customStatement(
      "UPDATE smart_lists SET definition_json = '{bad' WHERE id = '${list.id}'",
    );
    expect(await all(), isEmpty);
    expect(await lists.get(list.id), isNull);
  });
}
