import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/network_status.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'waiting_for_wifi_test.dart' show Screen, dl, l10nOf, open, settle;

/// In its own file: the test binding starts with an unknown lifecycle only
/// until the first lifecycle event of the isolate.
void main() {
  final stalled = l10nOf('en').episodeDownloadStalled;

  testWidgets('B6: a cold start with an unknown lifecycle counts nothing '
      'until the app resumes', (tester) async {
    expect(tester.binding.lifecycleState, isNull);
    await open(
      tester,
      Screen.podcast,
      download: dl(DownloadStatus.downloading, wifiOnly: false),
      net: NetworkType.wifi,
    );
    await tester.pump(const Duration(minutes: 3));
    expect(find.text(stalled), findsNothing);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 59));
    expect(find.text(stalled), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(find.text(stalled), findsOneWidget);
  });
}
