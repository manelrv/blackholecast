import 'dart:async';

import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/episode/episode_actions_menu.dart';
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_download_manager.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

final _alpha = podcastOf('Alpha', episodes: [episodeOf('Pilot')]);
final _pilot = _alpha.episodes.first;

/// An app where Alpha is NOT followed (the repository stores it only when
/// subscribed) and a route shows [builder] for it.
Future<(FakePodcastRepository, FakeDownloadManager)> _open(
  WidgetTester tester,
  Widget Function(BuildContext) builder, {
  bool followed = false,
}) async {
  final repo = FakePodcastRepository(followed ? [_alpha] : const [])
    ..result = _alpha;
  final downloads = FakeDownloadManager();
  await pumpApp(tester, repo, downloads: downloads);
  final context = tester.element(find.byType(Scaffold).first);
  unawaited(
    Navigator.of(context).push<void>(MaterialPageRoute(builder: builder)),
  );
  await tester.pumpAndSettle();
  return (repo, downloads);
}

Widget _detail(BuildContext _) =>
    EpisodeDetailScreen(podcast: _alpha, episode: _pilot);

/// A button that opens the episode actions menu, as a long press does.
Widget _menu(BuildContext _) => Scaffold(
  body: Consumer(
    builder: (context, ref, _) => TextButton(
      onPressed: () => showEpisodeActionsMenu(
        context,
        ref,
        podcast: _alpha,
        episode: _pilot,
      ),
      child: const Text('open-menu'),
    ),
  ),
);

Future<void> _bounded(WidgetTester tester) async {
  // A queued download animates for ever: bounded pumps.
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  group('episode detail of a podcast that is not followed', () {
    testWidgets('Download explains why; Cancel enqueues and follows nothing', (
      tester,
    ) async {
      final (repo, downloads) = await _open(tester, _detail);
      await tester.tap(find.text(l10n.episodeDownload));
      await tester.pumpAndSettle();

      expect(find.text(l10n.previewDownloadTitle), findsOneWidget);
      await tester.tap(find.text(l10n.dialogCancel));
      await tester.pumpAndSettle();
      expect(repo.subscribeCalls, isEmpty);
      expect(downloads.enqueueCalls, isEmpty);
    });

    testWidgets('Follow and download follows, then enqueues once', (
      tester,
    ) async {
      final (repo, downloads) = await _open(tester, _detail);
      await tester.tap(find.text(l10n.episodeDownload));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.previewDownloadConfirm));
      await _bounded(tester);

      expect(repo.subscribeCalls, hasLength(1));
      expect(downloads.enqueueCalls, hasLength(1));
      expect(downloads.enqueueCalls.single.$2.guid, 'Pilot');
    });
  });

  testWidgets('a followed podcast downloads at once, with no dialog', (
    tester,
  ) async {
    final (repo, downloads) = await _open(tester, _detail, followed: true);
    await tester.tap(find.text(l10n.episodeDownload));
    await _bounded(tester);

    expect(find.text(l10n.previewDownloadTitle), findsNothing);
    expect(repo.subscribeCalls, isEmpty);
    expect(downloads.enqueueCalls, hasLength(1));
  });

  group('episode actions menu of a podcast that is not followed', () {
    testWidgets('Download asks to follow first; Cancel enqueues nothing', (
      tester,
    ) async {
      final (repo, downloads) = await _open(tester, _menu);
      await tester.tap(find.text('open-menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.episodeDownload));
      await tester.pumpAndSettle();
      expect(find.text(l10n.previewDownloadTitle), findsOneWidget);
      await tester.tap(find.text(l10n.dialogCancel));
      await tester.pumpAndSettle();

      expect(repo.subscribeCalls, isEmpty);
      expect(downloads.enqueueCalls, isEmpty);
    });

    testWidgets('Follow and download follows, then enqueues once', (
      tester,
    ) async {
      final (repo, downloads) = await _open(tester, _menu);
      await tester.tap(find.text('open-menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.episodeDownload));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.previewDownloadConfirm));
      await _bounded(tester);

      expect(repo.subscribeCalls, hasLength(1));
      expect(downloads.enqueueCalls, hasLength(1));
    });
  });
}
