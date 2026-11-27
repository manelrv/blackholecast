import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/shell/app_shell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_podcast_repository.dart';
import '../support/fake_window_controls_source.dart';
import '../support/pump_app.dart';

void main() {
  const systemTop = 20.0;

  Future<FakeWindowControlsSource> pump(
    WidgetTester tester,
    double inset,
  ) async {
    tester.view.padding = FakeViewPadding(
      top: systemTop * tester.view.devicePixelRatio,
    );
    tester.view.viewPadding = FakeViewPadding(
      top: systemTop * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    final source = FakeWindowControlsSource(inset);
    await pumpApp(
      tester,
      FakePodcastRepository(),
      overrides: [windowControlsSourceProvider.overrideWithValue(source)],
    );
    return source;
  }

  MediaQueryData media(WidgetTester tester) =>
      MediaQuery.of(tester.element(find.byType(AppShell, skipOffstage: false)));

  Future<void> pushScreenWithBackButton(WidgetTester tester) async {
    final context = tester.element(find.byType(AppShell));
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(leading: const BackButton(key: Key('back'))),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('adds the inset to the top padding seen by the screens', (
    tester,
  ) async {
    await pump(tester, 24);
    await tester.pumpAndSettle();
    expect(media(tester).padding.top, systemTop + 24);
    expect(media(tester).viewPadding.top, systemTop + 24);
  });

  testWidgets('a back button sits below the window controls', (tester) async {
    await pump(tester, 24);
    await tester.pumpAndSettle();
    await pushScreenWithBackButton(tester);
    final top = tester.getTopLeft(find.byKey(const Key('back'))).dy;
    expect(top, greaterThanOrEqualTo(systemTop + 24));
  });

  testWidgets('changes nothing when the inset is 0', (tester) async {
    await pump(tester, 0);
    await tester.pumpAndSettle();
    expect(media(tester).padding.top, systemTop);
    expect(media(tester).viewPadding.top, systemTop);
    await pushScreenWithBackButton(tester);
    expect(
      tester.getTopLeft(find.byKey(const Key('back'))).dy,
      lessThan(systemTop + 24),
    );
  });

  testWidgets('re-lays out when the source pushes a new value', (tester) async {
    final source = await pump(tester, 0);
    await tester.pumpAndSettle();
    await pushScreenWithBackButton(tester);
    final before = tester.getTopLeft(find.byKey(const Key('back'))).dy;

    source.push(30);
    await tester.pumpAndSettle();
    expect(media(tester).padding.top, systemTop + 30);
    expect(tester.getTopLeft(find.byKey(const Key('back'))).dy, before + 30);

    source.push(0);
    await tester.pumpAndSettle();
    expect(media(tester).padding.top, systemTop);
    expect(tester.getTopLeft(find.byKey(const Key('back'))).dy, before);
  });
}
