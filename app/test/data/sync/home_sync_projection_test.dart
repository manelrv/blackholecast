import 'dart:async';

import 'package:blackholecast/domain/continue_listening.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

void main() {
  test(
    'Home projection updates for a pulled start, completion and removal',
    () async {
      final a = SyncDevice(FakeSyncServer());
      final b = SyncDevice(a.server);
      final feed = Uri.parse('https://feeds.example/old.xml');
      await a.podcasts.subscribe(feed); // fixture episodes are undated
      await a.sync();
      await b.sync();
      final home = StreamIterator(a.podcasts.watchHomePodcasts());
      addTearDown(home.cancel);
      Future<List<Podcast>> next() async {
        expect(
          await home.moveNext().timeout(const Duration(seconds: 5)),
          isTrue,
        );
        return home.current;
      }

      expect((await next()).single.episodes, isEmpty);
      b.now = b.now.add(const Duration(seconds: 1));
      await b.states.savePosition(feed, 'g1', const Duration(seconds: 10));
      await b.sync();
      await a.sync();
      final started = await next();
      expect(started.single.episodes.map((e) => e.guid), ['g1']);
      expect(
        continueListening(
          await a.states.watchStarted().first,
          started,
        ).single.position,
        const Duration(seconds: 10),
      );
      b.now = b.now.add(const Duration(seconds: 1));
      await b.states.markPlayed(feed, 'g1');
      await b.sync();
      await a.sync();
      expect((await next()).single.episodes, isEmpty);
      expect(await a.states.watchStarted().first, isEmpty);
      b.now = b.now.add(const Duration(seconds: 1));
      await b.podcasts.unsubscribe(feed);
      await b.sync();
      await a.sync();
      expect(await next(), isEmpty);
      expect(await a.outbox(), isEmpty);
    },
  );
}
