import 'dart:io';

import 'package:blackholecast/app/bootstrap.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/state/radio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import '../data/database/drift_queue_repository_test.dart' show subscribeAll;
import '../support/fake_downloader.dart';
import '../support/fake_episode_player.dart';

const a = RadioStation(
  id: 'a',
  name: 'KEXP',
  streamUrl: 'https://radio.test/a',
  favicon: 'https://radio.test/logo.png',
);
const b = RadioStation(
  id: 'b',
  name: 'Other',
  streamUrl: 'https://radio.test/b',
);
final episode = Episode(
  guid: liveItemOf(a).$2.guid,
  title: 'Podcast episode',
  enclosure: Enclosure(url: Uri.parse('https://feed.test/episode.mp3')),
);
final podcast = Podcast(
  feedUrl: Uri.parse('https://feed.test/rss'),
  title: 'Podcast',
  episodes: [episode],
);
const elapsed = Duration(seconds: 12);
Future<void> settle() => Future<void>.delayed(Duration.zero);

Future<ProviderContainer> launch(
  AppDatabase db,
  Directory dir,
  FakeEpisodePlayer player,
) async {
  final container = ProviderContainer(
    overrides: await bootstrapAudio(
      database: db,
      createPlayer: (_, _, _) => player,
      downloader: FakeDownloader(dir.path),
      initService: (_) async => throw StateError('no audio service in probe'),
      setUpSession: (_) async {},
      createClient: () => MockClient(
        (r) async => throw StateError('unexpected network request: ${r.url}'),
      ),
    ),
  );
  container.read(lastStationTrackerProvider);
  await container.read(lastStationProvider.future);
  return container;
}

/// S4.8, D49: a station that played last is offered after a restart even
/// when a podcast's switch-away position save landed just after it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'switch-away podcast position save does not outrank the station on restart',
    () async {
      final dir = await Directory.systemTemp.createTemp('t11');
      final file = File('${dir.path}/device.sqlite');
      addTearDown(() => dir.delete(recursive: true));
      final db = AppDatabase(NativeDatabase(file));
      await subscribeAll(db, [podcast]);
      final one = FakeEpisodePlayer();
      final c = await launch(db, dir, one);
      final tracker = c.read(listeningProgressProvider);
      await one.play(podcast, episode);
      one.emit(one.state.copyWith(position: elapsed));
      await settle();
      await tracker.flush();
      one.emit(
        one.state.copyWith(position: elapsed + const Duration(seconds: 1)),
      );
      await settle();
      c.read(stationTapProvider)(a);
      await settle();
      await tracker.flush();
      c.dispose();
      await one.dispose();
      await db.close();
      final reopened = AppDatabase(NativeDatabase(file));
      addTearDown(reopened.close);
      final two = FakeEpisodePlayer();
      addTearDown(two.dispose);
      final next = await launch(reopened, dir, two);
      addTearDown(next.dispose);
      next.listen(resumeStationProvider, (_, _) {});
      next.listen(continueListeningProvider, (_, _) {});
      await next.read(startedEpisodesProvider.future);
      await next.read(subscriptionsProvider.future);
      expect(
        next.read(continueListeningProvider).first.position,
        elapsed + const Duration(seconds: 1),
      );
      expect(next.read(resumeStationProvider), a);
    },
  );
}
