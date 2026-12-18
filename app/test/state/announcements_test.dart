import 'dart:async';

import 'package:blackholecast/app/app_info.dart';
import 'package:blackholecast/state/announcements.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_announcements.dart';

final now = DateTime.utc(2026, 5, 10, 12);

ProviderContainer container(
  FakeAnnouncementsApi api,
  MemoryAnnouncementsStore store,
) {
  final c = ProviderContainer(
    overrides: [
      announcementsApiProvider.overrideWithValue(api),
      announcementsStoreProvider.overrideWithValue(store),
      homeClockProvider.overrideWithValue(() => now),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

AnnouncementsController controllerOf(ProviderContainer c) {
  c.listen(announcementsControllerProvider, (_, _) {});
  return c.read(announcementsControllerProvider.notifier);
}

Future<void> settle() async {
  for (var i = 0; i < 4; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

List<String> cardIds(ProviderContainer c) => c
    .read(announcementsControllerProvider)
    .cardsAt(now)
    .map((a) => a.id)
    .toList();

void main() {
  test('refresh sends platform, build and lang and keeps the list on the '
      'device', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final api = FakeAnnouncementsApi([announcementOf('a')]);
    final store = MemoryAnnouncementsStore();
    final c = container(api, store);
    await controllerOf(c).refresh(lang: 'ca');
    expect(api.queries.single, (
      platform: 'macos',
      build: appBuild,
      lang: 'ca',
    ));
    expect(cardIds(c), ['a']);
    expect(store.list.single.id, 'a');
  });

  test('every failure is silent, is not retried and keeps the last good '
      'list', () async {
    final store = MemoryAnnouncementsStore(list: [announcementOf('a')]);
    for (final error in [
      StateError('500'),
      TimeoutException('slow'),
      const FormatException('invalid json'),
    ]) {
      final api = FakeAnnouncementsApi()..error = error;
      final c = container(api, store);
      await controllerOf(c).refresh();
      await settle();
      expect(cardIds(c), ['a'], reason: '$error');
      expect(api.queries, hasLength(1), reason: 'no retry loop');
    }
    expect(store.list.single.id, 'a');
  });

  test('a request that never completes blocks nothing: the cached list is '
      'there and a card can be closed', () async {
    final api = FakeAnnouncementsApi()..hang = true;
    final c = container(
      api,
      MemoryAnnouncementsStore(list: [announcementOf('a')]),
    );
    final controller = controllerOf(c);
    unawaited(controller.refresh());
    await settle();
    expect(cardIds(c), ['a']);
    await controller.dismiss('a');
    expect(cardIds(c), isEmpty);
  });

  test('without a server nothing is fetched or read', () async {
    final store = MemoryAnnouncementsStore(list: [announcementOf('a')]);
    final c = ProviderContainer(
      overrides: [announcementsStoreProvider.overrideWithValue(store)],
    );
    addTearDown(c.dispose);
    await controllerOf(c).refresh();
    await settle();
    expect(c.read(announcementsControllerProvider).list, isEmpty);
  });

  test('the device copy is held to its window by the device clock; an ended '
      'one is never revived', () async {
    final store = MemoryAnnouncementsStore(
      list: [
        announcementOf('live'),
        announcementOf('ended', endsAt: DateTime.utc(2026, 5, 10, 11)),
        announcementOf('later', startsAt: DateTime.utc(2026, 5, 11)),
      ],
    );
    final api = FakeAnnouncementsApi()..error = StateError('offline');
    final c = container(api, store);
    await controllerOf(c).refresh();
    final state = c.read(announcementsControllerProvider);
    expect(state.visibleAt(now).map((a) => a.id), ['live']);
    expect(state.visibleAt(DateTime.utc(2026, 5, 10, 10)).map((a) => a.id), [
      'live',
      'ended',
    ]);
  });

  test('closing a card persists its id: a new run still has it', () async {
    final store = MemoryAnnouncementsStore();
    final api = FakeAnnouncementsApi([
      announcementOf('a'),
      announcementOf('b'),
    ]);
    final first = container(api, store);
    final controller = controllerOf(first);
    await controller.refresh();
    await controller.dismiss('a');
    expect(store.dismissed, {'a': announcementOf('a').endsAt});

    final second = container(api, store);
    controllerOf(second);
    await settle();
    expect(cardIds(second), ['b']);
  });

  test('a closed id is forgotten once its end has passed, not because a '
      'response leaves it out', () async {
    final a = announcementOf('a');
    final store = MemoryAnnouncementsStore(
      dismissed: {'over': now.subtract(const Duration(days: 1)), 'a': a.endsAt},
    );
    final api = FakeAnnouncementsApi([]);
    final c = container(api, store);
    await controllerOf(c).refresh();
    expect(store.dismissed, {'a': a.endsAt});
    expect(c.read(announcementsControllerProvider).dismissed, {'a': a.endsAt});
  });

  test('critical ones are banners, never cards, and a closed id does not '
      'hide them', () async {
    final api = FakeAnnouncementsApi([
      announcementOf('c', critical: true, kind: 'update'),
      announcementOf('i'),
    ]);
    final c = container(
      api,
      MemoryAnnouncementsStore(dismissed: {'c': announcementOf('c').endsAt}),
    );
    await controllerOf(c).refresh();
    final state = c.read(announcementsControllerProvider);
    expect(state.cardsAt(now).map((a) => a.id), ['i']);
    expect(state.criticalAt(now).map((a) => a.id), ['c']);
  });

  test('a critical one is gone when the server stops returning it', () async {
    final api = FakeAnnouncementsApi([announcementOf('c', critical: true)]);
    final c = container(api, MemoryAnnouncementsStore());
    final controller = controllerOf(c);
    await controller.refresh();
    expect(
      c.read(announcementsControllerProvider).criticalAt(now),
      hasLength(1),
    );
    api.list = [];
    await controller.refresh();
    expect(c.read(announcementsControllerProvider).criticalAt(now), isEmpty);
  });

  test('a failed fetch after a good one keeps both notices, in memory and '
      'on the device', () async {
    final api = FakeAnnouncementsApi([
      announcementOf('c', critical: true),
      announcementOf('i'),
    ]);
    final store = MemoryAnnouncementsStore();
    final c = container(api, store);
    final controller = controllerOf(c);
    await controller.refresh();
    for (final error in [
      StateError('503'),
      TimeoutException('slow'),
      const FormatException('invalid json'),
      const FormatException('missing key announcements'),
    ]) {
      api.error = error;
      await controller.refresh();
      final state = c.read(announcementsControllerProvider);
      expect(state.criticalAt(now).map((a) => a.id), ['c'], reason: '$error');
      expect(state.cardsAt(now).map((a) => a.id), ['i'], reason: '$error');
      expect(store.list.map((a) => a.id), ['c', 'i'], reason: '$error');
    }
  });

  test('an older answer that arrives after a newer one does not replace it, '
      'on screen or on the device', () async {
    final api = FakeAnnouncementsApi()..manual = true;
    final store = MemoryAnnouncementsStore();
    final c = container(api, store);
    final controller = controllerOf(c);
    final first = controller.refresh();
    final second = controller.refresh();
    await settle();
    expect(api.pending, hasLength(2));
    api.pending[1].complete([announcementOf('new')]);
    await second;
    api.pending[0].complete([announcementOf('old')]);
    await first;
    expect(cardIds(c), ['new']);
    expect(store.list.map((a) => a.id), ['new']);
  });

  for (final failureFirst in [true, false]) {
    test(
      'a newer failure preserves the older success ($failureFirst)',
      () async {
        final api = FakeAnnouncementsApi()..manual = true;
        final store = MemoryAnnouncementsStore();
        final c = container(api, store);
        final controller = controllerOf(c);

        final older = controller.refresh();
        final newer = controller.refresh();
        await settle();
        expect(api.pending, hasLength(2));

        if (failureFirst) {
          api.pending[1].completeError(StateError('offline'));
          await newer;
        }
        api.pending[0].complete([announcementOf('only-good')]);
        await older;
        if (!failureFirst) {
          api.pending[1].completeError(StateError('offline'));
          await newer;
        }

        expect(cardIds(c), ['only-good']);
        expect(store.list.map((a) => a.id), ['only-good']);
      },
    );
  }
}
