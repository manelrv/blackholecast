import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/playback_effects.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_download_manager.dart';
import '../../support/fake_episode_player.dart';
import '../../support/fake_podcast_playback_settings_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

/// The player's effects indicator (listen-better, S2/S3): shown while trimming
/// or voice boost is active for the playing episode (the podcast's own
/// choice, else the general one), opens the effects options, and says so
/// when the effects are paused for the episode.
void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final podcast = podcastOf(
    'Alpha',
    episodes: [episodeOf('Pilot', duration: const Duration(minutes: 10))],
  );
  final episode = podcast.episodes.single;
  final chip = find.byKey(const ValueKey('player-effects-chip'));
  // No effect active: the chip only names the options it opens.
  final idle = find.descendant(
    of: chip,
    matching: find.text(en.playerEffectsTitle),
  );

  late FakePodcastPlaybackSettingsRepository settings;
  late FakeEpisodePlayer player;

  Future<void> open(
    WidgetTester tester, {
    PlaybackEffects global = PlaybackEffects.none,
    PodcastPlaybackSettings? own,
    bool unavailable = false,
    bool applied = true,
    FakeDownloadManager? downloads,
  }) async {
    settings = FakePodcastPlaybackSettingsRepository();
    if (own != null) settings.seed(podcast.feedUrl, own);
    player = FakeEpisodePlayer();
    await pumpApp(
      tester,
      FakePodcastRepository([podcast]),
      player: player,
      podcastPlayback: settings,
      downloads: downloads,
      overrides: [
        playbackEffectsStoreProvider.overrideWithValue(
          InMemoryPlaybackEffects(global),
        ),
      ],
    );
    await tester.tap(libraryPodcast('Alpha'));
    await tester.pumpAndSettle();
    player.emit(
      PlaybackState(
        podcast: podcast,
        episode: episode,
        playing: true,
        duration: episode.duration,
        effectsUnavailable: unavailable,
        effectsApplied: applied,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MiniPlayer));
    await tester.pumpAndSettle();
  }

  testWidgets('no effects: the chip still opens the effects options', (
    tester,
  ) async {
    await open(tester);
    expect(idle, findsOneWidget);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(find.text(en.playerEffectsPodcastHint), findsOneWidget);
    expect(find.widgetWithText(ListTile, en.settingsTrimSilences), findsOne);
  });

  testWidgets('the general trim level shows', (tester) async {
    await open(tester, global: const PlaybackEffects(trim: TrimLevel.light));
    expect(chip, findsOneWidget);
    expect(
      find.descendant(of: chip, matching: find.text('Trim: Light')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: chip, matching: find.text('Voice boost')),
      findsNothing,
    );
  });

  testWidgets('voice boost alone shows', (tester) async {
    await open(tester, global: const PlaybackEffects(boost: true));
    expect(
      find.descendant(of: chip, matching: find.text('Voice boost')),
      findsOneWidget,
    );
    expect(find.textContaining('Trim'), findsNothing);
  });

  testWidgets('trim and boost both show', (tester) async {
    await open(
      tester,
      global: const PlaybackEffects(trim: TrimLevel.strong, boost: true),
    );
    expect(
      find.descendant(
        of: chip,
        matching: find.text('Trim: Strong · Voice boost'),
      ),
      findsOneWidget,
    );
  });

  testWidgets("the podcast's own choice wins over the general one", (
    tester,
  ) async {
    await open(
      tester,
      global: const PlaybackEffects(trim: TrimLevel.strong, boost: true),
      own: const PodcastPlaybackSettings(
        trimLevel: TrimLevel.off,
        voiceBoost: false,
      ),
    );
    expect(idle, findsOneWidget);
  });

  testWidgets("the podcast's own choice shows over general off", (
    tester,
  ) async {
    await open(
      tester,
      own: const PodcastPlaybackSettings(trimLevel: TrimLevel.medium),
    );
    expect(
      find.descendant(of: chip, matching: find.text('Trim: Medium')),
      findsOneWidget,
    );
  });

  testWidgets('a change of the override shows live', (tester) async {
    await open(tester);
    expect(idle, findsOneWidget);
    await settings.setVoiceBoost(podcast.feedUrl, true);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: chip, matching: find.text('Voice boost')),
      findsOneWidget,
    );
    await settings.setVoiceBoost(podcast.feedUrl, null);
    await tester.pumpAndSettle();
    expect(idle, findsOneWidget);
  });

  testWidgets('tapping it opens the effects options, which save for the '
      'podcast', (tester) async {
    await open(tester, global: const PlaybackEffects(trim: TrimLevel.light));
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(find.text(en.playerEffectsTitle), findsOneWidget);
    expect(find.text(en.playerEffectsPodcastHint), findsOneWidget);
    await tester.tap(find.widgetWithText(ListTile, en.settingsTrimSilences));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(SimpleDialog),
        matching: find.text('Strong'),
      ),
    );
    await tester.pumpAndSettle();
    expect(settings.trimCalls, [(podcast.feedUrl, TrimLevel.strong)]);
    expect(find.text('Trim: Strong'), findsOneWidget);
  });

  testWidgets('when the effects are paused for the episode, it says so', (
    tester,
  ) async {
    await open(
      tester,
      global: const PlaybackEffects(trim: TrimLevel.light),
      unavailable: true,
    );
    expect(
      find.descendant(of: chip, matching: find.text(en.playerEffectsPaused)),
      findsOneWidget,
    );
    expect(find.text('Trim: Light'), findsNothing);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(find.text(en.playerEffectsTitle), findsOneWidget);
  });

  testWidgets('paused effects with nothing chosen show the plain label', (
    tester,
  ) async {
    await open(tester, unavailable: true);
    expect(idle, findsOneWidget);
  });

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.linux,
    TargetPlatform.windows,
  ]) {
    testWidgets('${platform.name}: a streamed episode with boost on keeps the '
        'plain chip; the sheet offers the effects on macOS only', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      try {
        await open(
          tester,
          global: const PlaybackEffects(boost: true),
          applied: false,
        );
        expect(idle, findsOneWidget);
        expect(
          find.descendant(of: chip, matching: find.text('Voice boost')),
          findsNothing,
        );
        await tester.tap(chip);
        await tester.pumpAndSettle();
        final rows = platform == TargetPlatform.macOS
            ? findsOneWidget
            : findsNothing;
        expect(find.text(en.settingsTrimSilences), rows);
        expect(find.text(en.settingsVoiceBoost), rows);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  group('iOS processes downloaded episodes only', () {
    testWidgets('a streamed episode shows the plain label', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        await open(
          tester,
          global: const PlaybackEffects(trim: TrimLevel.light),
          applied: false,
        );
        expect(idle, findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('a downloaded episode shows it', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final downloads = FakeDownloadManager()
        ..seed(
          EpisodeDownload(
            feedUrl: podcast.feedUrl,
            guid: episode.guid,
            status: DownloadStatus.downloaded,
            createdAt: DateTime(2026),
          ),
        );
      try {
        await open(
          tester,
          global: const PlaybackEffects(trim: TrimLevel.light),
          downloads: downloads,
        );
        expect(chip, findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  for (final locale in ['es', 'ca']) {
    test('$locale: the indicator strings are translated', () {
      final t = lookupAppLocalizations(Locale(locale));
      expect(t.playerEffectsPaused, isNot(en.playerEffectsPaused));
      expect(t.playerEffectsTitle, isNot(en.playerEffectsTitle));
      expect(t.playerEffectsTrim('X'), contains('X'));
      expect(t.playerEffectsTrim('X'), isNot(en.playerEffectsTrim('X')));
    });
  }

  testWidgets('iOS stream stays unprocessed after download completes', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      final downloads = FakeDownloadManager();
      await open(
        tester,
        global: const PlaybackEffects(boost: true),
        applied: false,
        downloads: downloads,
      );
      expect(idle, findsOneWidget);
      final load = player.state.loadId;
      downloads.seed(
        EpisodeDownload(
          feedUrl: podcast.feedUrl,
          guid: episode.guid,
          status: DownloadStatus.downloaded,
          createdAt: DateTime(2026),
        ),
      );
      await tester.pumpAndSettle();
      expect(player.state.loadId, load);
      expect(idle, findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
