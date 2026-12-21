import 'package:blackholecast/ui/settings/settings_screen.dart'
    show SettingsSection;
import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/transcription_model.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_model_manager.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_transcription_speed_store.dart';
import '../support/pump_app.dart';

AppLocalizations l(String locale) => lookupAppLocalizations(Locale(locale));

/// Streams deliver on a later microtask: two frames show their effect.
Future<void> flush(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

Finder byKey(String id) => find.byKey(ValueKey(id));

Future<void> open(
  WidgetTester tester,
  FakeModelManager manager, {
  FakeTranscriptionModelPreferences? prefs,
  String locale = 'en',
  TargetPlatform platform = TargetPlatform.iOS,
  Map<TranscriptionModelId, double> speeds = const {},
}) async {
  await pumpApp(
    tester,
    FakePodcastRepository(),
    locale: locale,
    overrides: [
      platformServicesProvider.overrideWithValue(platformServicesFor(platform)),
    ],
    modelManager: manager,
    speedStore: FakeTranscriptionSpeedStore(speeds),
    modelPreferences: prefs ?? FakeTranscriptionModelPreferences(),
  );
  await openSettingsSection(
    tester,
    l(locale).settingsTitle,
    SettingsSection.downloads,
  );
  await tester.scrollUntilVisible(
    byKey('model-row-standard'),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await flush(tester);
}

void main() {
  final en = l('en');

  group('measured speed (android-transcription T3/T4)', () {
    FakeModelManager ready() =>
        FakeModelManager()
          ..set(TranscriptionModelId.standard, const ModelStatus.ready());

    testWidgets('slower than the audio: "~1.5× the audio length"', (
      tester,
    ) async {
      await open(
        tester,
        ready(),
        speeds: {TranscriptionModelId.standard: 1.52},
      );
      expect(
        find.text(
          '190.1 MB · ${en.modelStateReady} · ${en.modelDefaultMark} · '
          '${en.modelSpeedSlower('1.5')}',
        ),
        findsOneWidget,
      );
    });

    testWidgets('faster than the audio: "about 10× faster"', (tester) async {
      await open(tester, ready(), speeds: {TranscriptionModelId.standard: 0.1});
      expect(find.textContaining(en.modelSpeedFaster('10')), findsOneWidget);
    });

    testWidgets('a couple of times faster keeps a decimal', (tester) async {
      await open(tester, ready(), speeds: {TranscriptionModelId.standard: 0.4});
      expect(find.textContaining(en.modelSpeedFaster('2.5')), findsOneWidget);
    });

    testWidgets('no measurement, or a model that is not on the device: no '
        'speed', (tester) async {
      await open(tester, ready());
      expect(
        find.text('190.1 MB · ${en.modelStateReady} · ${en.modelDefaultMark}'),
        findsOneWidget,
      );
    });

    testWidgets('a speed of a model that is not downloaded is not shown', (
      tester,
    ) async {
      await open(
        tester,
        FakeModelManager(),
        speeds: {TranscriptionModelId.standard: 1.52},
      );
      expect(
        find.text('190.1 MB · ${en.modelStateAbsent} · ${en.modelDefaultMark}'),
        findsOneWidget,
      );
    });

    testWidgets('in Spanish: decimal comma and the Spanish words', (
      tester,
    ) async {
      final es = l('es');
      await open(
        tester,
        ready(),
        locale: 'es',
        speeds: {TranscriptionModelId.standard: 1.52},
      );
      expect(find.textContaining(es.modelSpeedSlower('1,5')), findsOneWidget);
      expect(es.modelSpeedSlower('1,5'), '~1,5× la duración del audio');
      expect(es.modelSpeedFaster('10'), 'unas 10× más rápido que el audio');
    });
  });

  testWidgets('Android: the section is in Settings (it has on-device '
      'transcription)', (tester) async {
    await open(tester, FakeModelManager(), platform: TargetPlatform.android);
    expect(find.text(en.settingsTranscriptionModels), findsOneWidget);
    expect(byKey('model-row-standard'), findsOneWidget);
  });

  testWidgets('a platform without on-device transcription: the section is '
      'not in Settings', (tester) async {
    await pumpApp(
      tester,
      FakePodcastRepository(),
      modelManager: FakeModelManager(),
      overrides: [
        platformServicesProvider.overrideWithValue(
          platformServicesFor(TargetPlatform.fuchsia),
        ),
      ],
    );
    await openSettingsSection(
      tester,
      en.settingsTitle,
      SettingsSection.downloads,
    );
    await tester.scrollUntilVisible(
      find.text(en.settingsStorageImages),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text(en.settingsStorage), findsOneWidget);
    expect(find.text(en.settingsTranscriptionModels), findsNothing);
    expect(byKey('model-row-standard'), findsNothing);
  });

  testWidgets('lists both models with size and state', (tester) async {
    await open(tester, FakeModelManager());
    expect(find.text(en.settingsTranscriptionModels), findsOneWidget);
    expect(find.text(en.modelNameStandard), findsWidgets);
    expect(find.text(en.modelNameBest), findsWidgets);
    expect(
      find.text('190.1 MB · ${en.modelStateAbsent} · ${en.modelDefaultMark}'),
      findsOneWidget,
    );
    expect(find.text('574.0 MB · ${en.modelStateAbsent}'), findsOneWidget);
    expect(find.text(en.modelActionDownload), findsNWidgets(2));
  });

  testWidgets('Download starts the download of that model', (tester) async {
    final manager = FakeModelManager();
    await open(tester, manager);
    await tester.tap(byKey('model-action-best'));
    await flush(tester);
    expect(manager.downloads, [TranscriptionModelId.best]);
  });

  testWidgets('shows progress with a cancel action', (tester) async {
    final manager = FakeModelManager();
    await open(tester, manager);
    manager.set(
      TranscriptionModelId.standard,
      const ModelStatus.downloading(received: 100000000, total: 190085487),
    );
    await flush(tester);
    expect(find.textContaining(en.modelStateDownloading(52)), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(byKey('model-action-standard'));
    await flush(tester);
    expect(manager.cancels, [TranscriptionModelId.standard]);
    expect(manager.deletes, isEmpty);
  });

  testWidgets('verifying shows a neutral state with no action', (tester) async {
    final manager = FakeModelManager();
    await open(tester, manager);
    manager.set(TranscriptionModelId.standard, const ModelStatus.verifying());
    await flush(tester);
    expect(find.textContaining(en.modelStateVerifying), findsOneWidget);
    expect(byKey('model-action-standard'), findsNothing);
  });

  testWidgets('paused shows its reason and can resume', (tester) async {
    final manager = FakeModelManager();
    await open(tester, manager);
    manager.set(
      TranscriptionModelId.best,
      const ModelStatus.paused(
        received: 114808239,
        total: 574041195,
        failure: ModelFailure.wifiRequired,
      ),
    );
    await flush(tester);
    expect(find.textContaining(en.modelStatePaused(20)), findsOneWidget);
    expect(find.text(en.modelFailureWifiRequired), findsOneWidget);
    expect(find.text(en.modelActionResume), findsOneWidget);
    await tester.tap(byKey('model-action-best'));
    await flush(tester);
    expect(manager.downloads, [TranscriptionModelId.best]);
  });

  testWidgets('every failure has its own message', (tester) async {
    final manager = FakeModelManager();
    await open(tester, manager);
    final expected = <(ModelFailure, String)>[
      (ModelFailure.noNetwork, en.modelFailureNoNetwork),
      (ModelFailure.wifiRequired, en.modelFailureWifiRequired),
      (ModelFailure.network, en.modelFailureNetwork),
      (ModelFailure.server, en.modelFailureServer),
      (ModelFailure.corrupt, en.modelFailureCorrupt),
      (ModelFailure.storage, en.modelFailureStorage),
    ];
    for (final (failure, message) in expected) {
      manager.set(
        TranscriptionModelId.standard,
        ModelStatus.absent(failure: failure),
      );
      await flush(tester);
      expect(find.text(message), findsOneWidget, reason: '$failure');
    }
    manager.set(
      TranscriptionModelId.standard,
      const ModelStatus.absent(
        failure: ModelFailure.insufficientSpace,
        neededBytes: 190185487,
      ),
    );
    await flush(tester);
    expect(
      find.text(en.modelFailureInsufficientSpace('190.2 MB')),
      findsOneWidget,
    );
  });

  testWidgets('a ready model can be deleted after a confirmation', (
    tester,
  ) async {
    final manager = FakeModelManager();
    await open(tester, manager);
    manager.set(TranscriptionModelId.standard, const ModelStatus.ready());
    await flush(tester);
    expect(
      find.text('190.1 MB · ${en.modelStateReady} · ${en.modelDefaultMark}'),
      findsOneWidget,
    );

    await tester.tap(byKey('model-action-standard'));
    await tester.pumpAndSettle();
    expect(
      find.text(en.modelDeleteTitle(en.modelNameStandard)),
      findsOneWidget,
    );
    expect(find.text(en.modelDeleteBody('190.1 MB')), findsOneWidget);
    expect(manager.deletes, isEmpty);

    await tester.tap(find.text(en.dialogCancel));
    await tester.pumpAndSettle();
    expect(manager.deletes, isEmpty);

    await tester.tap(byKey('model-action-standard'));
    await tester.pumpAndSettle();
    await tester.tap(byKey('model-delete-confirm'));
    await tester.pumpAndSettle();
    expect(manager.deletes, [TranscriptionModelId.standard]);
    expect(find.text(en.modelActionDownload), findsNWidgets(2));
  });

  testWidgets('the default model selector shows and changes the choice', (
    tester,
  ) async {
    final prefs = FakeTranscriptionModelPreferences();
    await open(tester, FakeModelManager(), prefs: prefs);
    final selector = find.byType(SegmentedButton<TranscriptionModelId>);
    await tester.scrollUntilVisible(
      selector,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text(en.modelDefaultTitle), findsOneWidget);
    expect(
      tester.widget<SegmentedButton<TranscriptionModelId>>(selector).selected,
      {TranscriptionModelId.standard},
    );

    await tester.tap(
      find.descendant(of: selector, matching: find.text(en.modelNameBest)),
    );
    await flush(tester);
    expect(prefs.value, TranscriptionModelId.best);
    expect(
      tester.widget<SegmentedButton<TranscriptionModelId>>(selector).selected,
      {TranscriptionModelId.best},
    );
    expect(
      find.text('574.0 MB · ${en.modelStateAbsent} · ${en.modelDefaultMark}'),
      findsOneWidget,
    );
  });

  testWidgets('the Wi-Fi and licence note is shown', (tester) async {
    await open(tester, FakeModelManager());
    await tester.scrollUntilVisible(
      find.text(en.modelsNote),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text(en.modelsNote), findsOneWidget);
  });

  for (final locale in ['es', 'ca']) {
    testWidgets('is translated in $locale', (tester) async {
      await open(tester, FakeModelManager(), locale: locale);
      final t = l(locale);
      expect(
        t.settingsTranscriptionModels,
        isNot(en.settingsTranscriptionModels),
      );
      expect(t.modelActionDownload, isNot(en.modelActionDownload));
      expect(t.modelNameBest, isNot(en.modelNameBest));
      expect(find.text(t.settingsTranscriptionModels), findsOneWidget);
      expect(find.text(t.modelActionDownload), findsNWidgets(2));
    });
  }
}
