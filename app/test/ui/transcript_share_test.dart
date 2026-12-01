import 'dart:convert';

import 'package:blackholecast/data/transcripts/transcript_export.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_episode_transcripts.dart';
import '../support/fake_opml_files.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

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

const timed = Transcript(
  synced: true,
  segments: [
    TranscriptSegment(
      start: Duration(seconds: 1),
      end: Duration(seconds: 3),
      speaker: 'Ana',
      text: 'Hola',
    ),
    TranscriptSegment(start: Duration(hours: 1, seconds: 2), text: 'Adiós'),
  ],
);
const untimed = Transcript(
  synced: false,
  segments: [
    TranscriptSegment(start: Duration.zero, text: 'Primero'),
    TranscriptSegment(start: Duration.zero, text: 'Segundo'),
  ],
);

Finder key(String k) => find.byKey(ValueKey(k));

Future<FakeFileSharer> open(
  WidgetTester tester,
  TranscriptRef ref,
  Transcript transcript, {
  FakeFileSharer? sharer,
  String locale = 'en',
}) async {
  final fileSharer = sharer ?? FakeFileSharer();
  final podcast = podcastOf(
    'Alpha: Show',
    episodes: [
      Episode(
        guid: 'Pilot',
        title: 'Pilot/1',
        enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/p.mp3')),
        duration: const Duration(minutes: 30),
        transcripts: [ref],
      ),
    ],
  );
  final player = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository([podcast]),
    player: player,
    transcripts: FakeEpisodeTranscripts()..set(ref.url, transcript),
    locale: locale,
    overrides: [
      fileSharerProvider.overrideWithValue(fileSharer),
      deviceLanguageProvider.overrideWithValue('en'),
    ],
  );
  await tester.tap(libraryPodcast('Alpha: Show'));
  await tester.pumpAndSettle();
  player.emit(
    PlaybackState(
      podcast: podcast,
      episode: podcast.episodes.first,
      playing: true,
      position: Duration.zero,
      duration: const Duration(minutes: 30),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byType(MiniPlayer));
  await tester.pumpAndSettle();
  await tester.tap(
    find.byTooltip(lookupAppLocalizations(Locale(locale)).playerTranscript),
  );
  await tester.pumpAndSettle();
  return fileSharer;
}

Future<void> openShare(WidgetTester tester) async {
  await tester.tap(key('transcript-menu'));
  await tester.pumpAndSettle();
  await tester.tap(key('transcript-menu-share'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the menu of a feed transcript has Share and no Delete', (
    tester,
  ) async {
    await open(tester, vtt, timed);
    await tester.tap(key('transcript-menu'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.transcriptShareAction), findsOneWidget);
    expect(find.text(l10n.transcriptDeleteAction), findsNothing);
  });

  testWidgets('a timed transcript offers .txt, .srt, .vtt and copy', (
    tester,
  ) async {
    await open(tester, vtt, timed);
    await openShare(tester);
    for (final k in ['txt', 'srt', 'vtt', 'copy']) {
      expect(key('transcript-share-$k'), findsOneWidget, reason: k);
    }
    expect(find.text(l10n.transcriptShareText), findsOneWidget);
    expect(find.text(l10n.transcriptShareSrt), findsOneWidget);
    expect(find.text(l10n.transcriptShareVtt), findsOneWidget);
    expect(find.text(l10n.transcriptCopyText), findsOneWidget);
  });

  testWidgets('a transcript without times hides .srt and .vtt', (tester) async {
    await open(tester, html, untimed);
    await openShare(tester);
    expect(key('transcript-share-txt'), findsOneWidget);
    expect(key('transcript-share-copy'), findsOneWidget);
    expect(key('transcript-share-srt'), findsNothing);
    expect(key('transcript-share-vtt'), findsNothing);
  });

  testWidgets('.txt shares the text with a header, named after the episode', (
    tester,
  ) async {
    final sharer = await open(tester, vtt, timed);
    await openShare(tester);
    await tester.tap(key('transcript-share-txt'));
    await tester.pumpAndSettle();
    expect(sharer.shared, hasLength(1));
    final file = sharer.shared.single;
    expect(file.fileName, 'Pilot 1.txt');
    expect(file.mimeType, 'text/plain');
    expect(
      utf8.decode(file.bytes),
      toPlainText(
        timed.segments,
        episodeTitle: 'Pilot/1',
        podcastTitle: 'Alpha: Show',
      ),
    );
    expect(key('transcript-share-txt'), findsNothing);
  });

  testWidgets('.srt and .vtt share the subtitles with their MIME types', (
    tester,
  ) async {
    final sharer = await open(tester, vtt, timed);
    await openShare(tester);
    await tester.tap(key('transcript-share-srt'));
    await tester.pumpAndSettle();
    await openShare(tester);
    await tester.tap(key('transcript-share-vtt'));
    await tester.pumpAndSettle();
    expect(sharer.shared.map((f) => f.fileName), [
      'Pilot 1.srt',
      'Pilot 1.vtt',
    ]);
    expect(sharer.shared.map((f) => f.mimeType), [
      'application/x-subrip',
      'text/vtt',
    ]);
    expect(utf8.decode(sharer.shared[0].bytes), toSrt(timed.segments));
    expect(utf8.decode(sharer.shared[1].bytes), toVtt(timed.segments));
  });

  testWidgets('a failed share says so', (tester) async {
    final sharer = FakeFileSharer()..error = StateError('no');
    await open(tester, vtt, timed, sharer: sharer);
    await openShare(tester);
    await tester.tap(key('transcript-share-txt'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.transcriptShareFailed), findsOneWidget);
  });

  testWidgets('Copy text puts the text on the clipboard and says so', (
    tester,
  ) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final sharer = await open(tester, vtt, timed);
    await openShare(tester);
    await tester.tap(key('transcript-share-copy'));
    await tester.pumpAndSettle();
    expect(copied, [toPlainText(timed.segments)]);
    expect(find.text(l10n.transcriptCopied), findsOneWidget);
    expect(sharer.shared, isEmpty);
  });

  testWidgets('strings exist in es and ca', (tester) async {
    final names = <String Function(AppLocalizations)>[
      (t) => t.transcriptShareAction,
      (t) => t.transcriptShareText,
      (t) => t.transcriptShareSrt,
      (t) => t.transcriptShareVtt,
      (t) => t.transcriptCopyText,
      (t) => t.transcriptCopied,
      (t) => t.transcriptShareFailed,
    ];
    expect(
      lookupAppLocalizations(const Locale('es')).transcriptShareAction,
      'Compartir',
    );
    expect(
      lookupAppLocalizations(const Locale('es')).transcriptCopied,
      'Texto copiado',
    );
    for (final locale in ['es', 'ca']) {
      final t = lookupAppLocalizations(Locale(locale));
      expect(t.transcriptShareText, contains('(.txt)'));
      expect(t.transcriptShareSrt, contains('(.srt)'));
      expect(t.transcriptShareVtt, contains('(.vtt)'));
      for (final name in names) {
        expect(name(t), isNotEmpty);
      }
      expect(t.transcriptShareAction, isNot(l10n.transcriptShareAction));
      expect(t.transcriptCopied, isNot(l10n.transcriptCopied));
    }
  });
}
