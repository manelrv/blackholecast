import 'package:blackholecast/data/network/ivoox_preview_probe.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/player/player_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_external_link_opener.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

const _declared = Duration(hours: 2, minutes: 56, seconds: 24);
const _declaredBytes = 169346370;
final _episodePage = Uri.parse('https://www.ivoox.com/hindenburg_1.html');
final _podcastPage = Uri.parse('https://www.ivoox.com/centinela_1.html');

Episode _ivoox(String guid, String title, {Uri? link}) => Episode(
  guid: guid,
  title: title,
  link: link,
  enclosure: Enclosure(
    url: Uri.parse('https://www.ivoox.com/${guid}_mf_1_feed_1.mp3'),
    lengthBytes: _declaredBytes,
  ),
  duration: _declared,
);

Podcast _podcast({Uri? podcastLink}) {
  final base = podcastOf(
    'Centinela',
    episodes: [
      _ivoox('hindenburg', 'Hindenburg', link: _episodePage),
      _ivoox('whole', 'Whole'),
      _ivoox('second', 'Second preview'),
      episodeOf('Plain', duration: const Duration(minutes: 10)),
    ],
  );
  return Podcast(
    feedUrl: base.feedUrl,
    title: base.title,
    link: podcastLink ?? _podcastPage,
    episodes: base.episodes,
  );
}

/// Serves [_declaredBytes] for the episode `whole`, a preview for the rest;
/// [asked] records every URL probed.
IvooxPreviewProbe _probe(List<Uri> asked) => IvooxPreviewProbe(
  client: MockClient.streaming((request, _) async {
    asked.add(request.url);
    final total = request.url.path.contains('whole')
        ? _declaredBytes
        : 10455069;
    return http.StreamedResponse(
      Stream.value([0]),
      206,
      headers: {'content-range': 'bytes 0-0/$total'},
    );
  }),
  userAgent: 'UA/1',
);

Finder get _snack => find.descendant(
  of: find.byType(SnackBar),
  matching: find.text(l10n.ivooxPreviewNotice(11)),
);
Finder get _notice => find.byKey(const ValueKey('ivoox-preview-notice'));

class _Harness {
  _Harness(this.player, this.opener, this.asked);
  final FakeEpisodePlayer player;
  final FakeExternalLinkOpener opener;
  final List<Uri> asked;
}

Future<_Harness> _openPodcast(WidgetTester tester, {Podcast? podcast}) async {
  final player = FakeEpisodePlayer();
  final opener = FakeExternalLinkOpener();
  final asked = <Uri>[];
  await pumpApp(
    tester,
    FakePodcastRepository([podcast ?? _podcast()]),
    player: player,
    overrides: [
      ivooxPreviewProbeProvider.overrideWithValue(_probe(asked)),
      externalLinkOpenerProvider.overrideWithValue(opener),
    ],
  );
  await tester.tap(libraryPodcast('Centinela'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const ValueKey('tab-all')));
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('tab-all')));
  await tester.pumpAndSettle();
  return _Harness(player, opener, asked);
}

Future<void> _play(WidgetTester tester, String guid) async {
  await tester.tap(find.byKey(ValueKey('play-$guid')));
  await tester.pumpAndSettle();
}

void main() {
  group('notice when a preview starts playing (S5)', () {
    testWidgets('the row play button shows it, and Listen opens the episode', (
      tester,
    ) async {
      final h = await _openPodcast(tester);
      await _play(tester, 'hindenburg');

      expect(_snack, findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.text(l10n.ivooxPreviewListen),
        ),
      );
      await tester.pumpAndSettle();
      expect(h.opener.opened, [_episodePage.toString()]);
    });

    testWidgets('without an episode link Listen opens the podcast', (
      tester,
    ) async {
      final h = await _openPodcast(tester);
      await _play(tester, 'second');
      await tester.tap(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.text(l10n.ivooxPreviewListen),
        ),
      );
      await tester.pumpAndSettle();
      expect(h.opener.opened, [_podcastPage.toString()]);
    });

    testWidgets('a whole episode and a non-iVoox one show nothing', (
      tester,
    ) async {
      await _openPodcast(tester);
      await _play(tester, 'whole');
      expect(find.byType(SnackBar), findsNothing);
      await _play(tester, 'Plain');
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('the next episode starting by itself shows it, once each', (
      tester,
    ) async {
      final podcast = _podcast();
      final h = await _openPodcast(tester, podcast: podcast);
      Episode ep(String guid) =>
          podcast.episodes.firstWhere((e) => e.guid == guid);
      PlaybackState on(String guid) => PlaybackState(
        podcast: podcast,
        episode: ep(guid),
        playing: true,
        duration: ep(guid).duration,
      );

      // Auto-advance (no tap): whole, then a preview.
      h.player.emit(on('whole'));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      h.player.emit(on('second'));
      await tester.pumpAndSettle();
      expect(_snack, findsOneWidget);

      // Close it; the same episode again (pause and resume, or coming back to
      // it) says nothing more.
      ScaffoldMessenger.of(tester.element(find.byType(SnackBar)))
          .hideCurrentSnackBar();
      await tester.pumpAndSettle();
      h.player.emit(on('whole'));
      await tester.pumpAndSettle();
      h.player.emit(on('second'));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      expect(
        h.asked.where((u) => u.path.contains('second')).length,
        1,
        reason: 'one probe per playing episode',
      );
    });
  });

  group('full player (S6)', () {
    Future<void> openFullPlayer(WidgetTester tester, String guid) async {
      await _play(tester, guid);
      await tester.tap(find.byType(MiniPlayer));
      await tester.pumpAndSettle();
    }

    testWidgets('shows the notice and button for a preview', (tester) async {
      final h = await _openPodcast(tester);
      await openFullPlayer(tester, 'hindenburg');
      final inPlayer = find.descendant(
        of: find.byType(PlayerScreen),
        matching: _notice,
      );
      expect(inPlayer, findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(PlayerScreen),
          matching: find.byKey(const ValueKey('ivoox-preview-listen')),
        ),
      );
      await tester.pumpAndSettle();
      expect(h.opener.opened, [_episodePage.toString()]);
    });

    testWidgets('shows nothing for a whole episode', (tester) async {
      await _openPodcast(tester);
      await openFullPlayer(tester, 'whole');
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(
        find.descendant(of: find.byType(PlayerScreen), matching: _notice),
        findsNothing,
      );
    });
  });

  group('row label (S7)', () {
    Finder inRow(String guid) => find.descendant(
      of: find.ancestor(
        of: find.byKey(ValueKey('play-$guid')),
        matching: find.byType(ListTile),
      ),
      matching: find.text(l10n.episodePreviewLabel),
    );

    testWidgets('marks a preview, not a whole or a non-iVoox episode', (
      tester,
    ) async {
      await _openPodcast(tester);
      expect(l10n.episodePreviewLabel, 'Preview');
      expect(inRow('hindenburg'), findsOneWidget);
      expect(inRow('whole'), findsNothing);
      expect(inRow('Plain'), findsNothing);
    });

    testWidgets('a result is kept: coming back asks nothing again', (
      tester,
    ) async {
      final h = await _openPodcast(tester);
      final first = h.asked.length;
      expect(first, greaterThan(0));
      expect(h.asked.toSet().length, first, reason: 'one probe per URL');

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tester.tap(libraryPodcast('Centinela'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('tab-all')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('tab-all')));
      await tester.pumpAndSettle();

      expect(inRow('hindenburg'), findsOneWidget);
      expect(h.asked.length, first);
    });
  });
}
