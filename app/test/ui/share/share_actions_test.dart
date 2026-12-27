import 'dart:async';

import 'package:blackholecast/domain/feed_credentials.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/domain/share_link.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/state/share.dart';
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/player/player_screen.dart';
import 'package:blackholecast/ui/podcast/podcast_screen.dart';
import 'package:blackholecast/ui/share/share_button.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_credential_store.dart';
import '../../support/fake_episode_player.dart';
import '../../support/fake_opml_files.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_share_api.dart';
import '../../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));
final alpha = podcastOf(
  'Alpha',
  episodes: [
    Episode(
      guid: 'Pilot',
      title: 'Pilot',
      description: '<p>Notes</p>',
      enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/p.mp3')),
      duration: const Duration(hours: 2),
    ),
  ],
);
final pilot = alpha.episodes.single;
const station = RadioStation(
  id: 'uuid-1',
  name: 'Radio Uno',
  streamUrl: 'https://live.test/uno',
);

class Env {
  final api = FakeShareApi();
  final sharer = FakeFileSharer();
  final creds = FakeCredentialStore();
  final player = FakeEpisodePlayer();
}

Future<Env> pump(WidgetTester tester, {String locale = 'en'}) async {
  final env = Env();
  await pumpApp(
    tester,
    FakePodcastRepository([alpha]),
    player: env.player,
    locale: locale,
    overrides: [
      shareApiProvider.overrideWithValue(env.api),
      fileSharerProvider.overrideWithValue(env.sharer),
      credentialStoreProvider.overrideWithValue(env.creds),
    ],
  );
  return env;
}

Future<void> openPlayer(WidgetTester tester) async {
  await tester.tap(find.byType(MiniPlayer));
  await tester.pumpAndSettle();
}

Future<void> openPodcast(WidgetTester tester) async {
  await tester.tap(libraryPodcast('Alpha'));
  await tester.pumpAndSettle();
}

final episodeShare = find.byKey(const ValueKey('share-episode'));
final podcastShare = find.byKey(const ValueKey('share-podcast'));
final playerShare = find.byKey(const ValueKey('player-share'));

