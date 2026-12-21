import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/my_files_auto_delete.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_local_files.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';
import 'my_files_helpers.dart';

/// The Library row says how many files "Will be deleted soon" (S9, artboard
/// 04), from the same review as the section on the screen.
void main() {
  final now = DateTime.utc(2026, 12, 19, 12);
  const soon = ValueKey('my-files-entry-soon');

  LocalFile aged(String id, int days) => LocalFile(
    id: id,
    title: id,
    path: '/files/$id.mp3',
    originalName: '$id.mp3',
    sizeBytes: 1000,
    mimeType: 'audio/mpeg',
    addedAt: now.subtract(Duration(days: days)),
  );

  Future<void> open(
    WidgetTester tester,
    List<LocalFile> files, {
    AutoDeleteSettings settings = const AutoDeleteSettings(
      unplayed: UnplayedFilesRule.afterThirtyDays,
    ),
    AutoDeleteMarks marks = const AutoDeleteMarks(),
    String? locale,
  }) => pumpApp(
    tester,
    FakePodcastRepository(),
    localFiles: FakeLocalFileLibrary(files),
    autoDeleteStore: MemoryAutoDeleteStore(settings: settings, marks: marks),
    autoDeleteClock: () => now,
    locale: locale ?? 'en',
  );

  testWidgets('shows how many qualify when a setting is on', (tester) async {
    await open(tester, [aged('a', 26), aged('b', 24), aged('c', 5)]);
    expect(find.byKey(soon), findsOneWidget);
    expect(find.text(l10n.myFilesEntrySoon(2)), findsOneWidget);
  });

  testWidgets('one file uses the singular', (tester) async {
    await open(tester, [aged('a', 26)]);
    expect(find.text(l10n.myFilesEntrySoon(1)), findsOneWidget);
    expect(l10n.myFilesEntrySoon(1), isNot(l10n.myFilesEntrySoon(2)));
  });

  testWidgets('hidden with both settings Never, however old the files', (
    tester,
  ) async {
    await open(tester, [aged('a', 400)], settings: const AutoDeleteSettings());
    expect(find.byKey(soon), findsNothing);
  });

  testWidgets('hidden when a setting is on and nothing qualifies', (
    tester,
  ) async {
    await open(tester, [aged('a', 5)]);
    expect(find.byKey(soon), findsNothing);
  });

  testWidgets('a kept file is not counted', (tester) async {
    await open(tester, [
      aged('a', 26),
      aged('b', 26),
    ], marks: const AutoDeleteMarks(kept: {'a'}));
    expect(find.text(l10n.myFilesEntrySoon(1)), findsOneWidget);
  });

  testWidgets('paused (unreadable marks) shows nothing', (tester) async {
    await open(tester, [
      aged('a', 400),
    ], marks: const AutoDeleteMarks.corrupt());
    expect(find.byKey(soon), findsNothing);
  });

  for (final locale in ['es', 'ca']) {
    testWidgets('the count is translated in $locale', (tester) async {
      await open(tester, [aged('a', 26), aged('b', 26)], locale: locale);
      final text = tester.widget<Text>(find.byKey(soon)).data!;
      expect(text, contains('2'));
      expect(text, isNot(contains('deleted')));
    });
  }
}
