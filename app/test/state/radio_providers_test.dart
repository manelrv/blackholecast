import 'package:blackholecast/state/radio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_radio.dart';

ProviderContainer containerWith({
  String? region = 'ES',
  MemoryRadioCountryStore? store,
  FakeRadioApi? api,
  Duration debounce = Duration.zero,
}) {
  final container = ProviderContainer(
    overrides: [
      deviceRegionProvider.overrideWithValue(region),
      radioCountryStoreProvider.overrideWithValue(
        store ?? MemoryRadioCountryStore(),
      ),
      radioApiProvider.overrideWithValue(api ?? FakeRadioApi()),
      radioSearchDebounceProvider.overrideWithValue(debounce),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  group('country', () {
    test('defaults to the device region (any case)', () async {
      expect(
        await containerWith(region: 'FR').read(radioCountryProvider.future),
        'FR',
      );
      expect(
        await containerWith(region: 'mx').read(radioCountryProvider.future),
        'MX',
      );
    });

    test('a device with no usable region gets Spain for Spanish and Catalan '
        'and the United States otherwise', () {
      expect(defaultRadioCountry(null, 'es'), 'ES');
      expect(defaultRadioCountry('', 'ca'), 'ES');
      expect(defaultRadioCountry('ESP', 'en'), 'US');
      expect(defaultRadioCountry(null, 'en'), 'US');
    });

    test('the stored choice wins over the region', () async {
      final container = containerWith(
        region: 'ES',
        store: MemoryRadioCountryStore('JP'),
      );
      expect(await container.read(radioCountryProvider.future), 'JP');
    });

    test('choosing a country keeps it and the state follows; a value that '
        'is not a code changes nothing', () async {
      final store = MemoryRadioCountryStore();
      final container = containerWith(store: store);
      await container.read(radioCountryProvider.future);
      await container.read(radioCountryProvider.notifier).choose('PT');
      expect(container.read(radioCountryProvider).value, 'PT');
      expect(store.value, 'PT');

      await container.read(radioCountryProvider.notifier).choose('portugal');
      await container.read(radioCountryProvider.notifier).choose('pt');
      expect(container.read(radioCountryProvider).value, 'PT');
      expect(store.value, 'PT');
    });
  });

  group('featured', () {
    test('asks the country and the language of the shelf', () async {
      final api = FakeRadioApi()
        ..featuredBy['ES'] = [stationOf('curated:rac1')];
      final container = containerWith(api: api);
      final list = await container.read(
        radioFeaturedProvider((country: 'ES', language: 'ca')).future,
      );
      expect([for (final s in list) s.id], ['curated:rac1']);
      expect(api.featuredCalls, [(country: 'ES', language: 'ca')]);
    });
  });

  group('search', () {
    test(
      'a text shorter than two characters, or over 200, asks nothing',
      () async {
        final api = FakeRadioApi();
        final container = containerWith(api: api);
        expect(await container.read(radioSearchProvider('a').future), isEmpty);
        expect(
          await container.read(radioSearchProvider(' b ').future),
          isEmpty,
        );
        expect(
          await container.read(radioSearchProvider('x' * 201).future),
          isEmpty,
        );
        expect(api.searchCalls, isEmpty);
      },
    );

    test('asks the trimmed text, in the whole catalogue', () async {
      final api = FakeRadioApi()..searchBy['rac1'] = [stationOf('a')];
      final container = containerWith(api: api);
      final list = await container.read(radioSearchProvider(' rac1 ').future);
      expect([for (final s in list) s.id], ['a']);
      expect(api.searchCalls, ['rac1']);
    });

    test('a text that changes within the debounce is never asked', () async {
      final api = FakeRadioApi();
      final container = containerWith(
        api: api,
        debounce: const Duration(milliseconds: 30),
      );
      final first = container.listen(radioSearchProvider('ra'), (_, _) {});
      first.close();
      final second = container.listen(radioSearchProvider('rac'), (_, _) {});
      addTearDown(second.close);
      await container.read(radioSearchProvider('rac').future);
      expect(api.searchCalls, ['rac']);
    });
  });
}
