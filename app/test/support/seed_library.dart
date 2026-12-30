import 'package:blackholecast/data/database/app_database.dart';
import 'package:drift/drift.dart' show Value;

/// Stores [feeds] podcasts with [perFeed] episodes each straight into [db]
/// (no feed parsing), the descriptions [descriptionBytes] long. The feed URLs
/// are `https://seed.example.com/<i>`.
Future<void> seedLibrary(
  AppDatabase db, {
  required int feeds,
  required int perFeed,
  int descriptionBytes = 1200,
  DateTime? now,
}) async {
  final at = now ?? DateTime.utc(2026, 12, 30, 12);
  final text = 'x' * descriptionBytes;
  await db.batch((b) {
    for (var i = 0; i < feeds; i++) {
      final url = 'https://seed.example.com/$i';
      b.insert(
        db.podcasts,
        PodcastsCompanion.insert(
          feedUrl: url,
          title: 'Podcast ${i.toString().padLeft(4, '0')}',
          type: 'episodic',
          addedAt: at,
          updatedAt: at,
          deviceId: 'd',
        ),
      );
      b.insertAll(db.episodes, [
        for (var e = 0; e < perFeed; e++)
          EpisodesCompanion.insert(
            feedUrl: url,
            guid: 'g$i-$e',
            feedIndex: e,
            title: 'Episode $e of $i',
            description: Value(text),
            enclosureUrl: 'https://cdn.example.com/$i/$e.mp3',
            type: 'full',
            publishedAt: Value(at.subtract(Duration(days: e))),
          ),
      ]);
    }
  });
}
