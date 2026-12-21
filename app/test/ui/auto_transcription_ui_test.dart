import 'package:blackholecast/ui/settings/settings_screen.dart'
    show SettingsSection;

import 'dart:async';

import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/domain/auto_transcription.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/sync.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/domain/transcription_model.dart';
import 'package:blackholecast/ui/widgets/format_bytes.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/auto_transcription.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/player/transcript_sheet.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderContainer;
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_auto_transcription_support.dart';
import '../support/fake_episode_transcripts.dart';
import '../support/fake_podcast_playback_settings_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_sync_controller.dart';
import '../support/pump_app.dart';

AppLocalizations l(String locale) => lookupAppLocalizations(Locale(locale));

Finder byKey(String id) => find.byKey(ValueKey(id));

/// A platform with every service off, to turn on only what a test needs.
PlatformServices services({bool auto = false}) => PlatformServices(
  nativeAudioEngine: false,
  androidEffects: false,
  backgroundRefresh: false,
  quickActions: false,
  appIntents: false,
  windowControls: false,
  homeWidget: false,
  desktopWindow: false,
  menuBar: false,
  unifiedTitleBar: false,
  onDeviceTranscription: true,
  autoTranscription: auto,
);

/// An [AutoTranscriptionQueue] whose state and pending list a test sets.
class FakeQueue implements AutoTranscriptionQueue {
  FakeQueue({
    this.state = const AutoTranscriptionIdle(),
    this.pending = const [],
  });

  @override
  AutoTranscriptionState state;

  @override
  List<AutoTranscriptionItem> pending;

  @override
  Stream<AutoTranscriptionState> watch() async* {
    yield state;
  }

  @override
  Stream<List<AutoTranscriptionItem>> watchPending() async* {
    yield pending;
  }

  @override
  Future<void> dispose() async {}
}

/// A login item a test controls: [supported], what the system says
/// ([enabled]) and whether it [refuses] to change.
class FakeOpenAtLogin implements OpenAtLoginService {
  FakeOpenAtLogin({this.supported = true, this.enabled = false});

  bool supported;
  bool enabled;
  bool refuses = false;
  final calls = <bool>[];

  @override
  Future<bool> isSupported() async => supported;

  @override
  Future<bool> isEnabled() async => enabled;

  @override
  Future<bool> setEnabled(bool value) async {
    calls.add(value);
    if (refuses) throw StateError('requires approval');
    enabled = value;
    return enabled;
  }
}

/// Deleting fails the way a failed sync tombstone does.
class ThrowingDeleteTranscripts extends FakeEpisodeTranscripts {
  @override
  Future<void> deleteGenerated(Uri feedUrl, Episode episode) async {
    await super.deleteGenerated(feedUrl, episode);
    throw StateError('tombstone failed');
  }
}

final beta = podcastOf(
  'Beta',
  episodes: [episodeOf('Solo', publishedAt: DateTime.utc(2026, 12, 2))],
);

final alpha = podcastOf(
  'Alpha',
  episodes: [
    episodeOf('Pilot', publishedAt: DateTime.utc(2026, 12, 2)),
    episodeOf('Old', publishedAt: DateTime.utc(2026, 11, 20)),
  ],
);

GeneratedTranscriptEntry entry(
  String guid, {
  Podcast? podcast,
  int size = 1000,
  String? platform,
  bool other = false,
  DateTime? at,
}) => GeneratedTranscriptEntry(
  feedUrl: (podcast ?? alpha).feedUrl,
  guid: guid,
  size: size,
  createdAt: at ?? DateTime.utc(2026, 12, 1),
  originPlatform: platform,
  fromOtherDevice: other,
);

