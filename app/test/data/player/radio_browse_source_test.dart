import 'package:blackholecast/data/player/radio_browse_source.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:flutter_test/flutter_test.dart';

const a = RadioStation(id: 'a', name: 'A', streamUrl: 'https://l.test/a');

void main() {
  var asks = 0;
  Future<List<RadioStation>> Function() featured = () async => [a];
  var clock = DateTime(2026, 1, 1);

  DefaultRadioBrowseSource source({Duration? timeout}) =>
      DefaultRadioBrowseSource(
        favourites: () async => [a],
        featured: () {
          asks++;
          return featured();
        },
        changes: const Stream.empty(),
        now: () => clock,
        featuredTimeout: timeout ?? const Duration(seconds: 5),
      );

  setUp(() {
    asks = 0;
    featured = () async => [a];
    clock = DateTime(2026, 1, 1);
  });

  test('featured is asked once within its keeping time', () async {
    final s = source();
    expect(await s.featured(), [a]);
    expect(await s.featured(), [a]);
    expect(asks, 1);
    clock = clock.add(const Duration(minutes: 16));
    await s.featured();
    expect(asks, 2);
  });

  test('a failure is an empty list, a later ask tries again', () async {
    featured = () async => throw StateError('offline');
    final s = source();
    expect(await s.featured(), isEmpty);
    featured = () async => [a];
    expect(await s.featured(), [a]);
    expect(asks, 2);
  });

  test('a failure after a good answer keeps the last stations', () async {
    final s = source();
    await s.featured();
    clock = clock.add(const Duration(hours: 1));
    featured = () async => throw StateError('offline');
    expect(await s.featured(), [a]);
  });

  test('a slow server does not hold the car', () async {
    featured = () => Future.delayed(const Duration(seconds: 1), () => [a]);
    final s = source(timeout: const Duration(milliseconds: 10));
    expect(await s.featured(), isEmpty);
  });

  test('an empty answer is not kept', () async {
    featured = () async => [];
    final s = source();
    await s.featured();
    await s.featured();
    expect(asks, 2);
  });

  test('favourites are read each time', () async {
    expect(await source().favourites(), [a]);
  });
}
