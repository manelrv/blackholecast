import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/fake_download_manager.dart';
import '../support/fake_network_status.dart';
import '../support/fake_thermal_monitor.dart';
import '../support/fake_transcription_engine.dart';
import '../support/fake_transcription_speed_store.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    // The real model manager and speed check; only what touches the device
    // is replaced.
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        httpClientProvider.overrideWithValue(
          MockClient((_) async => http.Response('', 404)),
        ),
        networkStatusProvider.overrideWithValue(FakeNetworkStatus()),
        downloadManagerProvider.overrideWithValue(FakeDownloadManager()),
        transcriptionEngineProvider.overrideWithValue(
          FakeTranscriptionEngine(),
        ),
        thermalMonitorProvider.overrideWithValue(FakeThermalMonitor()),
        transcriptionSpeedStoreProvider.overrideWithValue(
          FakeTranscriptionSpeedStore(),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  test('the model manager and the speed check build without a cycle '
      'when the manager is read first', () async {
    container.read(transcriptionModelManagerProvider);
    await settle();
    expect(container.read(transcriptionBenchmarkProvider), isNotNull);
  });

  test('the model manager and the speed check build without a cycle '
      'when the speed check is read first', () async {
    container.read(transcriptionBenchmarkProvider);
    await settle();
    expect(container.read(transcriptionModelManagerProvider), isNotNull);
  });

  test(
    'the model statuses stream starts the manager and the speed check',
    () async {
      container.listen(transcriptionModelStatusesProvider, (_, _) {});
      await settle();
      expect(container.read(transcriptionBenchmarkProvider), isNotNull);
    },
  );
}
