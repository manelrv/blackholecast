import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../support/episode_menu_expect.dart';
import 'auto_transcription_ui_test.dart'
    show alpha, beta, byKey, entry, openSettings, reveal;

void main() {
  Future<void> openSection(
    WidgetTester tester,
    List<dynamic> generated, {
    String locale = 'en',
    DateTime? macSeen,
    AutoTranscribe? choice,
    DateTime? stamp,
  }) async {
    await openSettings(
      tester,
      podcasts: [alpha, beta],
      locale: locale,
      generated: generated.cast(),
      macSeen: macSeen,
      choice: choice,
      stamp: stamp,
    );
    await reveal(tester, byKey('settings-transcripts-link'));
    await tester.tap(byKey('settings-transcripts-link'));
    await tester.pumpAndSettle();
  }

  Finder chip(String label) =>
      find.widgetWithText(ChoiceChip, label, skipOffstage: false);

  Future<void> pick(WidgetTester tester, String label) async {
    await tester.tap(chip(label));
    await tester.pumpAndSettle();
  }

  final mixed = [
    entry('Mine', size: 1000, at: DateTime.utc(2026, 12, 1)),
    entry(
      'FromMac',
      podcast: beta,
      size: 9000,
      platform: 'macos',
      other: true,
      at: DateTime.utc(2026, 11, 20),
    ),
    entry(
      'FromMac2',
      size: 5000,
      platform: 'macos',
      other: true,
      at: DateTime.utc(2026, 11, 10),
    ),
  ];

  group('Transcripts section filter chips and Done heading (S3)', () {
    testWidgets('All, Your Mac and This device; the heading counts', (
      tester,
    ) async {
      await openSection(tester, mixed);
      expect(chip('All'), findsOneWidget);
      expect(chip('Your Mac'), findsOneWidget);
      expect(chip('This device'), findsOneWidget);
      expect(find.text('Done · 3'), findsOneWidget);
      expect(byKey('transcript-row-Mine'), findsOneWidget);
      expect(byKey('transcript-row-FromMac'), findsOneWidget);
    });

    testWidgets('a row opens the episode actions with a long press and a '
        'right-click', (tester) async {
      await openSection(tester, [entry('Pilot')]);
      await expectEpisodeActions(tester, byKey('transcript-row-Pilot'));
    });

    testWidgets('Your Mac keeps the desktop ones; heading follows', (
      tester,
    ) async {
      await openSection(tester, mixed);
      await pick(tester, 'Your Mac');
      expect(byKey('transcript-row-Mine'), findsNothing);
      expect(byKey('transcript-row-FromMac'), findsOneWidget);
      expect(byKey('transcript-row-FromMac2'), findsOneWidget);
      expect(find.text('Done · 2'), findsOneWidget);
    });

    testWidgets('This device keeps its own; All brings everything back', (
      tester,
    ) async {
      await openSection(tester, mixed);
      await pick(tester, 'This device');
      expect(byKey('transcript-row-Mine'), findsOneWidget);
      expect(byKey('transcript-row-FromMac'), findsNothing);
      expect(find.text('Done · 1'), findsOneWidget);
      await pick(tester, 'All');
      expect(find.text('Done · 3'), findsOneWidget);
    });

    testWidgets('the filter combines with the sort', (tester) async {
      await openSection(tester, mixed);
      await pick(tester, 'Your Mac');
      await tester.tap(byKey('transcripts-sort'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Largest first'));
      await tester.pumpAndSettle();
      expect(byKey('transcript-row-Mine'), findsNothing);
      expect(
        tester.getTopLeft(byKey('transcript-row-FromMac')).dy,
        lessThan(tester.getTopLeft(byKey('transcript-row-FromMac2')).dy),
      );
    });

    testWidgets('Windows or Linux makes it "Your computer"', (tester) async {
      await openSection(tester, [
        entry('Mine'),
        entry('Win', platform: 'windows', other: true),
      ]);
      expect(chip('Your computer'), findsOneWidget);
      expect(chip('Your Mac'), findsNothing);
      await pick(tester, 'Your computer');
      expect(byKey('transcript-row-Win'), findsOneWidget);
      expect(byKey('transcript-row-Mine'), findsNothing);
    });

    testWidgets('no desktop chip without a transcript from another desktop', (
      tester,
    ) async {
      await openSection(tester, [
        entry('Mine', platform: 'macos'),
        entry('Phone', platform: 'ios', other: true),
      ]);
      expect(chip('All'), findsOneWidget);
      expect(chip('This device'), findsOneWidget);
      expect(chip('Your Mac'), findsNothing);
      expect(chip('Your computer'), findsNothing);
    });

    testWidgets('es and ca labels', (tester) async {
      await openSection(tester, mixed, locale: 'es');
      expect(chip('Todas'), findsOneWidget);
      expect(chip('Tu Mac'), findsOneWidget);
      expect(chip('Este dispositivo'), findsOneWidget);
      expect(find.text('Hechas · 3'), findsOneWidget);
    });

    testWidgets('ca labels', (tester) async {
      await openSection(tester, mixed, locale: 'ca');
      expect(chip('Totes'), findsOneWidget);
      expect(chip('El teu Mac'), findsOneWidget);
      expect(chip('Aquest dispositiu'), findsOneWidget);
      expect(find.text('Fetes · 3'), findsOneWidget);
    });

    testWidgets('an empty section shows no chips and no heading', (
      tester,
    ) async {
      await openSection(tester, const []);
      expect(chip('All'), findsNothing);
      expect(find.textContaining('Done ·'), findsNothing);
    });
  });

  group('offline banner last seen (S3)', () {
    final now = DateTime.now();

    String stamp(String locale, DateTime at) =>
        DateFormat.MMMd(locale).add_jm().format(at.toLocal());

    for (final (locale, prefix) in [
      ('en', 'Last seen: '),
      ('es', 'Última vez: '),
      ('ca', 'Última vegada: '),
    ]) {
      testWidgets('offline Mac says when it was last seen ($locale)', (
        tester,
      ) async {
        final seen = now.subtract(const Duration(days: 5, hours: 2));
        await openSection(
          tester,
          const [],
          locale: locale,
          macSeen: seen,
          choice: AutoTranscribe.always,
          stamp: DateTime.utc(2026, 12, 1),
        );
        expect(find.text('$prefix${stamp(locale, seen)}'), findsOneWidget);
      });
    }

    testWidgets('a Mac seen recently shows no last seen line', (tester) async {
      await openSection(
        tester,
        const [],
        macSeen: now.subtract(const Duration(hours: 5)),
        choice: AutoTranscribe.always,
        stamp: DateTime.utc(2026, 12, 1),
      );
      expect(byKey('mac-queue'), findsOneWidget);
      expect(find.textContaining('Last seen'), findsNothing);
    });
  });
}
