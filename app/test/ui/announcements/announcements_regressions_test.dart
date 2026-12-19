import 'package:blackholecast/state/announcements.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/announcements/announcement_widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_announcements.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';
import 'announcements_ui_test.dart' as fixture;

void main() {
  testWidgets('S6: empty banner frame mounts its child directly', (
    tester,
  ) async {
    await fixture.pump(tester, api: FakeAnnouncementsApi());
    final frame = find.byType(AnnouncementBannerFrame).evaluate().single;
    final children = <Widget>[];
    frame.visitChildElements((element) => children.add(element.widget));
    expect(
      children.single,
      same((frame.widget as AnnouncementBannerFrame).child),
    );
  });

  testWidgets(
    'S6: a route pushed in a tab survives a banner coming and going',
    (tester) async {
      final api = FakeAnnouncementsApi();
      await fixture.pump(tester, api: api);
      final navigator = tester.state<NavigatorState>(
        find.byType(Navigator).last,
      );
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('pushed-route')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('pushed-route'), findsOneWidget);

      api.list = [announcementOf('c', critical: true)];
      fixture.resume(tester);
      await tester.pumpAndSettle();
      expect(fixture.banner('c'), findsOneWidget);
      expect(find.text('pushed-route'), findsOneWidget);

      api.list = [];
      fixture.resume(tester);
      await tester.pumpAndSettle();
      expect(fixture.banner('c'), findsNothing);
      expect(find.text('pushed-route'), findsOneWidget);
    },
  );

  testWidgets('S6: provider setup failure leaves Home usable', (tester) async {
    await pumpApp(
      tester,
      FakePodcastRepository([podcastOf('Alpha')]),
      tab: ShellTab.home,
      overrides: [
        announcementsApiProvider.overrideWith(
          (ref) => throw StateError('announcement API setup failed'),
        ),
      ],
    );
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('home-title')), findsOneWidget);
  });

  testWidgets('S6: long critical notice leaves room for Home', (tester) async {
    await fixture.pump(
      tester,
      size: const Size(390, 640),
      api: FakeAnnouncementsApi([
        announcementOf(
          'sync',
          critical: true,
          body: List.filled(42, 'Sync issue').join('\n'),
        ),
      ]),
    );
    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey('home-title')).hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('S1: an idle banner disappears at endsAt', (tester) async {
    final origin = tester.binding.clock.now();
    final now = DateTime(2026, 5, 10, 12);
    final api = FakeAnnouncementsApi([
      announcementOf(
        'expiry',
        critical: true,
        endsAt: now.add(const Duration(seconds: 10)),
      ),
    ]);
    await pumpApp(
      tester,
      FakePodcastRepository([podcastOf('Alpha')]),
      tab: ShellTab.home,
      overrides: [
        announcementsApiProvider.overrideWithValue(api),
        homeClockProvider.overrideWithValue(
          () => now.add(tester.binding.clock.now().difference(origin)),
        ),
      ],
    );
    expect(fixture.banner('expiry'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    expect(api.queries, hasLength(1));
    expect(fixture.banner('expiry'), findsNothing);
  });

  testWidgets('S1: a temporary omission does not undo dismissal', (
    tester,
  ) async {
    final notice = announcementOf('filtered');
    final api = FakeAnnouncementsApi([notice]);
    await fixture.pump(tester, api: api);
    await tester.tap(find.byKey(const ValueKey('announcement-close-filtered')));
    await tester.pumpAndSettle();
    api.list = [];
    fixture.resume(tester);
    await tester.pumpAndSettle();
    api.list = [notice];
    fixture.resume(tester);
    await tester.pumpAndSettle();
    expect(api.queries, hasLength(3));
    expect(fixture.card('filtered'), findsNothing);
  });

  testWidgets('S6: a long banner leaves the tab usable above the keyboard', (
    tester,
  ) async {
    final api = FakeAnnouncementsApi();
    await fixture.pump(tester, api: api, size: const Size(390, 320));
    tester
        .state<NavigatorState>(find.byType(Navigator).last)
        .push(
          MaterialPageRoute<void>(
            builder: (_) =>
                const Scaffold(body: Center(child: Text('pushed-route'))),
          ),
        );
    await tester.pumpAndSettle();

    tester.view.viewInsets = const FakeViewPadding(bottom: 230);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('pushed-route').hitTestable(), findsOneWidget);

    api.list = [
      announcementOf(
        'sync',
        critical: true,
        body: List.filled(42, 'Sync issue').join('\n'),
      ),
    ];
    fixture.resume(tester);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(fixture.banner('sync'), findsOneWidget);
    expect(find.text('pushed-route').hitTestable(), findsOneWidget);
  });
}
