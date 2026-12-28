import 'package:blackholecast/ui/settings/settings_screen.dart'
    show SettingsSection;
import 'package:blackholecast/domain/playback_effects.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

/// Settings → Playback: silence trimming and voice boost (listen-better,
/// S2/S3), local for now.
class _FailingEffects extends InMemoryPlaybackEffects {
  @override
  Future<void> setBoost(bool enabled) async => throw StateError('disk full');
}

void main() {
  Future<InMemoryPlaybackEffects> open(
    WidgetTester tester, {
    String locale = 'en',
    TargetPlatform platform = TargetPlatform.iOS,
    PlaybackEffects initial = PlaybackEffects.none,
    InMemoryPlaybackEffects? using,
  }) async {
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final store = using ?? InMemoryPlaybackEffects(initial);
    await pumpApp(
      tester,
      FakePodcastRepository(),
      locale: locale,
      overrides: [playbackEffectsStoreProvider.overrideWithValue(store)],
    );
    await openSettingsSection(
      tester,
      lookupAppLocalizations(Locale(locale)).settingsTitle,
      SettingsSection.playback,
    );
    return store;
  }

  final en = lookupAppLocalizations(const Locale('en'));

  testWidgets('iOS: both settings sit in Playback, off by default', (
    tester,
  ) async {
    await open(tester);
    expect(find.text(en.settingsTrimSilences), findsOneWidget);
    expect(find.text(en.settingsVoiceBoost), findsOneWidget);
    final trimTile = find.ancestor(
      of: find.text(en.settingsTrimSilences),
      matching: find.byType(ListTile),
    );
    expect(
      find.descendant(of: trimTile, matching: find.text(en.trimLevelOff)),
      findsOneWidget,
    );
    final boost = tester.widget<SwitchListTile>(
      find.ancestor(
        of: find.text(en.settingsVoiceBoost),
        matching: find.byType(SwitchListTile),
      ),
    );
    expect(boost.value, isFalse);
    // Inside the Playback section, below the skip rows, above the queue
    // switches.
    expect(
      tester.getTopLeft(find.text(en.settingsTrimSilences)).dy,
      greaterThan(tester.getTopLeft(find.text(en.settingsSkipForward)).dy),
    );
    expect(
      tester.getTopLeft(find.text(en.settingsVoiceBoost)).dy,
      lessThan(tester.getTopLeft(find.text(en.settingsAutoplayQueue)).dy),
    );
  });

  testWidgets('choosing a trim level applies and persists at once', (
    tester,
  ) async {
    final store = await open(tester);
    await tester.tap(find.text(en.settingsTrimSilences));
    await tester.pumpAndSettle();
    for (final label in [
      en.trimLevelOff,
      en.trimLevelLight,
      en.trimLevelMedium,
      en.trimLevelStrong,
    ]) {
      expect(find.text(label), findsWidgets);
    }
    await tester.tap(find.text(en.trimLevelMedium));
    await tester.pumpAndSettle();
    expect(store.current.trim, TrimLevel.medium);
    expect(find.text(en.trimLevelMedium), findsOneWidget); // the subtitle
  });

  testWidgets('the voice boost switch toggles the effect', (tester) async {
    final store = await open(tester);
    await tester.tap(find.text(en.settingsVoiceBoost));
    await tester.pumpAndSettle();
    expect(store.current.boost, isTrue);
    await tester.tap(find.text(en.settingsVoiceBoost));
    await tester.pumpAndSettle();
    expect(store.current.boost, isFalse);
  });

  testWidgets('a failed save is reported, not thrown', (tester) async {
    await open(tester, using: _FailingEffects());
    await tester.tap(find.text(en.settingsVoiceBoost));
    await tester.pumpAndSettle();
    expect(find.text(en.settingsEffectsSaveFailed), findsOneWidget);
  });

  testWidgets('shows what is stored', (tester) async {
    await open(
      tester,
      initial: const PlaybackEffects(trim: TrimLevel.strong, boost: true),
    );
    final trimTile = find.ancestor(
      of: find.text(en.settingsTrimSilences),
      matching: find.byType(ListTile),
    );
    expect(
      find.descendant(of: trimTile, matching: find.text(en.trimLevelStrong)),
      findsOneWidget,
    );
    expect(
      tester
          .widget<SwitchListTile>(
            find.ancestor(
              of: find.text(en.settingsVoiceBoost),
              matching: find.byType(SwitchListTile),
            ),
          )
          .value,
      isTrue,
    );
  });

  testWidgets('Android shows both settings, with the note for every '
      'episode (streamed too)', (tester) async {
    final store = await open(tester, platform: TargetPlatform.android);
    expect(find.text(en.settingsTrimSilences), findsOneWidget);
    expect(find.text(en.settingsVoiceBoost), findsOneWidget);
    expect(find.text(en.settingsEffectsNoteAll), findsOneWidget);
    expect(find.text(en.settingsEffectsNote), findsNothing);
    await tester.tap(find.text(en.settingsTrimSilences));
    await tester.pumpAndSettle();
    await tester.tap(find.text(en.trimLevelMedium));
    await tester.pumpAndSettle();
    expect(store.current.trim, TrimLevel.medium);
  });

  testWidgets('iOS keeps the downloaded-only note', (tester) async {
    await open(tester);
    expect(find.text(en.settingsEffectsNote), findsOneWidget);
    expect(find.text(en.settingsEffectsNoteAll), findsNothing);
  });

  testWidgets('macOS shows both settings with the downloaded-only note, '
      'and they save', (tester) async {
    final store = await open(tester, platform: TargetPlatform.macOS);
    expect(find.text(en.settingsTrimSilences), findsOneWidget);
    expect(find.text(en.settingsVoiceBoost), findsOneWidget);
    expect(find.text(en.settingsEffectsNote), findsOneWidget);
    expect(find.text(en.settingsEffectsNoteAll), findsNothing);
    await tester.tap(find.text(en.settingsTrimSilences));
    await tester.pumpAndSettle();
    await tester.tap(find.text(en.trimLevelStrong));
    await tester.pumpAndSettle();
    expect(store.current.trim, TrimLevel.strong);
  });

  for (final platform in [TargetPlatform.linux, TargetPlatform.windows]) {
    testWidgets('$platform has no engine: the settings are hidden', (
      tester,
    ) async {
      await open(tester, platform: platform);
      expect(find.text(en.settingsSectionPlayback), findsOneWidget);
      expect(find.text(en.settingsTrimSilences), findsNothing);
      expect(find.text(en.settingsVoiceBoost), findsNothing);
    });
  }

  for (final locale in ['es', 'ca']) {
    testWidgets('$locale has its own strings', (tester) async {
      await open(tester, locale: locale);
      final l10n = lookupAppLocalizations(Locale(locale));
      for (final pair in [
        (l10n.settingsTrimSilences, en.settingsTrimSilences),
        (l10n.settingsVoiceBoost, en.settingsVoiceBoost),
        (l10n.settingsVoiceBoostHint, en.settingsVoiceBoostHint),
        (l10n.settingsEffectsNote, en.settingsEffectsNote),
        (l10n.settingsEffectsNoteAll, en.settingsEffectsNoteAll),
        (l10n.trimLevelLight, en.trimLevelLight),
        (l10n.trimLevelMedium, en.trimLevelMedium),
        (l10n.trimLevelStrong, en.trimLevelStrong),
        (l10n.trimLevelOff, en.trimLevelOff),
      ]) {
        expect(pair.$1, isNotEmpty);
        expect(pair.$1, isNot(pair.$2));
      }
      expect(find.text(l10n.settingsTrimSilences), findsOneWidget);
    });
  }
}