void main() {
  group('actions are present', () {
    testWidgets('podcast page', (tester) async {
      await pump(tester);
      await openPodcast(tester);
      expect(find.byType(PodcastScreen), findsOneWidget);
      expect(podcastShare, findsOneWidget);
    });

    testWidgets('episode detail', (tester) async {
      await pump(tester);
      await openPodcast(tester);
      await tester.tap(find.byKey(const ValueKey('tab-all')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Pilot'));
      await tester.pumpAndSettle();
      expect(find.byType(EpisodeDetailScreen), findsOneWidget);
      expect(episodeShare, findsOneWidget);
    });

    testWidgets('player: Share and Share at the current minute', (
      tester,
    ) async {
      final env = await pump(tester);
      await env.player.play(alpha, pilot);
      await tester.pumpAndSettle();
      await openPlayer(tester);
      expect(find.byType(PlayerScreen), findsOneWidget);
      await tester.tap(playerShare);
      await tester.pumpAndSettle();
      expect(find.text(l10n.shareAction), findsOneWidget);
      expect(find.text(l10n.shareAtMinute), findsOneWidget);
    });

    testWidgets('radio player: one Share action', (tester) async {
      final env = await pump(tester);
      await env.player.playStation(station);
      await tester.pumpAndSettle();
      await openPlayer(tester);
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(playerShare, findsOneWidget);
    });
  });

  group('sharing', () {
    testWidgets('episode from the player: request, then text and link', (
      tester,
    ) async {
      final env = await pump(tester);
      await env.player.play(alpha, pilot);
      await tester.pumpAndSettle();
      await openPlayer(tester);
      await tester.tap(playerShare);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.shareAction));
      await tester.pumpAndSettle();
      expect(env.api.requests.single.toJson(), {
        'kind': 'episode',
        'feedUrl': 'https://example.com/alpha.xml',
        'episodeGuid': 'Pilot',
        'title': 'Pilot',
        'podcastTitle': 'Alpha',
        'description': 'Notes',
        'durationSeconds': 7200,
      });
      expect(env.sharer.texts, [
        'I listened to “Pilot” from Alpha on BlackholeCast. Listen here: '
            '${env.api.link}\n'
            'Don’t have the app? https://blackholecast.com/',
      ]);
    });

    testWidgets('at the current minute: t is the position in seconds', (
      tester,
    ) async {
      final env = await pump(tester, locale: 'es');
      await env.player.play(alpha, pilot);
      env.player.emit(
        env.player.state.copyWith(
          position: const Duration(hours: 1, minutes: 2, seconds: 3),
        ),
      );
      await tester.pumpAndSettle();
      await openPlayer(tester);
      await tester.tap(playerShare);
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(lookupAppLocalizations(const Locale('es')).shareAtMinute),
      );
      await tester.pumpAndSettle();
      expect(
        env.sharer.texts.single,
        contains('desde el 1:02:03 en BlackholeCast: '),
      );
      expect(env.sharer.texts.single, contains('${env.api.link}?t=3723\n'));
      expect(
        env.sharer.texts.single,
        endsWith('https://blackholecast.com/es/'),
      );
    });

    testWidgets('podcast page', (tester) async {
      final env = await pump(tester, locale: 'ca');
      await openPodcast(tester);
      await tester.tap(podcastShare);
      await tester.pumpAndSettle();
      expect(env.api.requests.single.kind, ShareKind.podcast);
      expect(env.sharer.texts.single, startsWith('Et recomano Alpha a '));
    });

    testWidgets('radio', (tester) async {
      final env = await pump(tester);
      await env.player.playStation(station);
      await tester.pumpAndSettle();
      await openPlayer(tester);
      await tester.tap(playerShare);
      await tester.pumpAndSettle();
      expect(env.api.requests.single.toJson(), {
        'kind': 'radio',
        'stationId': 'uuid-1',
        'title': 'Radio Uno',
      });
      expect(
        env.sharer.texts.single,
        startsWith('I’m listening to Radio Uno on BlackholeCast.'),
      );
    });

    testWidgets('progress while the link is created, then the sheet', (
      tester,
    ) async {
      final env = await pump(tester);
      final gate = Completer<void>();
      env.api.gate = gate.future;
      await openPodcast(tester);
      await tester.tap(podcastShare);
      await tester.pump();
      await tester.pump();
      expect(find.text(l10n.shareCreating), findsOneWidget);
      expect(env.sharer.texts, isEmpty);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text(l10n.shareCreating), findsNothing);
      expect(env.sharer.texts, hasLength(1));
    });

    testWidgets('an error shows a message and shares nothing', (tester) async {
      final env = await pump(tester);
      env.api.error = const ShareException();
      await openPodcast(tester);
      await tester.tap(podcastShare);
      await tester.pumpAndSettle();
      expect(find.text(l10n.shareFailed), findsOneWidget);
      expect(find.text(l10n.shareCreating), findsNothing);
      expect(env.sharer.texts, isEmpty);
    });
  });

  group('never offered', () {
    Future<Env> pumpButton(
      WidgetTester tester,
      Podcast podcast, {
      void Function(Env)? seed,
    }) async {
      final env = Env();
      seed?.call(env);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            shareApiProvider.overrideWithValue(env.api),
            fileSharerProvider.overrideWithValue(env.sharer),
            credentialStoreProvider.overrideWithValue(env.creds),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              appBar: AppBar(actions: [SharePodcastButton(podcast: podcast)]),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return env;
    }

    testWidgets('a public feed shows it', (tester) async {
      await pumpButton(tester, alpha);
      expect(podcastShare, findsOneWidget);
    });

    testWidgets('My files', (tester) async {
      await pumpButton(
        tester,
        Podcast(feedUrl: Uri.parse(localFilesFeedUrlText), title: 'My files'),
      );
      expect(podcastShare, findsNothing);
    });

    testWidgets('a feed with stored credentials', (tester) async {
      await pumpButton(
        tester,
        alpha,
        seed: (env) => env.creds.seed(
          alpha.feedUrl,
          const FeedCredentials(username: 'u', password: 'p'),
        ),
      );
      expect(podcastShare, findsNothing);
    });

    testWidgets('a keychain that cannot say', (tester) async {
      await pumpButton(
        tester,
        alpha,
        seed: (env) => env.creds.failReads = true,
      );
      expect(podcastShare, findsNothing);
    });

    testWidgets('a secret-looking feed URL', (tester) async {
      await pumpButton(
        tester,
        Podcast(
          feedUrl: Uri.parse('https://feeds.example.com/a.xml?token=abc'),
          title: 'Secret',
        ),
      );
      expect(podcastShare, findsNothing);
    });

    testWidgets('an episode whose guid carries credentials (build 22 S8)', (
      tester,
    ) async {
      final private = Episode(
        guid: 'https://user:s3cret@cdn.example.com/p.mp3',
        title: 'Private',
        enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/p.mp3')),
      );
      for (final (episode, shown) in [(pilot, true), (private, false)]) {
        final env = Env();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              shareApiProvider.overrideWithValue(env.api),
              fileSharerProvider.overrideWithValue(env.sharer),
              credentialStoreProvider.overrideWithValue(env.creds),
            ],
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                appBar: AppBar(
                  actions: [
                    ShareEpisodeButton(podcast: alpha, episode: episode),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(episodeShare, shown ? findsOneWidget : findsNothing);
      }
    });

    testWidgets('the player, for such an episode (build 22 S8)', (
      tester,
    ) async {
      final private = Episode(
        guid: 'https://tok3n@cdn.example.com/p.mp3',
        title: 'Private',
        enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/p.mp3')),
      );
      final env = await pump(tester);
      await env.player.play(alpha, private);
      await tester.pumpAndSettle();
      await openPlayer(tester);
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(playerShare, findsNothing);
    });

    testWidgets('a private path word or a paid-feed host (T11 S7)', (
      tester,
    ) async {
      for (final url in [
        'https://feeds.example.com/private/abc123/feed.xml',
        'https://show.supercast.com/feeds/abc123',
      ]) {
        await pumpButton(
          tester,
          Podcast(feedUrl: Uri.parse(url), title: 'Paid'),
        );
        expect(podcastShare, findsNothing, reason: url);
      }
    });
  });
}
