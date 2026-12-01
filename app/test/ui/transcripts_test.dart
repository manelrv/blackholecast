import 'dart:async';

import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/player/transcript_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_episode_transcripts.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_transcript_preferences.dart';
import '../support/pump_app.dart';

Duration s(int seconds) => Duration(seconds: seconds);

final vtt = TranscriptRef(
  url: Uri.parse('https://example.com/t.vtt'),
  mimeType: 'text/vtt',
  language: 'en',
);
final html = TranscriptRef(
  url: Uri.parse('https://example.com/t.html'),
  mimeType: 'text/html',
  language: 'en',
);
final spanish = TranscriptRef(
  url: Uri.parse('https://example.com/es.vtt'),
  mimeType: 'text/vtt',
  language: 'es',
);

Podcast podcastWith(List<TranscriptRef> refs) => podcastOf(
  'Alpha',
  episodes: [
    Episode(
      guid: 'Pilot',
      title: 'Pilot',
      enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/p.mp3')),
      duration: const Duration(minutes: 30),
      transcripts: refs,
    ),
    Episode(
      guid: 'Second',
      title: 'Second',
      enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/s.mp3')),
      duration: const Duration(minutes: 30),
      transcripts: refs,
    ),
  ],
);

Transcript synced(int count, {String prefix = 'line'}) => Transcript(
  synced: true,
  segments: [
    for (var i = 0; i < count; i++)
      TranscriptSegment(
        start: s(i * 5),
        end: s(i * 5 + 4),
        speaker: i.isEven ? 'Ana' : 'Bob',
        text: '$prefix $i',
      ),
  ],
);

final l10n = lookupAppLocalizations(const Locale('en'));

/// [text] inside the open transcript sheet (the player has its own times).
Finder inSheet(String text) => find.descendant(
  of: find.byType(TranscriptSheet),
  matching: find.text(text),
);

class Opened {
  Opened(this.player, this.transcripts, this.podcast);
  final FakeEpisodePlayer player;
  final FakeEpisodeTranscripts transcripts;
  final Podcast podcast;

  PlaybackState at(Duration position, {int episode = 0}) => PlaybackState(
    podcast: podcast,
    episode: podcast.episodes[episode],
    playing: true,
    position: position,
    duration: const Duration(minutes: 30),
  );
}

Future<Opened> openPlayer(
  WidgetTester tester,
  List<TranscriptRef> refs, {
  FakeEpisodeTranscripts? transcripts,
  String locale = 'en',
  String deviceLanguage = 'en',
  FakeTranscriptPreferences? prefs,
  Podcast? podcastOverride,
}) async {
  final podcast = podcastOverride ?? podcastWith(refs);
  final player = FakeEpisodePlayer();
  final fake = transcripts ?? FakeEpisodeTranscripts();
  await pumpApp(
    tester,
    FakePodcastRepository([podcast]),
    player: player,
    transcripts: fake,
    transcriptPreferences: prefs,
    locale: locale,
    overrides: [deviceLanguageProvider.overrideWithValue(deviceLanguage)],
  );
  await tester.tap(libraryPodcast('Alpha'));
  await tester.pumpAndSettle();
  final opened = Opened(player, fake, podcast);
  player.emit(opened.at(Duration.zero));
  await tester.pumpAndSettle();
  await tester.tap(find.byType(MiniPlayer));
  await tester.pumpAndSettle();
  return opened;
}

Future<void> openTranscript(WidgetTester tester, [String? tooltip]) async {
  await tester.tap(find.byTooltip(tooltip ?? l10n.playerTranscript));
  await tester.pumpAndSettle();
}

/// An entry of the open "choose transcript" menu.
Finder menuItem(String text) => find.ancestor(
  of: find.textContaining(text),
  matching: find.byType(CheckedPopupMenuItem<TranscriptRef>),
);

ListTile tile(WidgetTester tester, String text) =>
    tester.widget<ListTile>(find.widgetWithText(ListTile, text));

