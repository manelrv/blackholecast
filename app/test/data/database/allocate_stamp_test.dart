import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// The allocator of every local stamp: the corrected clock, after this
/// installation's last stamp, and after the stored stamp of the item replaced.
void main() {
  late AppDatabase db;
  final clock = DateTime.utc(2026, 5, 1, 8);
  final t0 = clock.millisecondsSinceEpoch;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
  });

  DateTime at(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  int ms(DateTime t) => t.millisecondsSinceEpoch;

  test('a new item is stamped from the corrected clock', () async {
    await db
        .into(db.settings)
        .insert(
          SettingsCompanion(
            key: const Value(SyncKeys.clockOffsetMs),
            value: const Value('1500'),
          ),
        );
    expect(ms(await db.allocateStamp(clock)), t0 + 1500);
  });

  test('two stamps in one millisecond still order', () async {
    final first = await db.allocateStamp(clock);
    final second = await db.allocateStamp(clock);
    expect(ms(first), t0);
    expect(ms(second), t0 + 1);
    expect(await db.lastStamp(), t0 + 1);
  });

  test('a stored stamp ahead of the clock is beaten by 1 ms, and the floor '
      'stays with that item: the last stamp keeps the clock', () async {
    final stamp = await db.allocateStamp(clock, after: at(t0 + 30000));
    expect(ms(stamp), t0 + 30001);
    expect(await db.lastStamp(), t0);
    // Another item is not pushed ahead by it.
    expect(ms(await db.allocateStamp(clock)), t0 + 1);
  });

  test('the event time is the clock-based one, without the floor', () async {
    final both = await db.allocateStampAt(clock, after: at(t0 + 30000));
    expect(ms(both.stamp), t0 + 30001);
    expect(ms(both.time), t0);
  });

  test('a stored stamp equal to the clock is beaten too', () async {
    expect(ms(await db.allocateStamp(clock, after: at(t0))), t0 + 1);
  });

  test('a stored stamp behind the clock changes nothing', () async {
    expect(ms(await db.allocateStamp(clock, after: at(t0 - 5000))), t0);
  });

  test('stamps never go backwards: an old stored stamp does not lower the '
      'last one', () async {
    await db.allocateStamp(clock);
    final next = await db.allocateStamp(clock, after: at(t0 - 1));
    expect(ms(next), t0 + 1);
    expect(ms(await db.allocateStamp(clock)), t0 + 2);
  });

  test('a second edit of the same item never gets a lower stamp', () async {
    final first = await db.allocateStamp(clock, after: at(t0 + 30000));
    final second = await db.allocateStamp(clock, after: first);
    expect(ms(second), t0 + 30002);
  });
}