Future<void> openSettings(
  WidgetTester tester, {
  bool auto = false,
  FakeAutoTranscriptionPreferences? prefs,
  FakeQueue? queue,
  List<GeneratedTranscriptEntry> generated = const [],
  AccountState account = const SignedIn(email: 'a@example.com'),
  bool quotaFull = false,
  String locale = 'en',
  FakeSyncController? sync,
  FakeEpisodeTranscripts? transcripts,
  List<Override> extra = const [],
  List<Podcast>? podcasts,
  AutoTranscribe? choice,
  DateTime? stamp,
  DateTime? macSeen,
}) async {
  final playback = FakePodcastPlaybackSettingsRepository();
  if (choice != null) {
    playback.seed(
      alpha.feedUrl,
      PodcastPlaybackSettings(autoTranscribe: choice),
    );
  }
  await pumpApp(
    tester,
    FakePodcastRepository(podcasts ?? [alpha]),
    locale: locale,
    podcastPlayback: playback,
    podcastAutoStamp: stamp,
    macSeen: macSeen,
    sync: sync,
    transcripts: transcripts,
    autoTranscriptionPreferences: prefs,
    generatedTranscripts: generated,
    transcriptQuotaFull: quotaFull,
    overrides: [
      platformServicesProvider.overrideWithValue(services(auto: auto)),
      autoTranscriptionQueueProvider.overrideWithValue(queue ?? FakeQueue()),
      accountStateProvider.overrideWith((ref) => Stream.value(account)),
      ...extra,
    ],
  );
  await openSettingsSection(
    tester,
    l(locale).settingsTitle,
    SettingsSection.transcription,
  );
  await tester.scrollUntilVisible(
    find.text(l(locale).settingsTranscription),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

Future<void> reveal(WidgetTester tester, Finder f) => tester.scrollUntilVisible(
  f,
  150,
  scrollable: find.byType(Scrollable).first,
);

/// Makes the device a Mac or a Windows or Linux computer for the words.
Override kind(DesktopKind k) => desktopKindProvider.overrideWithValue(k);

void main() {
  final en = l('en');

  group('desktopKindProvider on the device itself', () {
    testWidgets('a Linux device with no transcripts is a computer', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final container = ProviderContainer(
        overrides: [
          generatedTranscriptEntriesProvider.overrideWith(
            (ref) => Stream.value(const <GeneratedTranscriptEntry>[]),
          ),
        ],
      );
      try {
        expect(container.read(desktopKindProvider), DesktopKind.computer);
      } finally {
        debugDefaultTargetPlatformOverride = null;
        container.dispose();
      }
    });

    testWidgets('a phone with no transcripts keeps "Mac"', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final container = ProviderContainer(
        overrides: [
          generatedTranscriptEntriesProvider.overrideWith(
            (ref) => Stream.value(const <GeneratedTranscriptEntry>[]),
          ),
        ],
      );
      try {
        expect(container.read(desktopKindProvider), DesktopKind.mac);
      } finally {
        debugDefaultTargetPlatformOverride = null;
        container.dispose();
      }
    });
  });

  group('the computer wording (S6)', () {
    for (final (k, name) in [
      (DesktopKind.computer, 'computer'),
      (DesktopKind.mac, 'Mac'),
    ]) {
      final c = k == DesktopKind.computer;
      testWidgets('settings on the desktop itself: $name wording', (
        tester,
      ) async {
        await openSettings(tester, auto: true, extra: [kind(k)]);
        expect(
          find.text(
            c ? en.autoTranscribeInfoOpenComputer : en.autoTranscribeInfoOpen,
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            c ? en.autoTranscribeInfoOpen : en.autoTranscribeInfoOpenComputer,
          ),
          findsNothing,
        );
      });

      testWidgets('settings on a phone, read-only: $name wording', (
        tester,
      ) async {
        await openSettings(tester, extra: [kind(k)]);
        expect(
          find.text(
            c
                ? en.autoTranscribeReadOnlyTitleComputer
                : en.autoTranscribeReadOnlyTitle,
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            c
                ? en.autoTranscribeReadOnlyBodyComputer
                : en.autoTranscribeReadOnlyBody,
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            c
                ? en.autoTranscribeReadOnlyTitle
                : en.autoTranscribeReadOnlyTitleComputer,
          ),
          findsNothing,
        );
      });

      testWidgets('settings on a phone, signed out: $name wording', (
        tester,
      ) async {
        await openSettings(
          tester,
          account: const SignedOut(),
          extra: [kind(k)],
        );
        expect(
          find.text(
            c
                ? en.autoTranscribeNeedsAccountBodyComputer
                : en.autoTranscribeNeedsAccountBody,
          ),
          findsOneWidget,
        );
      });

      testWidgets('podcast settings: note and hints, $name wording', (
        tester,
      ) async {
        await pumpApp(
          tester,
          FakePodcastRepository([alpha]),
          podcastPlayback: FakePodcastPlaybackSettingsRepository(),
          overrides: [kind(k)],
        );
        await tester.tap(libraryPodcast('Alpha'));
        await tester.pumpAndSettle();
        await tester.tap(byKey('podcast-settings'));
        await tester.pumpAndSettle();
        await reveal(tester, byKey('podcast-auto-transcribe'));
        expect(
          find.text(
            c
                ? en.podcastAutoTranscribeNoteComputer
                : en.podcastAutoTranscribeNote,
          ),
          findsOneWidget,
        );
        await tester.tap(byKey('podcast-auto-transcribe'));
        await tester.pumpAndSettle();
        expect(
          find.text(
            c
                ? en.podcastAutoTranscribeGeneralHintComputer
                : en.podcastAutoTranscribeGeneralHint,
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            c
                ? en.podcastAutoTranscribeAlwaysHintComputer
                : en.podcastAutoTranscribeAlwaysHint,
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            c
                ? en.podcastAutoTranscribeNeverHintComputer
                : en.podcastAutoTranscribeNeverHint,
          ),
          findsOneWidget,
        );
      });

      testWidgets('transcripts empty state: $name wording', (tester) async {
        await openSettings(tester, extra: [kind(k)]);
        await reveal(tester, byKey('settings-transcripts-link'));
        await tester.tap(byKey('settings-transcripts-link'));
        await tester.pumpAndSettle();
        expect(
          find.text(
            c ? en.transcriptsEmptyHintComputer : en.transcriptsEmptyHint,
          ),
          findsOneWidget,
        );
      });
    }
  });

  group('Settings > Transcription on the Mac', () {
    testWidgets('has the switch, the explanation and no read-only text', (
      tester,
    ) async {
      await openSettings(tester, auto: true);
      expect(find.text(en.autoTranscribeTitle), findsOneWidget);
      expect(byKey('auto-transcription-switch'), findsOneWidget);
      expect(find.text(en.autoTranscribeInfoOpen), findsOneWidget);
      expect(find.text(en.autoTranscribeInfoTemporary), findsOneWidget);
      expect(
        find.text(en.autoTranscribeInfoModel(en.modelNameStandard)),
        findsOneWidget,
      );
      expect(find.text(en.autoTranscribeInfoShared), findsOneWidget);
      expect(find.text(en.autoTranscribeReadOnlyTitle), findsNothing);
    });

    testWidgets('the switch turns the general setting on and off', (
      tester,
    ) async {
      final prefs = FakeAutoTranscriptionPreferences();
      await openSettings(tester, auto: true, prefs: prefs);
      bool on() => tester
          .widget<SwitchListTile>(byKey('auto-transcription-switch'))
          .value;
      expect(on(), isFalse);
      await tester.tap(byKey('auto-transcription-switch'));
      await tester.pumpAndSettle();
      expect(prefs.setEnabledCalls, [true]);
      expect(on(), isTrue);
      await tester.tap(byKey('auto-transcription-switch'));
      await tester.pumpAndSettle();
      expect(prefs.setEnabledCalls, [true, false]);
    });

    testWidgets('queue status: nothing while the setting is off', (
      tester,
    ) async {
      await openSettings(tester, auto: true);
      expect(
        find.descendant(
          of: byKey('auto-transcription-status'),
          matching: find.byType(Text),
        ),
        findsNothing,
      );
    });

    testWidgets('on and idle: "Nothing waiting"', (tester) async {
      await openSettings(
        tester,
        auto: true,
        prefs: FakeAutoTranscriptionPreferences(DateTime.utc(2026, 12, 1)),
      );
      expect(find.text(en.autoTranscribeStatusIdle), findsOneWidget);
    });

    testWidgets('on and working: the queue length and the episode', (
      tester,
    ) async {
      final pilot = alpha.episodes.first;
      final items = [
        AutoTranscriptionItem(alpha, pilot),
        AutoTranscriptionItem(alpha, alpha.episodes.last),
        AutoTranscriptionItem(alpha, episodeOf('Third')),
      ];
      await openSettings(
        tester,
        auto: true,
        prefs: FakeAutoTranscriptionPreferences(DateTime.utc(2026, 12, 1)),
        queue: FakeQueue(
          state: AutoTranscriptionWorking(
            episode: items.first,
            position: 1,
            length: 3,
          ),
          pending: items,
        ),
      );
      expect(
        find.text(en.autoTranscribeStatusWorking(3, 'Pilot')),
        findsOneWidget,
      );
    });

    testWidgets('paused while signed out and while the server is full', (
      tester,
    ) async {
      await openSettings(
        tester,
        auto: true,
        prefs: FakeAutoTranscriptionPreferences(DateTime.utc(2026, 12, 1)),
        queue: FakeQueue(
          state: const AutoTranscriptionPaused(
            AutoTranscriptionPauseReason.notSignedIn,
          ),
        ),
      );
      expect(find.text(en.autoTranscribePausedSignedOut), findsOneWidget);
    });

    testWidgets('paused because the server quota is full', (tester) async {
      await openSettings(
        tester,
        auto: true,
        prefs: FakeAutoTranscriptionPreferences(DateTime.utc(2026, 12, 1)),
        queue: FakeQueue(
          state: const AutoTranscriptionPaused(
            AutoTranscriptionPauseReason.quotaFull,
          ),
        ),
      );
      expect(find.text(en.autoTranscribePausedQuota), findsOneWidget);
    });

    testWidgets('the used size comes from the synced transcripts', (
      tester,
    ) async {
      await openSettings(
        tester,
        auto: true,
        generated: [
          entry('Pilot', size: 7200000),
          entry('Old', size: 4800000, other: true, platform: 'ios'),
        ],
      );
      expect(
        find.text(en.transcriptsSummary(2, '12.0 MB', '100.0 MB')),
        findsOneWidget,
      );
      expect(
        en.transcriptsSummary(2, '12.0 MB', '100.0 MB'),
        '2 transcripts · 12.0 MB of 100.0 MB on the server',
      );
    });
  });

  group('Settings > Transcription on the other devices', () {
    testWidgets('read-only: the Mac does it; no switch, no queue line', (
      tester,
    ) async {
      await openSettings(tester);
      expect(find.text(en.autoTranscribeReadOnlyTitle), findsOneWidget);
      expect(byKey('auto-transcription-switch'), findsNothing);
      expect(byKey('auto-transcription-status'), findsNothing);
      expect(find.text(en.autoTranscribeInfoTemporary), findsNothing);
    });

    testWidgets('shows the sync state, the quota and the link to the section', (
      tester,
    ) async {
      await openSettings(
        tester,
        sync: FakeSyncController(const SyncStatus(syncing: true)),
        generated: [entry('Pilot', size: 12000000, platform: 'macos')],
      );
      expect(find.text(en.accountSyncing), findsOneWidget);
      expect(
        find.text(en.transcriptsSummary(1, '12.0 MB', '100.0 MB')),
        findsOneWidget,
      );
      expect(byKey('settings-transcripts-link'), findsOneWidget);
    });

    testWidgets('signed out: asks for an account', (tester) async {
      await openSettings(tester, account: const SignedOut());
      expect(find.text(en.autoTranscribeNeedsAccountTitle), findsOneWidget);
      expect(find.text(en.autoTranscribeReadOnlyTitle), findsOneWidget);
    });

    testWidgets('the link opens the Transcripts section', (tester) async {
      await openSettings(tester, generated: [entry('Pilot')]);
      await reveal(tester, byKey('settings-transcripts-link'));
      await tester.tap(byKey('settings-transcripts-link'));
      await tester.pumpAndSettle();
      expect(byKey('transcripts-title'), findsOneWidget);
    });
  });

  group('Settings > Transcription on the Mac (S14, model, login)', () {
    testWidgets('the status line shows with the general switch off when a '
        'podcast is on Always', (tester) async {
      await openSettings(
        tester,
        auto: true,
        choice: AutoTranscribe.always,
        queue: FakeQueue(
          state: const AutoTranscriptionPaused(
            AutoTranscriptionPauseReason.notSignedIn,
          ),
        ),
      );
      expect(
        find.descendant(
          of: byKey('auto-transcription-status'),
          matching: find.text(en.autoTranscribePausedSignedOut),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the Transcripts section shows it too', (tester) async {
      await openSettings(
        tester,
        auto: true,
        choice: AutoTranscribe.always,
        generated: [entry('Pilot')],
        queue: FakeQueue(
          state: const AutoTranscriptionPaused(
            AutoTranscriptionPauseReason.modelNotReady,
          ),
        ),
      );
      await reveal(tester, byKey('settings-transcripts-link'));
      await tester.tap(byKey('settings-transcripts-link'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: byKey('transcripts-queue-status'),
          matching: find.text(en.autoTranscribePausedModel),
        ),
        findsOneWidget,
      );
    });

    testWidgets('switch off and nobody on Always: no status line', (
      tester,
    ) async {
      await openSettings(
        tester,
        auto: true,
        choice: AutoTranscribe.never,
        queue: FakeQueue(
          state: const AutoTranscriptionPaused(
            AutoTranscriptionPauseReason.notSignedIn,
          ),
        ),
      );
      expect(find.text(en.autoTranscribePausedSignedOut), findsNothing);
    });

    testWidgets('the model row names the default model with its size', (
      tester,
    ) async {
      await openSettings(tester, auto: true);
      final standard = transcriptionModels.firstWhere(
        (m) => m.id == TranscriptionModelId.standard,
      );
      expect(
        find.descendant(
          of: byKey('auto-transcription-model'),
          matching: find.text(
            en.autoTranscribeModelValue(
              en.modelNameStandard,
              formatBytes(standard.bytes, 'en'),
            ),
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Change… goes to Settings > Storage', (tester) async {
      await openSettings(tester, auto: true);
      await tester.tap(byKey('auto-transcription-model-change'));
      await tester.pumpAndSettle();
      // The Storage group is in Downloads and storage, on screen.
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('settings-section-title')))
            .data,
        en.settingsSectionDownloads,
      );
      final storage = tester.getTopLeft(find.text(en.settingsStorage).first);
      expect(storage.dy, greaterThan(0));
      expect(storage.dy, lessThan(tester.view.physicalSize.height));
    });

    testWidgets('open at login: off, then on; the state is read back', (
      tester,
    ) async {
      final login = FakeOpenAtLogin();
      await openSettings(
        tester,
        auto: true,
        extra: [openAtLoginServiceProvider.overrideWithValue(login)],
      );
      bool on() => tester
          .widget<SwitchListTile>(byKey('auto-transcription-login'))
          .value;
      expect(find.text(en.autoTranscribeOpenAtLoginTitle), findsOneWidget);
      expect(find.text(en.autoTranscribeOpenAtLoginHint), findsOneWidget);
      expect(on(), isFalse);
      await tester.tap(byKey('auto-transcription-login'));
      await tester.pumpAndSettle();
      expect(login.calls, [true]);
      expect(on(), isTrue);
      await tester.tap(byKey('auto-transcription-login'));
      await tester.pumpAndSettle();
      expect(login.calls, [true, false]);
      expect(on(), isFalse);
    });

    testWidgets('open at login already enabled in the system shows on', (
      tester,
    ) async {
      await openSettings(
        tester,
        auto: true,
        extra: [
          openAtLoginServiceProvider.overrideWithValue(
            FakeOpenAtLogin(enabled: true),
          ),
        ],
      );
      expect(
        tester.widget<SwitchListTile>(byKey('auto-transcription-login')).value,
        isTrue,
      );
    });

    testWidgets('a refusal leaves the switch off', (tester) async {
      final login = FakeOpenAtLogin()..refuses = true;
      await openSettings(
        tester,
        auto: true,
        extra: [openAtLoginServiceProvider.overrideWithValue(login)],
      );
      await tester.tap(byKey('auto-transcription-login'));
      await tester.pumpAndSettle();
      expect(login.calls, [true]);
      expect(
        tester.widget<SwitchListTile>(byKey('auto-transcription-login')).value,
        isFalse,
      );
    });

    testWidgets('hidden where the system has no login item (macOS 12)', (
      tester,
    ) async {
      await openSettings(
        tester,
        auto: true,
        extra: [
          openAtLoginServiceProvider.overrideWithValue(
            FakeOpenAtLogin(supported: false),
          ),
        ],
      );
      expect(byKey('auto-transcription-login'), findsNothing);
      expect(find.text(en.autoTranscribeOpenAtLoginTitle), findsNothing);
      // The rest of the Mac section is still there.
      expect(byKey('auto-transcription-model'), findsOneWidget);
    });

    testWidgets('other devices have neither the model row nor the login '
        'switch', (tester) async {
      await openSettings(tester);
      expect(byKey('auto-transcription-model'), findsNothing);
      expect(byKey('auto-transcription-login'), findsNothing);
    });
  });

  group('phone queue list (S13, S14)', () {
    final now = DateTime.now();
    Future<void> openPhone(
      WidgetTester tester, {
      DateTime? lastSeen,
      AutoTranscribe? choice = AutoTranscribe.always,
      String locale = 'en',
      bool section = false,
      List<GeneratedTranscriptEntry> generated = const [],
    }) async {
      await openSettings(
        tester,
        choice: choice,
        stamp: DateTime.utc(2026, 12, 1),
        locale: locale,
        generated: generated,
        macSeen: lastSeen,
      );
      if (section) {
        await reveal(tester, byKey('settings-transcripts-link'));
        await tester.tap(byKey('settings-transcripts-link'));
        await tester.pumpAndSettle();
      } else {
        await reveal(tester, byKey('mac-queue'));
      }
    }

    for (final section in [false, true]) {
      final where = section ? 'Transcripts section' : 'Settings';
      testWidgets('$where: lists the episodes the Mac should do, with the '
          'podcast', (tester) async {
        await openPhone(
          tester,
          lastSeen: now.subtract(const Duration(hours: 5)),
          section: section,
        );
        expect(find.text(en.macQueueTitle(1)), findsOneWidget);
        expect(
          find.descendant(
            of: byKey('mac-queue-row-Pilot'),
            matching: find.text('Pilot'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: byKey('mac-queue-row-Pilot'),
            matching: find.text('Alpha'),
          ),
          findsOneWidget,
        );
        // Old is back catalog (before the setting): not queued.
        expect(byKey('mac-queue-row-Old'), findsNothing);
      });

      testWidgets('$where: seen within 3 days says "Waiting for your '
          'Mac"', (tester) async {
        await openPhone(
          tester,
          lastSeen: now.subtract(const Duration(days: 2, hours: 23)),
          section: section,
        );
        expect(find.text(en.macQueueWaiting), findsOneWidget);
        expect(byKey('mac-queue-offline'), findsNothing);
      });

      testWidgets('$where: seen 5 days ago says how long the Mac has been '
          'offline', (tester) async {
        await openPhone(
          tester,
          lastSeen: now.subtract(const Duration(days: 5, hours: 2)),
          section: section,
        );
        expect(find.text(en.macQueueOffline(5)), findsOneWidget);
        expect(en.macQueueOffline(5), 'Mac not connected for 5 days');
        expect(find.text(en.macQueueWaiting), findsNothing);
      });

      testWidgets('$where: nothing queued shows nothing, whatever the last '
          'seen', (tester) async {
        await openSettings(
          tester,
          choice: AutoTranscribe.never,
          stamp: DateTime.utc(2026, 12, 1),
          macSeen: now.subtract(const Duration(days: 9)),
        );
        if (section) {
          await reveal(tester, byKey('settings-transcripts-link'));
          await tester.tap(byKey('settings-transcripts-link'));
          await tester.pumpAndSettle();
        }
        expect(byKey('mac-queue'), findsNothing);
        expect(find.textContaining('Mac not connected'), findsNothing);
        expect(find.text(en.macQueueWaiting), findsNothing);
      });
    }

    testWidgets('a Mac never seen is waiting, not offline', (tester) async {
      await openPhone(tester);
      expect(find.text(en.macQueueWaiting), findsOneWidget);
    });

    testWidgets('one day is singular', (tester) async {
      expect(en.macQueueOffline(1), 'Mac not connected for 1 day');
      expect(l('es').macQueueOffline(1), 'Mac sin conectar desde 1 día');
      expect(l('es').macQueueOffline(4), 'Mac sin conectar desde 4 días');
      expect(
        l('ca').macQueueOffline(4),
        'Mac sense connectar des de fa 4 dies',
      );
      expect(l('es').macQueueTitle(2), 'En cola en tu Mac · 2');
      expect(l('es').macQueueWaiting, 'Esperando a tu Mac');
    });

    testWidgets('the Mac itself has no such list', (tester) async {
      await openSettings(
        tester,
        auto: true,
        choice: AutoTranscribe.always,
        stamp: DateTime.utc(2026, 12, 1),
        macSeen: now.subtract(const Duration(days: 9)),
      );
      expect(byKey('mac-queue'), findsNothing);
    });
  });

  group('Transcripts section sort and delete failure', () {
    Future<void> openSortable(
      WidgetTester tester, {
      FakeEpisodeTranscripts? transcripts,
      String locale = 'en',
    }) async {
      await openSettings(
        tester,
        podcasts: [alpha, beta],
        transcripts: transcripts,
        locale: locale,
        generated: [
          entry('Old', size: 5000, at: DateTime.utc(2026, 11, 1)),
          entry(
            'Solo',
            podcast: beta,
            size: 9000,
            at: DateTime.utc(2026, 11, 20),
          ),
          entry('Pilot', size: 1000, at: DateTime.utc(2026, 12, 1)),
        ],
      );
      await reveal(tester, byKey('settings-transcripts-link'));
      await tester.tap(byKey('settings-transcripts-link'));
      await tester.pumpAndSettle();
    }

    List<String> order(WidgetTester tester) {
      final rows = ['Old', 'Solo', 'Pilot']
        ..sort(
          (a, b) => tester
              .getTopLeft(byKey('transcript-row-$a'))
              .dy
              .compareTo(tester.getTopLeft(byKey('transcript-row-$b')).dy),
        );
      return rows;
    }

    Future<void> sortBy(WidgetTester tester, String name) async {
      await tester.tap(byKey('transcripts-sort'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
    }

    testWidgets('newest first by default', (tester) async {
      await openSortable(tester);
      expect(order(tester), ['Pilot', 'Solo', 'Old']);
      expect(
        find.text(en.sortButton(en.transcriptsSortNewest)),
        findsOneWidget,
      );
    });

    testWidgets('largest first', (tester) async {
      await openSortable(tester);
      await sortBy(tester, en.transcriptsSortSize);
      expect(order(tester), ['Solo', 'Old', 'Pilot']);
      expect(find.text(en.sortButton(en.transcriptsSortSize)), findsOneWidget);
    });

    testWidgets('by podcast, newest first inside each', (tester) async {
      await openSortable(tester);
      await sortBy(tester, en.transcriptsSortPodcast);
      // Alpha (Pilot, Old) before Beta (Solo).
      expect(order(tester), ['Pilot', 'Old', 'Solo']);
    });

    testWidgets('going back to newest first', (tester) async {
      await openSortable(tester);
      await sortBy(tester, en.transcriptsSortSize);
      await sortBy(tester, en.transcriptsSortNewest);
      expect(order(tester), ['Pilot', 'Solo', 'Old']);
    });

    testWidgets('a failed delete says so; the row is still deleted here', (
      tester,
    ) async {
      final transcripts = ThrowingDeleteTranscripts();
      await openSortable(tester, transcripts: transcripts);
      await tester.tap(byKey('transcript-delete-Pilot'));
      await tester.pumpAndSettle();
      await tester.tap(byKey('transcripts-delete-confirm'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(transcripts.deletedGenerated, [(alpha.feedUrl, 'Pilot')]);
      expect(find.text(en.transcriptsDeleteFailed), findsOneWidget);
    });

    testWidgets('a delete that works shows no error', (tester) async {
      await openSortable(tester);
      await tester.tap(byKey('transcript-delete-Pilot'));
      await tester.pumpAndSettle();
      await tester.tap(byKey('transcripts-delete-confirm'));
      await tester.pumpAndSettle();
      expect(find.text(en.transcriptsDeleteFailed), findsNothing);
    });
  });

  group('delete copy says all your devices', () {
    test('the three delete texts and the failure, in en, es and ca', () {
      for (final (locale, phrase) in [
        ('en', 'all your devices'),
        ('es', 'todos tus dispositivos'),
        ('ca', 'tots els teus dispositius'),
      ]) {
        final t = l(locale);
        expect(t.transcriptDeleteBody, contains(phrase));
        expect(t.generatedDeleteAllBody('1 MB'), contains(phrase));
        expect(t.transcriptsDeleteBody, contains(phrase));
        expect(t.transcriptsDeleteFailed, isNotEmpty);
      }
      expect(
        l('es').podcastAutoTranscribeNote,
        contains('«Siempre» funciona aunque'),
      );
      expect(en.podcastAutoTranscribeNote, contains('works even with'));
    });
  });

  group('per-podcast setting', () {
    Future<FakePodcastPlaybackSettingsRepository> openPodcast(
      WidgetTester tester, {
      AutoTranscribe? initial,
      String locale = 'en',
    }) async {
      final repo = FakePodcastPlaybackSettingsRepository();
      if (initial != null) {
        repo.seed(
          alpha.feedUrl,
          PodcastPlaybackSettings(autoTranscribe: initial),
        );
      }
      await pumpApp(
        tester,
        FakePodcastRepository([alpha]),
        locale: locale,
        podcastPlayback: repo,
      );
      await tester.tap(libraryPodcast('Alpha'));
      await tester.pumpAndSettle();
      await tester.tap(byKey('podcast-settings'));
      await tester.pumpAndSettle();
      await reveal(tester, byKey('podcast-auto-transcribe'));
      return repo;
    }

    testWidgets('follows the general setting by default and shows it', (
      tester,
    ) async {
      await openPodcast(tester);
      expect(find.text(en.podcastAutoTranscribeTitle), findsOneWidget);
      expect(
        find.descendant(
          of: byKey('podcast-auto-transcribe'),
          matching: find.text(en.podcastAutoTranscribeUseGeneral),
        ),
        findsOneWidget,
      );
    });

    for (final (key, choice) in [
      ('always', AutoTranscribe.always),
      ('never', AutoTranscribe.never),
    ]) {
      testWidgets('choosing $key writes it', (tester) async {
        final repo = await openPodcast(tester);
        await tester.tap(byKey('podcast-auto-transcribe'));
        await tester.pumpAndSettle();
        await tester.tap(byKey('podcast-auto-transcribe-$key'));
        await tester.pumpAndSettle();
        expect(repo.autoTranscribeCalls, [(alpha.feedUrl, choice)]);
        expect(repo.of(alpha.feedUrl).autoTranscribe, choice);
      });
    }

    testWidgets('going back to the general setting writes null', (
      tester,
    ) async {
      final repo = await openPodcast(tester, initial: AutoTranscribe.never);
      await tester.tap(byKey('podcast-auto-transcribe'));
      await tester.pumpAndSettle();
      await tester.tap(byKey('podcast-auto-transcribe-general'));
      await tester.pumpAndSettle();
      expect(repo.autoTranscribeCalls, [(alpha.feedUrl, null)]);
    });

    testWidgets('dismissing the choice writes nothing', (tester) async {
      final repo = await openPodcast(tester);
      await tester.tap(byKey('podcast-auto-transcribe'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(repo.autoTranscribeCalls, isEmpty);
    });
  });

  group('Transcripts section', () {
    Future<FakeEpisodeTranscripts> openSection(
      WidgetTester tester, {
      bool auto = false,
      List<GeneratedTranscriptEntry> generated = const [],
      bool quotaFull = false,
      FakeQueue? queue,
      String locale = 'en',
    }) async {
      final transcripts = FakeEpisodeTranscripts();
      await openSettings(
        tester,
        auto: auto,
        prefs: auto
            ? FakeAutoTranscriptionPreferences(DateTime.utc(2026, 12, 1))
            : null,
        generated: generated,
        quotaFull: quotaFull,
        queue: queue,
        locale: locale,
        transcripts: transcripts,
      );
      await reveal(tester, byKey('settings-transcripts-link'));
      await tester.tap(byKey('settings-transcripts-link'));
      await tester.pumpAndSettle();
      return transcripts;
    }

    testWidgets('lists each transcript with episode, podcast, origin and '
        'size', (tester) async {
      await openSection(
        tester,
        generated: [
          entry('Pilot', size: 58000, platform: 'macos', other: true),
          entry('Old', size: 44000, platform: 'ios'),
          entry('Third', size: 1500000, platform: 'android', other: true),
        ],
      );
      expect(find.text('Pilot'), findsOneWidget);
      expect(
        find.descendant(
          of: byKey('transcript-row-Pilot'),
          matching: find.textContaining(en.transcriptsOriginYourMac),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: byKey('transcript-row-Old'),
          matching: find.textContaining(en.transcriptsOriginThisDevice),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: byKey('transcript-row-Third'),
          matching: find.textContaining(en.transcriptsOriginOtherDevice),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: byKey('transcript-row-Pilot'),
          matching: find.textContaining('58 KB'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: byKey('transcript-row-Pilot'),
          matching: find.textContaining('Alpha'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a transcript of a Windows or Linux computer says "your '
        'computer"', (tester) async {
      await openSection(
        tester,
        generated: [entry('Pilot', platform: 'linux', other: true)],
      );
      expect(
        find.descendant(
          of: byKey('transcript-row-Pilot'),
          matching: find.textContaining(en.transcriptsOriginYourComputer),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a transcript of an episode that is no longer known still '
        'shows', (tester) async {
      await openSection(tester, generated: [entry('Gone')]);
      expect(byKey('transcript-row-Gone'), findsOneWidget);
    });

    testWidgets('empty state', (tester) async {
      await openSection(tester);
      expect(byKey('transcripts-empty'), findsOneWidget);
      expect(find.text(en.transcriptsEmptyTitle), findsOneWidget);
    });

    testWidgets('delete asks first and says it is deleted everywhere; '
        'cancel keeps it', (tester) async {
      final transcripts = await openSection(
        tester,
        generated: [entry('Pilot')],
      );
      await tester.tap(byKey('transcript-delete-Pilot'));
      await tester.pumpAndSettle();
      expect(find.text(en.transcriptsDeleteTitle('Pilot')), findsOneWidget);
      expect(find.text(en.transcriptsDeleteBody), findsOneWidget);
      expect(en.transcriptsDeleteBody, contains('deleted on all your devices'));
      await tester.tap(find.text(en.dialogCancel));
      await tester.pumpAndSettle();
      expect(transcripts.deletedGenerated, isEmpty);
      expect(byKey('transcript-row-Pilot'), findsOneWidget);
    });

    testWidgets('confirming deletes that episode only', (tester) async {
      final transcripts = await openSection(
        tester,
        generated: [entry('Pilot'), entry('Old')],
      );
      await tester.tap(byKey('transcript-delete-Pilot'));
      await tester.pumpAndSettle();
      await tester.tap(byKey('transcripts-delete-confirm'));
      await tester.pumpAndSettle();
      expect(transcripts.deletedGenerated, [(alpha.feedUrl, 'Pilot')]);
    });

    testWidgets('quota full: banner with the way out', (tester) async {
      await openSection(tester, generated: [entry('Pilot')], quotaFull: true);
      expect(byKey('transcripts-quota-banner'), findsOneWidget);
      expect(find.text(en.transcriptsQuotaFullTitle), findsOneWidget);
    });

    testWidgets('quota not full: no banner', (tester) async {
      await openSection(tester, generated: [entry('Pilot')]);
      expect(byKey('transcripts-quota-banner'), findsNothing);
    });

    testWidgets('the Mac shows why the queue is paused', (tester) async {
      await openSection(
        tester,
        auto: true,
        generated: [entry('Pilot')],
        queue: FakeQueue(
          state: const AutoTranscriptionPaused(
            AutoTranscriptionPauseReason.quotaFull,
          ),
        ),
      );
      expect(
        find.descendant(
          of: byKey('transcripts-queue-status'),
          matching: find.text(en.autoTranscribePausedQuota),
        ),
        findsOneWidget,
      );
    });

    testWidgets('other devices have no queue line', (tester) async {
      await openSection(tester, generated: [entry('Pilot')]);
      expect(byKey('transcripts-queue-status'), findsNothing);
    });
  });

  group('marks on episodes', () {
    Future<void> openPodcast(
      WidgetTester tester, {
      bool auto = false,
      List<GeneratedTranscriptEntry> generated = const [],
      FakeQueue? queue,
      AutoTranscribe? choice,
      DateTime? stamp,
      String locale = 'en',
    }) async {
      final repo = FakePodcastPlaybackSettingsRepository();
      if (choice != null) {
        repo.seed(
          alpha.feedUrl,
          PodcastPlaybackSettings(autoTranscribe: choice),
        );
      }
      await pumpApp(
        tester,
        FakePodcastRepository([alpha]),
        locale: locale,
        podcastPlayback: repo,
        generatedTranscripts: generated,
        podcastAutoStamp: stamp,
        overrides: [
          platformServicesProvider.overrideWithValue(services(auto: auto)),
          autoTranscriptionQueueProvider.overrideWithValue(
            queue ?? FakeQueue(),
          ),
        ],
      );
      await tester.tap(libraryPodcast('Alpha'));
      await tester.pumpAndSettle();
    }

    Finder markOf(String guid) => byKey('transcript-mark-$guid');

    testWidgets('transcribed by the Mac (another device)', (tester) async {
      await openPodcast(
        tester,
        generated: [entry('Pilot', platform: 'macos', other: true)],
      );
      expect(
        find.descendant(
          of: markOf('Pilot'),
          matching: find.text(en.transcriptMarkByMac),
        ),
        findsOneWidget,
      );
      expect(markOf('Old'), findsNothing);
    });

    testWidgets('transcribed by a Windows or Linux computer: the generic '
        'mark', (tester) async {
      for (final platform in ['windows', 'linux']) {
        await openPodcast(
          tester,
          generated: [entry('Pilot', platform: platform, other: true)],
        );
        expect(
          find.descendant(
            of: markOf('Pilot'),
            matching: find.text(en.transcriptMarkByComputer),
          ),
          findsOneWidget,
          reason: platform,
        );
        expect(find.text(en.transcriptMarkByMac), findsNothing);
      }
    });

    testWidgets('elsewhere: pending says "computer" once a Windows or Linux '
        'one is known, "Mac" otherwise', (tester) async {
      await openPodcast(
        tester,
        choice: AutoTranscribe.always,
        stamp: DateTime.utc(2026, 12, 1),
        generated: [entry('Old', platform: 'windows', other: true)],
      );
      expect(
        find.descendant(
          of: markOf('Pilot'),
          matching: find.text(en.transcriptMarkPendingComputer),
        ),
        findsOneWidget,
      );
    });

    testWidgets('elsewhere: pending with only Macs known stays "Mac"', (
      tester,
    ) async {
      await openPodcast(
        tester,
        choice: AutoTranscribe.always,
        stamp: DateTime.utc(2026, 12, 1),
        generated: [entry('Old', platform: 'macos', other: true)],
      );
      expect(
        find.descendant(
          of: markOf('Pilot'),
          matching: find.text(en.transcriptMarkPending),
        ),
        findsOneWidget,
      );
    });

    testWidgets('transcribed on this Mac also says so', (tester) async {
      await openPodcast(
        tester,
        auto: true,
        generated: [entry('Pilot', platform: 'macos')],
      );
      expect(markOf('Pilot'), findsOneWidget);
    });

    testWidgets('transcribed by a phone: no Mac mark', (tester) async {
      await openPodcast(
        tester,
        generated: [entry('Pilot', platform: 'ios', other: true)],
      );
      expect(markOf('Pilot'), findsNothing);
    });

    testWidgets('on the Mac, pending comes from the queue', (tester) async {
      await openPodcast(
        tester,
        auto: true,
        queue: FakeQueue(
          pending: [AutoTranscriptionItem(alpha, alpha.episodes.first)],
        ),
      );
      expect(
        find.descendant(
          of: markOf('Pilot'),
          matching: find.text(en.transcriptMarkPending),
        ),
        findsOneWidget,
      );
      expect(markOf('Old'), findsNothing);
    });

    testWidgets('on the Mac, the other devices\' inference is not used', (
      tester,
    ) async {
      await openPodcast(
        tester,
        auto: true,
        choice: AutoTranscribe.always,
        stamp: DateTime.utc(2026, 12, 1),
      );
      expect(markOf('Pilot'), findsNothing);
    });

    testWidgets('elsewhere: pending only for an "always" podcast, for an '
        'episode newer than the setting, with no transcript', (tester) async {
      await openPodcast(
        tester,
        choice: AutoTranscribe.always,
        stamp: DateTime.utc(2026, 12, 1),
      );
      expect(
        find.descendant(
          of: markOf('Pilot'),
          matching: find.text(en.transcriptMarkPending),
        ),
        findsOneWidget,
      );
      // Published before the setting was made: the back catalog.
      expect(markOf('Old'), findsNothing);
    });

    testWidgets('elsewhere: no mark without "always" or without a stamp', (
      tester,
    ) async {
      await openPodcast(tester, stamp: DateTime.utc(2026, 12, 1));
      expect(markOf('Pilot'), findsNothing);
    });

    testWidgets('elsewhere: no mark for "never" or an unknown stamp', (
      tester,
    ) async {
      await openPodcast(
        tester,
        choice: AutoTranscribe.never,
        stamp: DateTime.utc(2026, 12, 1),
      );
      expect(markOf('Pilot'), findsNothing);
    });

    testWidgets('elsewhere: a transcript that exists is never "pending"', (
      tester,
    ) async {
      await openPodcast(
        tester,
        choice: AutoTranscribe.always,
        stamp: DateTime.utc(2026, 12, 1),
        generated: [entry('Pilot', platform: 'ios', other: true)],
      );
      expect(markOf('Pilot'), findsNothing);
    });

    testWidgets('the episode detail says it', (tester) async {
      await openPodcast(
        tester,
        generated: [entry('Pilot', platform: 'macos', other: true)],
      );
      await tester.tap(find.text('Pilot'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: byKey('episode-transcript-mark'),
          matching: find.text(en.transcriptMarkByMac),
        ),
        findsOneWidget,
      );
      expect(find.text(en.transcriptsManage), findsOneWidget);
    });

    testWidgets('the episode detail of a pending one has no action', (
      tester,
    ) async {
      await openPodcast(
        tester,
        choice: AutoTranscribe.always,
        stamp: DateTime.utc(2026, 12, 1),
      );
      await tester.tap(find.text('Pilot'));
      await tester.pumpAndSettle();
      expect(find.text(en.transcriptMarkPending), findsOneWidget);
      expect(find.text(en.transcriptMarkPendingHint), findsOneWidget);
      expect(find.text(en.transcriptsManage), findsNothing);
    });

    testWidgets('in Spanish', (tester) async {
      final es = l('es');
      await openPodcast(
        tester,
        locale: 'es',
        generated: [entry('Pilot', platform: 'macos', other: true)],
      );
      expect(find.text('Transcrito por tu Mac'), findsOneWidget);
      expect(es.transcriptMarkPending, 'En cola en tu Mac');
      expect(
        es.autoTranscribeTitle,
        'Transcribir automáticamente los episodios nuevos',
      );
      expect(
        es.autoTranscribeReadOnlyTitle,
        'Las transcripciones las hace tu Mac y aparecen aquí solas.',
      );
      expect(
        es.transcriptsDeleteBody,
        contains('Se borra en todos tus dispositivos'),
      );
      expect(es.podcastAutoTranscribeUseGeneral, 'Usar el ajuste general');
      expect(es.transcriptGeneratedOnMac, 'Transcripción generada en tu Mac');
    });
  });

  group('transcript sheet label', () {
    Future<void> openSheet(
      WidgetTester tester,
      List<GeneratedTranscriptEntry> generated,
    ) async {
      final transcripts = FakeEpisodeTranscripts()
        ..generated['Pilot'] = [
          const TranscriptSegment(start: Duration(seconds: 5), text: 'Hola'),
        ];
      await pumpApp(
        tester,
        FakePodcastRepository([alpha]),
        transcripts: transcripts,
        generatedTranscripts: generated,
      );
      unawaited(
        showTranscriptSheet(
          tester.element(find.byType(Scaffold).first),
          podcast: alpha,
          episode: alpha.episodes.first,
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a transcript made by the Mac on another device', (
      tester,
    ) async {
      await openSheet(tester, [entry('Pilot', platform: 'macos', other: true)]);
      expect(find.text(en.transcriptGeneratedOnMac), findsOneWidget);
      expect(find.text(en.transcribeGeneratedLabel), findsNothing);
    });

    testWidgets('a transcript made by a Windows or Linux computer', (
      tester,
    ) async {
      await openSheet(tester, [
        entry('Pilot', platform: 'windows', other: true),
      ]);
      expect(find.text(en.transcriptGeneratedOnComputer), findsOneWidget);
      expect(find.text(en.transcriptGeneratedOnMac), findsNothing);
    });

    testWidgets('one made on this device keeps the usual label', (
      tester,
    ) async {
      await openSheet(tester, [entry('Pilot', platform: 'macos')]);
      expect(find.text(en.transcribeGeneratedLabel), findsOneWidget);
      expect(find.text(en.transcriptGeneratedOnMac), findsNothing);
    });

    testWidgets('one from a phone keeps the usual label', (tester) async {
      await openSheet(tester, [entry('Pilot', platform: 'ios', other: true)]);
      expect(find.text(en.transcribeGeneratedLabel), findsOneWidget);
    });
  });

  group('shell', () {
    testWidgets('the Mac keeps the queue alive from the app shell', (
      tester,
    ) async {
      var created = 0;
      await pumpApp(
        tester,
        FakePodcastRepository([alpha]),
        overrides: [
          platformServicesProvider.overrideWithValue(services(auto: true)),
          autoTranscriptionQueueProvider.overrideWith((ref) {
            created++;
            return FakeQueue();
          }),
        ],
      );
      expect(created, 1);
    });

    testWidgets('elsewhere the queue is never created', (tester) async {
      var created = 0;
      await pumpApp(
        tester,
        FakePodcastRepository([alpha]),
        overrides: [
          platformServicesProvider.overrideWithValue(services()),
          autoTranscriptionQueueProvider.overrideWith((ref) {
            created++;
            return FakeQueue();
          }),
        ],
      );
      expect(created, 0);
    });

    Future<void> wide(WidgetTester tester, {required bool auto}) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1300, 900);
      addTearDown(tester.view.reset);
      await pumpApp(
        tester,
        FakePodcastRepository([alpha]),
        tab: ShellTab.home,
        generatedTranscripts: [entry('Pilot')],
        overrides: [
          platformServicesProvider.overrideWithValue(services(auto: auto)),
          autoTranscriptionQueueProvider.overrideWithValue(FakeQueue()),
        ],
      );
    }

    testWidgets('the Mac sidebar has the Transcripts entry', (tester) async {
      await wide(tester, auto: true);
      expect(
        find.descendant(
          of: byKey('sidebar'),
          matching: byKey('sidebar-transcripts'),
        ),
        findsOneWidget,
      );
      await tester.tap(byKey('sidebar-transcripts'));
      await tester.pumpAndSettle();
      expect(byKey('transcripts-title'), findsOneWidget);
    });

    testWidgets('a sidebar without the queue has no such entry', (
      tester,
    ) async {
      await wide(tester, auto: false);
      expect(byKey('sidebar'), findsOneWidget);
      expect(byKey('sidebar-transcripts'), findsNothing);
    });
  });
}
