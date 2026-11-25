import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late DriftEpisodeStateRepository states;
  final a = Uri.parse('https://A.example.com:443/feed');
  final b = Uri.parse('https://b.example.com/feed');

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    states = DriftEpisodeStateRepository(db, clock: () => DateTime.utc(2026));
  });
  tearDown(() => db.close());

  test('watchAll: empty, then every feed with archive merged, live', () async {
    final seen = <Map<EpisodeRef, EpisodeState>>[];
    final sub = states.watchAll().listen(seen.add);
    await pumpEventQueue();
    expect(seen.last, isEmpty);

    await states.savePosition(a, 'g1', const Duration(seconds: 40));
    await states.markPlayed(b, 'g2');
    await states.archive(b, 'g3'); // archived without any state row
    await states.archive(a, 'g1');
    await pumpEventQueue();
    final map = seen.last;
    expect(map, hasLength(3));
    expect(map[EpisodeRef(a, 'g1')]!.position, const Duration(seconds: 40));
    expect(map[EpisodeRef(a, 'g1')]!.archived, isTrue);
    expect(map[EpisodeRef(b, 'g2')]!.played, isTrue);
    expect(map[EpisodeRef(b, 'g2')]!.archived, isFalse);
    expect(map[EpisodeRef(b, 'g3')], const EpisodeState(archived: true));

    await states.unarchive(b, 'g3');
    await pumpEventQueue();
    expect(seen.last.containsKey(EpisodeRef(b, 'g3')), isFalse);
    await sub.cancel();
  });
}
