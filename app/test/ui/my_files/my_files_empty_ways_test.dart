import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/my_files/my_files_empty.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/pump_app.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_local_files.dart';
import 'my_files_helpers.dart';

import 'package:blackholecast/ui/my_files/my_files_screen.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> open(WidgetTester tester, TargetPlatform platform) async {
    await pumpApp(
      tester,
      FakePodcastRepository(),
      localFiles: FakeLocalFileLibrary(),
      overrides: [
        platformServicesProvider.overrideWithValue(
          platformServicesFor(platform),
        ),
      ],
    );
    final context = tester.element(find.byType(Scaffold).first);
    Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => const MyFilesScreen()));
    await tester.pumpAndSettle();
  }

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('empty state lists Open with / Share on $platform', (
      tester,
    ) async {
      await open(tester, platform);
      expect(find.text(l10n.myFilesWayAddBody), findsOneWidget);
      expect(find.text(l10n.myFilesWayShareTitle), findsOneWidget);
      expect(find.text(l10n.myFilesWayShareBody), findsOneWidget);
    });
  }

  // Cross-branch (T5/T7 with T6): macOS takes dropped files, so it lists that
  // way after the picker; no share, no watched folder.
  test('the ways on TargetPlatform.macOS are the picker and the drop', () {
    final ways = myFilesWays(l10n, platformServicesFor(TargetPlatform.macOS));
    expect(
      [for (final w in ways) w.title],
      [l10n.myFilesWayAddTitle, l10n.myFilesWayDropTitle],
    );
  });

  for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
    test('the ways on $platform are the picker and the drop', () {
      final ways = myFilesWays(l10n, platformServicesFor(platform));
      expect(
        [for (final w in ways) w.title],
        [l10n.myFilesWayAddTitle, l10n.myFilesWayDropTitle],
      );
    });
  }

  testWidgets('the watched folder way is listed on Android only', (
    tester,
  ) async {
    await open(tester, TargetPlatform.android);
    expect(find.text(l10n.myFilesWayFolderTitle), findsOneWidget);
    expect(find.text(l10n.myFilesWayFolderBody), findsOneWidget);
  });

  testWidgets('no watched folder way on iOS', (tester) async {
    await open(tester, TargetPlatform.iOS);
    expect(find.text(l10n.myFilesWayFolderTitle), findsNothing);
  });
}
