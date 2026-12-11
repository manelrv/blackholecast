import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/network_status.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_download_manager.dart';
import '../support/fake_network_status.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';
import 'waiting_for_wifi_test.dart' show alpha, dl, settle;

void main() {
  testWidgets('counts before the first download screen visit', (t) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final m = FakeDownloadManager();
    await pumpApp(
      t,
      FakePodcastRepository([alpha]),
      locale: 'es',
      downloads: m,
      network: FakeNetworkStatus(NetworkType.wifi),
    );
    m.seed(dl(DownloadStatus.downloading, auto: true));
    await settle(t);
    await t.pump(const Duration(seconds: 61));
    await openHomeActivity(t, 'downloads');
    await settle(t);
    expect(m.cancelCalls, isEmpty);
    expect(
      find.text('El servidor no responde. Se sigue intentando.'),
      findsOneWidget,
    );
  });
}