void main() {
  group('start times', () {
    testWidgets('a synced line shows its start; tapping still seeks', (
      tester,
    ) async {
      final fake = FakeEpisodeTranscripts()
        ..set(
          vtt.url,
          Transcript(
            synced: true,
            segments: [
              TranscriptSegment(start: s(0), text: 'zero'),
              TranscriptSegment(start: s(754), text: 'minutes'),
              TranscriptSegment(start: s(3723), text: 'hours'),
            ],
          ),
        );
      final o = await openPlayer(tester, [vtt], transcripts: fake);
      await openTranscript(tester);
      for (final time in ['0:00', '12:34', '1:02:03']) {
        expect(inSheet(time), findsOneWidget, reason: time);
      }
      await tester.tap(inSheet('12:34'));
      await tester.pump();
      expect(o.player.seekCalls, [s(754)]);
      await tester.tap(find.text('hours'));
      await tester.pump();
      expect(o.player.seekCalls.last, s(3723));
    });

    testWidgets('a static transcript shows no times', (tester) async {
      final fake = FakeEpisodeTranscripts()
        ..set(
          html.url,
          Transcript(
            synced: false,
            segments: [
              TranscriptSegment(start: Duration.zero, text: 'First paragraph'),
            ],
          ),
        );
      await openPlayer(tester, [html], transcripts: fake);
      await openTranscript(tester);
      expect(find.text('First paragraph'), findsOneWidget);
      expect(inSheet('First paragraph'), findsOneWidget);
      expect(inSheet('0:00'), findsNothing);
    });
  });

  group('remembered language', () {
    FakeEpisodeTranscripts both() => FakeEpisodeTranscripts()
      ..set(vtt.url, synced(1))
      ..set(spanish.url, synced(1, prefix: 'línea'));

    testWidgets('switching stores the language for the podcast', (
      tester,
    ) async {
      final prefs = FakeTranscriptPreferences();
      await openPlayer(
        tester,
        [vtt, spanish],
        transcripts: both(),
        prefs: prefs,
      );
      await openTranscript(tester);
      expect(prefs.stored, isEmpty);
      await tester.tap(find.byTooltip(l10n.transcriptSwitch));
      await tester.pumpAndSettle();
      await tester.tap(menuItem('es'));
      await tester.pumpAndSettle();
      expect(prefs.stored, {'https://example.com/alpha.xml': 'es'});
    });

    testWidgets('the next episode of the podcast opens in that language', (
      tester,
    ) async {
      final prefs = FakeTranscriptPreferences();
      final fake = both();
      final o = await openPlayer(
        tester,
        [vtt, spanish],
        transcripts: fake,
        prefs: prefs,
      );
      await openTranscript(tester);
      expect(find.text('line 0'), findsOneWidget);
      await tester.tap(find.byTooltip(l10n.transcriptSwitch));
      await tester.pumpAndSettle();
      await tester.tap(menuItem('es'));
      await tester.pumpAndSettle();
      expect(find.text('línea 0'), findsOneWidget);

      // The next episode of the same podcast starts: the sheet closes.
      o.player.emit(o.at(Duration.zero, episode: 1));
      await tester.pumpAndSettle();
      fake.loadCalls.clear();
      await openTranscript(tester);
      expect(fake.loadCalls.single.$2, 'Second');
      expect(fake.loadCalls.single.$3.url, spanish.url);
      expect(find.text('línea 0'), findsOneWidget);
    });

    testWidgets('a language chosen for another podcast does not apply', (
      tester,
    ) async {
      final prefs = FakeTranscriptPreferences()
        ..stored['https://example.com/beta.xml'] = 'es';
      final fake = both();
      await openPlayer(tester, [vtt, spanish], transcripts: fake, prefs: prefs);
      await openTranscript(tester);
      expect(fake.loadCalls.single.$3.url, vtt.url);
    });

    testWidgets('a remembered language the episode lacks falls back', (
      tester,
    ) async {
      final prefs = FakeTranscriptPreferences()
        ..stored['https://example.com/alpha.xml'] = 'fr';
      final fake = both();
      await openPlayer(tester, [vtt, spanish], transcripts: fake, prefs: prefs);
      await openTranscript(tester);
      expect(fake.loadCalls.single.$3.url, vtt.url);
    });
  });

  group('the player entry', () {
    testWidgets('is hidden when the episode has no transcript', (tester) async {
      await openPlayer(tester, const []);
      expect(find.byTooltip(l10n.playerTranscript), findsNothing);
      expect(find.byTooltip(l10n.playerSleepTimer), findsOneWidget);
    });

    testWidgets('is hidden when no listed transcript can be read', (
      tester,
    ) async {
      await openPlayer(tester, [
        TranscriptRef(
          url: Uri.parse('https://example.com/t.pdf'),
          mimeType: 'application/pdf',
        ),
      ]);
      expect(find.byTooltip(l10n.playerTranscript), findsNothing);
    });

    testWidgets('is shown when the episode has one', (tester) async {
      await openPlayer(tester, [vtt]);
      expect(find.byTooltip(l10n.playerTranscript), findsOneWidget);
    });
  });

  group('synced view', () {
    testWidgets('shows loading, then segments with speaker names', (
      tester,
    ) async {
      final fake = FakeEpisodeTranscripts()..set(vtt.url, synced(3));
      final gate = Completer<void>();
      fake.loadGate = gate.future;
      await openPlayer(tester, [vtt], transcripts: fake);
      await tester.tap(find.byTooltip(l10n.playerTranscript));
      await tester.pump();
      await tester.pump();
      expect(find.text(l10n.transcriptLoading), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text(l10n.transcriptLoading), findsNothing);
      expect(find.text('line 0'), findsOneWidget);
      expect(find.text('line 2'), findsOneWidget);
      expect(find.text('Ana'), findsNWidgets(2));
      expect(find.text('Bob'), findsOneWidget);
      expect(fake.loadCalls.single.$3.url, vtt.url);
      expect(fake.loadCalls.single.$2, 'Pilot');
    });

    testWidgets('a segment without a speaker shows none', (tester) async {
      final fake = FakeEpisodeTranscripts()
        ..set(
          vtt.url,
          Transcript(
            synced: true,
            segments: [TranscriptSegment(start: s(0), text: 'solo line')],
          ),
        );
      await openPlayer(tester, [vtt], transcripts: fake);
      await openTranscript(tester);
      expect(find.text('solo line'), findsOneWidget);
      expect(find.text('Ana'), findsNothing);
    });

    testWidgets('highlights the current segment and follows the playback', (
      tester,
    ) async {
      final fake = FakeEpisodeTranscripts()..set(vtt.url, synced(40));
      final o = await openPlayer(tester, [vtt], transcripts: fake);
      o.player.emit(o.at(s(7)));
      await openTranscript(tester);
      expect(tile(tester, 'line 1').selected, isTrue);
      expect(tile(tester, 'line 0').selected, isFalse);
      o.player.emit(o.at(s(12)));
      await tester.pumpAndSettle();
      expect(tile(tester, 'line 2').selected, isTrue);
      expect(tile(tester, 'line 1').selected, isFalse);
      // Far ahead: the list scrolls to it.
      o.player.emit(o.at(s(35 * 5 + 1)));
      await tester.pumpAndSettle();
      expect(find.text('line 35'), findsOneWidget);
      expect(tile(tester, 'line 35').selected, isTrue);
      expect(find.text('line 0'), findsNothing);
    });

    testWidgets('before the first segment nothing is highlighted', (
      tester,
    ) async {
      final fake = FakeEpisodeTranscripts()
        ..set(
          vtt.url,
          Transcript(
            synced: true,
            segments: [TranscriptSegment(start: s(10), text: 'late')],
          ),
        );
      await openPlayer(tester, [vtt], transcripts: fake);
      await openTranscript(tester);
      expect(tile(tester, 'late').selected, isFalse);
    });

    testWidgets('tapping a segment seeks to its start', (tester) async {
      final fake = FakeEpisodeTranscripts()..set(vtt.url, synced(5));
      final o = await openPlayer(tester, [vtt], transcripts: fake);
      await openTranscript(tester);
      await tester.tap(find.text('line 3'));
      await tester.pump();
      expect(o.player.seekCalls, [s(15)]);
    });

    testWidgets('scrolling by hand pauses the follow; Follow resumes it', (
      tester,
    ) async {
      final fake = FakeEpisodeTranscripts()..set(vtt.url, synced(100));
      final o = await openPlayer(tester, [vtt], transcripts: fake);
      await openTranscript(tester);
      expect(find.text(l10n.transcriptFollow), findsNothing);

      await tester.drag(find.byType(ListView).last, const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(find.text(l10n.transcriptFollow), findsOneWidget);

      // The playback moves on far away: the list stays where the user left it.
      o.player.emit(o.at(s(90 * 5 + 1)));
      await tester.pumpAndSettle();
      expect(find.text('line 90'), findsNothing);

      await tester.tap(find.text(l10n.transcriptFollow));
      await tester.pumpAndSettle();
      expect(find.text('line 90'), findsOneWidget);
      expect(find.text(l10n.transcriptFollow), findsNothing);

      // Following again.
      o.player.emit(o.at(s(97 * 5 + 1)));
      await tester.pumpAndSettle();
      expect(find.text('line 97'), findsOneWidget);
    });
  });

  group('static view and switching', () {
    final plain = Transcript(
      synced: false,
      segments: [
        TranscriptSegment(start: Duration.zero, text: 'First paragraph'),
        TranscriptSegment(start: Duration.zero, text: 'Second paragraph'),
      ],
    );

    testWidgets('the user can switch to another transcript of the feed', (
      tester,
    ) async {
      final fake = FakeEpisodeTranscripts()
        ..set(vtt.url, synced(2))
        ..set(html.url, plain);
      final o = await openPlayer(tester, [html, vtt], transcripts: fake);
      await openTranscript(tester);
      // VTT is preferred to HTML.
      expect(fake.loadCalls.single.$3.url, vtt.url);
      expect(find.text('line 0'), findsOneWidget);

      await tester.tap(find.byTooltip(l10n.transcriptSwitch));
      await tester.pumpAndSettle();
      await tester.tap(menuItem('HTML'));
      await tester.pumpAndSettle();
      expect(fake.loadCalls.last.$3.url, html.url);
      expect(find.text('First paragraph'), findsOneWidget);
      expect(find.text('line 0'), findsNothing);
      // Static: no Follow, and a paragraph does not seek.
      expect(find.text(l10n.transcriptFollow), findsNothing);
      await tester.tap(find.text('First paragraph'));
      await tester.pump();
      expect(o.player.seekCalls, isEmpty);
    });

    testWidgets('a single transcript offers no switcher', (tester) async {
      final fake = FakeEpisodeTranscripts()..set(vtt.url, synced(1));
      await openPlayer(tester, [vtt], transcripts: fake);
      await openTranscript(tester);
      expect(find.byTooltip(l10n.transcriptSwitch), findsNothing);
    });

    testWidgets('the device language picks the first one shown', (
      tester,
    ) async {
      final fake = FakeEpisodeTranscripts()
        ..set(vtt.url, synced(1))
        ..set(spanish.url, synced(1, prefix: 'línea'));
      await openPlayer(
        tester,
        [vtt, spanish],
        transcripts: fake,
        deviceLanguage: 'es-ES',
      );
      await openTranscript(tester);
      expect(fake.loadCalls.single.$3.url, spanish.url);
      expect(find.text('línea 0'), findsOneWidget);
    });
  });

  group('states', () {
    testWidgets('an error offers to try again', (tester) async {
      final fake = FakeEpisodeTranscripts();
      await openPlayer(tester, [vtt], transcripts: fake);
      await openTranscript(tester);
      expect(find.text(l10n.transcriptError), findsOneWidget);
      fake.set(vtt.url, synced(2));
      await tester.tap(find.text(l10n.transcriptRetry));
      await tester.pumpAndSettle();
      expect(find.text(l10n.transcriptError), findsNothing);
      expect(find.text('line 1'), findsOneWidget);
      expect(fake.loadCalls, hasLength(2));
    });

    testWidgets('a transcript with no text says so', (tester) async {
      final fake = FakeEpisodeTranscripts()
        ..set(vtt.url, const Transcript(synced: true, segments: []));
      await openPlayer(tester, [vtt], transcripts: fake);
      await openTranscript(tester);
      expect(find.text(l10n.transcriptEmpty), findsOneWidget);
      expect(find.text(l10n.transcriptError), findsNothing);
    });
  });

  group('strings and layout', () {
    for (final (locale, title) in [
      ('en', 'Transcript'),
      ('es', 'Transcripción'),
      ('ca', 'Transcripció'),
    ]) {
      testWidgets('the entry and title are translated ($locale)', (
        tester,
      ) async {
        final fake = FakeEpisodeTranscripts()..set(vtt.url, synced(1));
        await openPlayer(tester, [vtt], transcripts: fake, locale: locale);
        expect(find.byTooltip(title), findsOneWidget);
        await openTranscript(tester, title);
        // The entry card on the player shows the title too: count the sheet's.
        expect(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.text(title),
          ),
          findsOneWidget,
        );
        final loc = lookupAppLocalizations(Locale(locale));
        expect(loc.playerTranscript, title);
        for (final text in [
          loc.transcriptLoading,
          loc.transcriptError,
          loc.transcriptRetry,
          loc.transcriptEmpty,
          loc.transcriptFollow,
          loc.transcriptSwitch,
          loc.transcriptFormatText,
        ]) {
          expect(text, isNotEmpty);
        }
      });
    }

    testWidgets('fits 320 points wide with long names and text', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fake = FakeEpisodeTranscripts()
        ..set(
          vtt.url,
          Transcript(
            synced: true,
            segments: [
              TranscriptSegment(
                start: Duration.zero,
                speaker: 'A speaker with a really very long name indeed',
                text: 'word ' * 80,
              ),
              TranscriptSegment(start: s(30), text: 'x' * 200),
            ],
          ),
        )
        ..set(
          html.url,
          Transcript(
            synced: false,
            segments: [
              TranscriptSegment(start: Duration.zero, text: 'y' * 300),
            ],
          ),
        );
      await openPlayer(tester, [vtt, html], transcripts: fake);
      expect(tester.takeException(), isNull);
      await openTranscript(tester);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip(l10n.transcriptSwitch));
      await tester.pumpAndSettle();
      await tester.tap(menuItem('HTML'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('the episode changes under the open view', () {
    for (final sameGuid in [true, false]) {
      testWidgets('dismisses the transcript (same GUID: $sameGuid)', (
        tester,
      ) async {
        final fake = FakeEpisodeTranscripts()..set(vtt.url, synced(2));
        final opened = await openPlayer(tester, [vtt, html], transcripts: fake);
        await openTranscript(tester);
        if (!sameGuid) {
          await tester.tap(find.byTooltip(l10n.transcriptSwitch));
          await tester.pumpAndSettle();
          expect(menuItem('HTML'), findsOneWidget);
        }
        final episode = Episode(
          guid: sameGuid ? opened.podcast.episodes.first.guid : 'another',
          title: 'New episode',
          enclosure: Enclosure(url: Uri.parse('https://other.example/new.mp3')),
        );
        final podcast = Podcast(
          feedUrl: Uri.parse('https://other.example/feed'),
          title: 'Other',
          episodes: [episode],
        );
        opened.player.emit(PlaybackState(podcast: podcast, episode: episode));
        await tester.pumpAndSettle();
        // The sheet is gone (the player's own card for an episode with no
        // transcript is still there, muted).
        expect(find.byType(TranscriptSheet), findsNothing);
        expect(menuItem('HTML'), findsNothing);
        expect(find.text('line 0'), findsNothing);
      });
    }

    testWidgets('a position change in the same episode keeps it open', (
      tester,
    ) async {
      final fake = FakeEpisodeTranscripts()..set(vtt.url, synced(3));
      final o = await openPlayer(tester, [vtt], transcripts: fake);
      await openTranscript(tester);
      o.player.emit(o.at(s(6)));
      await tester.pumpAndSettle();
      expect(find.text('line 1'), findsOneWidget);
    });
  });

  group('long lists with rows of different heights', () {
    Transcript long(int count) => Transcript(
      synced: true,
      segments: [
        for (var i = 0; i < count; i++)
          TranscriptSegment(
            start: s(i * 5),
            speaker: i % 3 == 0 ? 'Speaker $i' : null,
            text: 'segment $i ${'word ' * ((i * 7) % 40)}',
          ),
      ],
    );

    /// The row whose text starts with [prefix] is inside the list's box.
    bool onScreen(WidgetTester tester, String prefix) {
      final row = find.textContaining(prefix);
      if (row.evaluate().isEmpty) return false;
      final list = tester.getRect(find.byType(ListView).last);
      final rect = tester.getRect(row.first);
      return rect.top >= list.top - 1 && rect.bottom <= list.bottom + 1;
    }

    testWidgets('a far seek reaches the current segment, then Follow does', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fake = FakeEpisodeTranscripts()..set(vtt.url, long(500));
      final o = await openPlayer(tester, [vtt], transcripts: fake);
      await openTranscript(tester);

      for (final target in [480, 250, 499, 3, 333]) {
        o.player.emit(o.at(s(target * 5 + 1)));
        await tester.pumpAndSettle();
        expect(onScreen(tester, 'segment $target '), isTrue, reason: '$target');
        expect(
          tester
              .widget<ListTile>(
                find
                    .ancestor(
                      of: find.textContaining('segment $target '),
                      matching: find.byType(ListTile),
                    )
                    .first,
              )
              .selected,
          isTrue,
        );
      }

      // Scroll away by hand: the follow pauses.
      await tester.drag(find.byType(ListView).last, const Offset(0, 600));
      await tester.pumpAndSettle();
      expect(find.text(l10n.transcriptFollow), findsOneWidget);
      o.player.emit(o.at(s(20 * 5 + 1)));
      await tester.pumpAndSettle();
      expect(onScreen(tester, 'segment 20 '), isFalse);
      await tester.tap(find.text(l10n.transcriptFollow));
      await tester.pumpAndSettle();
      expect(onScreen(tester, 'segment 20 '), isTrue);
      expect(find.text(l10n.transcriptFollow), findsNothing);
    });

    testWidgets(
      'opening in the middle of a long episode shows the current one',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final fake = FakeEpisodeTranscripts()..set(vtt.url, long(500));
        final o = await openPlayer(tester, [vtt], transcripts: fake);
        o.player.emit(o.at(s(400 * 5 + 2)));
        await openTranscript(tester);
        await tester.pumpAndSettle();
        expect(onScreen(tester, 'segment 400 '), isTrue);
      },
    );
  });

  group('when the default transcript cannot be loaded', () {
    final plain = Transcript(
      synced: false,
      segments: [TranscriptSegment(start: Duration.zero, text: 'Saved text')],
    );

    testWidgets('a saved transcript of another file is opened instead', (
      tester,
    ) async {
      final fake = FakeEpisodeTranscripts()
        ..set(html.url, plain)
        ..saved['Pilot'] = html;
      await openPlayer(tester, [vtt, html], transcripts: fake);
      await openTranscript(tester);
      expect(fake.loadCalls.map((c) => c.$3.url), [vtt.url, html.url]);
      expect(find.text('Saved text'), findsOneWidget);
      expect(find.text(l10n.transcriptError), findsNothing);
    });

    testWidgets('without a saved one the error stays', (tester) async {
      final fake = FakeEpisodeTranscripts();
      await openPlayer(tester, [vtt, html], transcripts: fake);
      await openTranscript(tester);
      expect(find.text(l10n.transcriptError), findsOneWidget);
      expect(fake.loadCalls, hasLength(1));
    });

    testWidgets('when the saved one is the failing one there is no loop', (
      tester,
    ) async {
      final fake = FakeEpisodeTranscripts()..saved['Pilot'] = vtt;
      await openPlayer(tester, [vtt, html], transcripts: fake);
      await openTranscript(tester);
      expect(find.text(l10n.transcriptError), findsOneWidget);
      expect(fake.loadCalls, hasLength(1));
    });

    testWidgets('a file the user picked that fails does not jump elsewhere', (
      tester,
    ) async {
      final fake = FakeEpisodeTranscripts()
        ..set(vtt.url, synced(2))
        ..saved['Pilot'] = vtt;
      await openPlayer(tester, [vtt, html], transcripts: fake);
      await openTranscript(tester);
      await tester.tap(find.byTooltip(l10n.transcriptSwitch));
      await tester.pumpAndSettle();
      await tester.tap(menuItem('HTML'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.transcriptError), findsOneWidget);
      expect(fake.loadCalls.map((c) => c.$3.url), [vtt.url, html.url]);
    });
  });

  group('a newer scroll target replaces an older one', () {
    Transcript long(int count) => Transcript(
      synced: true,
      segments: [
        for (var i = 0; i < count; i++)
          TranscriptSegment(
            start: s(i * 5),
            text: 'segment $i ${'word ' * ((i * 7) % 40)}',
          ),
      ],
    );

    testWidgets('the list ends on the last target', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fake = FakeEpisodeTranscripts()..set(vtt.url, long(500));
      final o = await openPlayer(tester, [vtt], transcripts: fake);
      await openTranscript(tester);
      for (var round = 0; round < 6; round++) {
        o.player.emit(o.at(s(450 * 5 + 1)));
        await tester.pump();
        await tester.pump();
        o.player.emit(o.at(s((10 + round) * 5 + 1)));
        await tester.pump();
        await tester.pump();
        o.player.emit(o.at(s(300 * 5 + 1)));
        await tester.pump();
        o.player.emit(o.at(s((20 + round) * 5 + 1)));
        await tester.pumpAndSettle();
        final target = 20 + round;
        final list = tester.getRect(find.byType(ListView).last);
        final row = find.textContaining('segment $target ');
        expect(row, findsWidgets, reason: 'round $round');
        final rect = tester.getRect(row.first);
        expect(
          rect.top >= list.top - 1 && rect.bottom <= list.bottom + 1,
          isTrue,
          reason: 'round $round',
        );
      }
    });
  });
}
