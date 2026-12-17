import 'package:blackholecast/domain/browse_tree.dart';

import 'dart:async';

import 'package:blackholecast/app/background_refresh.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/feed_refresh.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/smart_list_automation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_new_episode_notifier.dart';
import '../support/fake_playback_settings_repository.dart';
import '../support/fake_podcast_repository.dart';

final _now = DateTime.utc(2026, 11, 19, 12);

NewEpisode _episode(
  String podcast,
  String guid, {
  DateTime? publishedAt,
  bool dated = true,
}) => NewEpisode(
  feedUrl: Uri.parse('https://example.com/$podcast.xml'),
  podcastTitle: podcast,
  episode: Episode(
    guid: guid,
    title: guid,
    enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
    publishedAt: dated ? (publishedAt ?? _now) : null,
  ),
);

void main() {
  late FakePodcastRepository repository;
  late FakePlaybackSettingsRepository settings;
  late FakeNewEpisodeNotifier notifier;
  var locale = const Locale('en');

  setUp(() {
    repository = FakePodcastRepository();
    settings = FakePlaybackSettingsRepository(
      const PlaybackSettings(notifyNewEpisodes: true),
    );
    notifier = FakeNewEpisodeNotifier();
    locale = const Locale('en');
  });

  Future<bool> run({
    Future<List<SmartListNewCount>> Function(List<NewEpisode> recent)?
    smartListCounts,
    Duration? listTimeout,
    Future<Set<EpisodeRef>> Function(List<NewEpisode> recent)? archivedRefs,
  }) => runBackgroundRefresh(
    repository: repository,
    settings: settings,
    notifier: notifier,
    now: () => _now,
    locale: () => locale,
    smartListCounts: smartListCounts,
    smartListTimeout: listTimeout ?? const Duration(seconds: 5),
    archivedRefs: archivedRefs,
  );

  void found(List<NewEpisode> episodes, {int failed = 0, int attempted = 0}) {
    repository.refreshAllResult = RefreshSummary(
      newEpisodes: episodes,
      failed: failed,
      attempted: attempted,
    );
  }

  group('archived episodes', () {
    EpisodeRef ref(String podcast, String guid) =>
        EpisodeRef(Uri.parse('https://example.com/$podcast.xml'), guid);

    test('are not counted in the title nor named in the body', () async {
      found([
        _episode('Alpha', 'a1'),
        _episode('Alpha', 'a2'),
        _episode('Bravo', 'b1'),
      ]);
      await run(
        archivedRefs: (_) async => {ref('Alpha', 'a1'), ref('Bravo', 'b1')},
      );
      expect(notifier.shown.single.title, '1 new episode');
      expect(notifier.shown.single.body, 'Alpha');
    });

    test(
      'all archived: nothing is posted and the run still succeeds',
      () async {
        found([_episode('Alpha', 'a1')]);
        expect(
          await run(archivedRefs: (_) async => {ref('Alpha', 'a1')}),
          isTrue,
        );
        expect(notifier.shown, isEmpty);
      },
    );

    test('the same guid in another feed still counts', () async {
      found([_episode('Alpha', 'x'), _episode('Bravo', 'x')]);
      await run(archivedRefs: (_) async => {ref('Alpha', 'x')});
      expect(notifier.shown.single.title, '1 new episode');
      expect(notifier.shown.single.body, 'Bravo');
    });

    test('the lists only see the episodes that count', () async {
      found([_episode('Alpha', 'a1'), _episode('Alpha', 'a2')]);
      List<NewEpisode>? seen;
      await run(
        archivedRefs: (_) async => {ref('Alpha', 'a1')},
        smartListCounts: (recent) async {
          seen = recent;
          return const [];
        },
      );
      expect([for (final e in seen!) e.episode.guid], ['a2']);
    });

    test('a failure reading them leaves the unfiltered notification', () async {
      found([_episode('Alpha', 'a1'), _episode('Alpha', 'a2')]);
      expect(
        await run(archivedRefs: (_) async => throw StateError('db')),
        isTrue,
      );
      expect(notifier.shown.single.title, '2 new episodes');
    });

    test('a read that never ends times out to the unfiltered '
        'notification', () async {
      found([_episode('Alpha', 'a1'), _episode('Alpha', 'a2')]);
      expect(
        await run(
          listTimeout: const Duration(milliseconds: 10),
          archivedRefs: (_) => Completer<Set<EpisodeRef>>().future,
        ),
        isTrue,
      );
      expect(notifier.shown.single.title, '2 new episodes');
    });

    test('the archive read and the list read share one deadline', () async {
      found([_episode('Alpha', 'a1'), _episode('Alpha', 'a2')]);
      await run(
        listTimeout: const Duration(milliseconds: 100),
        archivedRefs: (_) async {
          await Future<void>.delayed(const Duration(milliseconds: 70));
          return {ref('Alpha', 'a1')};
        },
        smartListCounts: (_) async {
          await Future<void>.delayed(const Duration(milliseconds: 70));
          return [const SmartListNewCount('Morning', 1)];
        },
      );
      expect(notifier.shown.single.title, '1 new episode');
      expect(notifier.shown.single.body, 'Alpha');
    });

    test('no time left after the archive read skips the list read', () async {
      found([_episode('Alpha', 'a1'), _episode('Alpha', 'a2')]);
      var asked = false;
      await run(
        listTimeout: const Duration(milliseconds: 10),
        archivedRefs: (_) => Completer<Set<EpisodeRef>>().future,
        smartListCounts: (_) async {
          asked = true;
          return [const SmartListNewCount('Morning', 1)];
        },
      );
      expect(asked, isFalse);
      expect(notifier.shown.single.body, 'Alpha');
    });

    test('the read gets the recent episodes to look up', () async {
      found([_episode('Alpha', 'a1'), _episode('Bravo', 'b1')]);
      List<NewEpisode>? asked;
      await run(
        archivedRefs: (recent) async {
          asked = recent;
          return {};
        },
      );
      expect([for (final e in asked!) e.episode.guid], ['a1', 'b1']);
    });
  });

  test('refreshes every feed once and succeeds', () async {
    expect(await run(), isTrue);
    expect(repository.refreshAllCalls, 1);
    expect(notifier.shown, isEmpty);
  });

  test('posts one grouped notification when the setting is on', () async {
    found([_episode('Alpha', 'a1'), _episode('Alpha', 'a2')]);
    expect(await run(), isTrue);
    expect(notifier.shown, hasLength(1));
    expect(notifier.shown.single.title, '2 new episodes');
    expect(notifier.shown.single.body, 'Alpha');
    expect(notifier.shown.single.channelName, 'New episodes');
  });

  test('one episode carries its opaque id, several carry none', () async {
    found([_episode('Alpha', 'a1')]);
    await run();
    expect(
      notifier.shown.single.payload,
      browseEpisodeId(Uri.parse('https://example.com/Alpha.xml'), 'a1'),
    );
    expect(notifier.shown.single.payload, isNot(contains('a1')));
    expect(notifier.shown.single.payload, isNot(contains('example.com')));

    notifier.shown.clear();
    found([_episode('Alpha', 'a1'), _episode('Alpha', 'a2')]);
    await run();
    expect(notifier.shown.single.payload, isNull);

    notifier.shown.clear();
    found([_episode('Alpha', 'a1'), _episode('Bravo', 'b1')]);
    await run();
    expect(notifier.shown.single.payload, isNull);
  });

  test('a single episode reads in the singular', () async {
    found([_episode('Alpha', 'a1')]);
    await run();
    expect(notifier.shown.single.title, '1 new episode');
  });

  test('names two podcasts, then two and "N more"', () async {
    found([_episode('Alpha', 'a1'), _episode('Bravo', 'b1')]);
    await run();
    expect(notifier.shown.single.body, 'Alpha and Bravo');

    notifier.shown.clear();
    found([
      _episode('Alpha', 'a1'),
      _episode('Bravo', 'b1'),
      _episode('Charlie', 'c1'),
      _episode('Delta', 'd1'),
      _episode('Delta', 'd2'),
    ]);
    await run();
    expect(notifier.shown.single.title, '5 new episodes');
    expect(notifier.shown.single.body, 'Alpha, Bravo and 2 more');
  });

  test('three podcasts read "and 1 more"', () async {
    found([
      _episode('Alpha', 'a1'),
      _episode('Bravo', 'b1'),
      _episode('Charlie', 'c1'),
    ]);
    await run();
    expect(notifier.shown.single.body, 'Alpha, Bravo and 1 more');
  });

  test('posts nothing when the setting is off, but still refreshes', () async {
    await settings.setNotifyNewEpisodes(false);
    found([_episode('Alpha', 'a1')]);
    expect(await run(), isTrue);
    expect(repository.refreshAllCalls, 1);
    expect(notifier.shown, isEmpty);
  });

  test('only episodes of the last 14 days (or undated) count', () async {
    found([
      _episode(
        'Old',
        'o1',
        publishedAt: _now.subtract(const Duration(days: 15)),
      ),
      _episode(
        'Edge',
        'e1',
        publishedAt: _now.subtract(const Duration(days: 14)),
      ),
      _episode('Undated', 'u1', dated: false),
    ]);
    await run();
    expect(notifier.shown.single.title, '2 new episodes');
    expect(notifier.shown.single.body, 'Edge and Undated');
  });

  test('posts nothing when every new episode is too old', () async {
    found([
      _episode(
        'Old',
        'o1',
        publishedAt: _now.subtract(const Duration(days: 30)),
      ),
    ]);
    expect(await run(), isTrue);
    expect(notifier.shown, isEmpty);
  });

  test('is localized to the device language (es, ca)', () async {
    found([_episode('Alpha', 'a1'), _episode('Bravo', 'b1')]);
    locale = const Locale('es', 'ES');
    await run();
    expect(notifier.shown.last.title, '2 episodios nuevos');
    expect(notifier.shown.last.body, 'Alpha y Bravo');
    expect(notifier.shown.last.channelName, 'Episodios nuevos');

    locale = const Locale('ca');
    await run();
    expect(notifier.shown.last.title, '2 episodis nous');
    expect(notifier.shown.last.body, 'Alpha i Bravo');
    expect(notifier.shown.last.channelName, 'Episodis nous');
  });

  test('an unsupported language falls back to English', () async {
    found([_episode('Alpha', 'a1')]);
    locale = const Locale('fr');
    await run();
    expect(notifier.shown.single.title, '1 new episode');
  });

  test('a failing refresh returns false and posts nothing', () async {
    repository.refreshGate = Future<void>.error(StateError('db closed'));
    expect(await run(), isFalse);
    expect(notifier.shown, isEmpty);
  });

  test('a failing notifier returns false without throwing', () async {
    found([_episode('Alpha', 'a1')]);
    notifier.showFailure = StateError('no channel');
    expect(await run(), isFalse);
  });

  test('a run where every feed failed (offline) reports failure', () async {
    found([], failed: 3, attempted: 3);
    expect(await run(), isFalse);
    expect(notifier.shown, isEmpty);
  });

  test('some feeds failing still succeeds and notifies the rest', () async {
    found([_episode('Alpha', 'a1')], failed: 1, attempted: 2);
    expect(await run(), isTrue);
    expect(notifier.shown, hasLength(1));
  });

  test('future-dated items are rejected; both window edges are kept', () async {
    found([
      _episode(
        'Future',
        'f1',
        publishedAt: _now.add(const Duration(seconds: 1)),
      ),
      _episode('Now', 'n1', publishedAt: _now),
      _episode(
        'Edge',
        'e1',
        publishedAt: _now.subtract(const Duration(days: 14)),
      ),
      _episode(
        'TooOld',
        'o1',
        publishedAt: _now.subtract(const Duration(days: 14, seconds: 1)),
      ),
    ]);
    await run();
    expect(notifier.shown.single.title, '2 new episodes');
    expect(notifier.shown.single.body, 'Now and Edge');
  });

  test('only future-dated items: nothing is posted', () async {
    found([
      _episode('Future', 'f1', publishedAt: _now.add(const Duration(days: 2))),
    ]);
    expect(await run(), isTrue);
    expect(notifier.shown, isEmpty);
  });

  test('two feeds with the same title are two podcasts', () async {
    NewEpisode same(String feed, String guid) => NewEpisode(
      feedUrl: Uri.parse('https://example.com/$feed.xml'),
      podcastTitle: 'Same Title',
      episode: _episode('x', guid).episode,
    );
    found([same('one', 'a'), same('two', 'b'), same('one', 'c')]);
    await run();
    expect(notifier.shown.single.title, '3 new episodes');
    expect(notifier.shown.single.body, 'Same Title and Same Title');
  });

  test('one feed with several episodes is named once', () async {
    found([_episode('Alpha', 'a1'), _episode('Alpha', 'a2')]);
    await run();
    expect(notifier.shown.single.body, 'Alpha');
  });

  group('smart lists in the notification', () {
    Future<List<SmartListNewCount>> Function(List<NewEpisode>) counts(
      List<SmartListNewCount> value,
    ) =>
        (_) async => value;

    test('one list is folded into the body, the title still counts every '
        'new episode', () async {
      found([
        _episode('Alpha', 'a1'),
        _episode('Alpha', 'a2'),
        _episode('Bravo', 'b1'),
      ]);
      await run(
        smartListCounts: counts([const SmartListNewCount('Morning', 2)]),
      );
      expect(notifier.shown.single.title, '3 new episodes');
      expect(notifier.shown.single.body, 'Alpha and Bravo · 2 in Morning');
    });

    test('a single new episode in a list reads "1 in <List>"', () async {
      found([_episode('Alpha', 'a1')]);
      await run(
        smartListCounts: counts([const SmartListNewCount('Morning', 1)]),
      );
      expect(notifier.shown.single.body, 'Alpha · 1 in Morning');
    });

    test('two lists, then two and "N more"', () async {
      found([_episode('Alpha', 'a1')]);
      await run(
        smartListCounts: counts([
          const SmartListNewCount('Morning', 2),
          const SmartListNewCount('Evening', 1),
        ]),
      );
      expect(
        notifier.shown.single.body,
        'Alpha · 2 in Morning and 1 in Evening',
      );
      await run(
        smartListCounts: counts([
          const SmartListNewCount('A', 2),
          const SmartListNewCount('B', 1),
          const SmartListNewCount('C', 4),
          const SmartListNewCount('D', 4),
        ]),
      );
      expect(notifier.shown.last.body, 'Alpha · 2 in A, 1 in B and 2 more');
    });

    test(
      'only the episodes inside the notification window reach the lists',
      () async {
        found([
          _episode('Alpha', 'fresh'),
          _episode(
            'Alpha',
            'old',
            publishedAt: _now.subtract(const Duration(days: 30)),
          ),
        ]);
        List<NewEpisode>? seen;
        await run(
          smartListCounts: (recent) async {
            seen = recent;
            return const [];
          },
        );
        expect([for (final e in seen!) e.episode.guid], ['fresh']);
      },
    );

    test('the global switch off posts nothing, lists included', () async {
      await settings.setNotifyNewEpisodes(false);
      found([_episode('Alpha', 'a1')]);
      var asked = false;
      await run(
        smartListCounts: (_) async {
          asked = true;
          return [const SmartListNewCount('Morning', 1)];
        },
      );
      expect(notifier.shown, isEmpty);
      expect(asked, isFalse);
    });

    test(
      'a list lookup that fails still posts the plain notification',
      () async {
        found([_episode('Alpha', 'a1')]);
        expect(
          await run(smartListCounts: (_) async => throw StateError('db')),
          isTrue,
        );
        expect(notifier.shown.single.body, 'Alpha');
      },
    );

    test('a slow list evaluation times out: the plain notification', () async {
      found([_episode('Alpha', 'a1')]);
      expect(
        await run(
          listTimeout: const Duration(milliseconds: 20),
          smartListCounts: (_) => Completer<List<SmartListNewCount>>().future,
        ),
        isTrue,
      );
      expect(notifier.shown.single.body, 'Alpha');
    });

    test('no list matches leave the text as it was', () async {
      found([_episode('Alpha', 'a1')]);
      await run(smartListCounts: counts(const []));
      expect(notifier.shown.single.body, 'Alpha');
    });

    test('is localized (es, ca) with plurals', () async {
      found([_episode('Alpha', 'a1')]);
      locale = const Locale('es');
      await run(
        smartListCounts: counts([
          const SmartListNewCount('Mañana', 2),
          const SmartListNewCount('Tarde', 1),
        ]),
      );
      expect(notifier.shown.last.body, 'Alpha · 2 en Mañana y 1 en Tarde');
      locale = const Locale('ca');
      await run(
        smartListCounts: counts([
          const SmartListNewCount('Matí', 2),
          const SmartListNewCount('Tarda', 1),
        ]),
      );
      expect(notifier.shown.last.body, 'Alpha · 2 a Matí i 1 a Tarda');
    });
  });
}
