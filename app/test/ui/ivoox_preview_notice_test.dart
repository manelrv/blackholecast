import 'package:blackholecast/data/network/ivoox_preview_probe.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/widgets/episode_parts.dart';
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
final _episodePage = Uri.parse(
  'https://www.ivoox.com/catastrofe-hindenburg-audios-mp3_rf_184782083_1.html',
);
final _podcastPage = Uri.parse(
  'https://www.ivoox.com/podcast-centinela-del-misterio_sq_f1300018_1.html',
);

Podcast _podcast({Uri? episodeLink, Uri? podcastLink}) {
  final base = podcastOf(
    'Centinela',
    episodes: [
      Episode(
        guid: 'hindenburg',
        title: 'Hindenburg',
        link: episodeLink,
        enclosure: Enclosure(
          url: Uri.parse('https://www.ivoox.com/h_mf_184782083_feed_1.mp3'),
          lengthBytes: 169346370,
        ),
        duration: _declared,
      ),
    ],
  );
  return Podcast(
    feedUrl: base.feedUrl,
    title: base.title,
    link: podcastLink,
    episodes: base.episodes,
  );
}

/// A probe whose server answers [total] as the size of every file, or fails
/// when it is null.
IvooxPreviewProbe _probe(int? total) => IvooxPreviewProbe(
  client: MockClient.streaming(
    (_, _) async => total == null
        ? http.StreamedResponse(const Stream.empty(), 500)
        : http.StreamedResponse(
            Stream.value([0]),
            206,
            headers: {'content-range': 'bytes 0-0/$total'},
          ),
  ),
  userAgent: 'UA/1',
);

late FakeEpisodePlayer _player;

Finder get _notice => find.byKey(const ValueKey('ivoox-preview-notice'));
Finder get _listen => find.byKey(const ValueKey('ivoox-preview-listen'));

Future<FakeExternalLinkOpener> _openDetail(
  WidgetTester tester,
  Podcast podcast, {
  required int? served,
}) async {
  final opener = FakeExternalLinkOpener();
  _player = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository([podcast]),
    player: _player,
    overrides: [
      ivooxPreviewProbeProvider.overrideWithValue(_probe(served)),
      externalLinkOpenerProvider.overrideWithValue(opener),
    ],
  );
  await tester.tap(libraryPodcast('Centinela'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const ValueKey('tab-all')));
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('tab-all')));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(ListTile, 'Hindenburg'));
  await tester.pumpAndSettle();
  return opener;
}

void main() {
  testWidgets('a preview says so, with its real length and the declared one', (
    tester,
  ) async {
    await _openDetail(
      tester,
      _podcast(episodeLink: _episodePage, podcastLink: _podcastPage),
      served: 10455069,
    );

    expect(_notice, findsOneWidget);
    expect(find.text(l10n.ivooxPreviewNotice(11)), findsOneWidget);
    expect(find.text(l10n.ivooxPreviewListen), findsOneWidget);
    final preview = const Duration(minutes: 10, seconds: 53);
    expect(
      find.textContaining(
        l10n.ivooxPreviewLength(
          episodeLength(l10n, preview),
          episodeLength(l10n, _declared),
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('Listen on iVoox opens the episode page', (tester) async {
    final opener = await _openDetail(
      tester,
      _podcast(episodeLink: _episodePage, podcastLink: _podcastPage),
      served: 10455069,
    );
    await tester.ensureVisible(_listen);
    await tester.tap(_listen);
    await tester.pumpAndSettle();
    expect(opener.opened, [_episodePage.toString()]);
  });

  testWidgets('Listen on iVoox pauses our player', (tester) async {
    final opener = await _openDetail(
      tester,
      _podcast(episodeLink: _episodePage),
      served: 10455069,
    );
    expect(_player.pauseCalls, 0);
    await tester.ensureVisible(_listen);
    await tester.tap(_listen);
    await tester.pumpAndSettle();
    expect(_player.pauseCalls, 1);
    expect(opener.opened, [_episodePage.toString()]);
  });

  testWidgets('without an episode link it opens the podcast page', (
    tester,
  ) async {
    final opener = await _openDetail(
      tester,
      _podcast(podcastLink: _podcastPage),
      served: 10455069,
    );
    await tester.ensureVisible(_listen);
    await tester.tap(_listen);
    await tester.pumpAndSettle();
    expect(opener.opened, [_podcastPage.toString()]);
  });

  testWidgets('without any link the notice has no button', (tester) async {
    await _openDetail(tester, _podcast(), served: 10455069);
    expect(_notice, findsOneWidget);
    expect(_listen, findsNothing);
  });

  testWidgets('a whole episode shows no notice and the feed length', (
    tester,
  ) async {
    await _openDetail(
      tester,
      _podcast(episodeLink: _episodePage),
      served: 169346370,
    );
    expect(_notice, findsNothing);
    expect(find.textContaining(episodeLength(l10n, _declared)), findsOneWidget);
  });

  testWidgets('a failed check shows no notice', (tester) async {
    await _openDetail(
      tester,
      _podcast(episodeLink: _episodePage),
      served: null,
    );
    expect(_notice, findsNothing);
  });
}
