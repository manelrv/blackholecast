import 'package:blackholecast/domain/last_station.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('keeps the station and when it started', () {
    const station = RadioStation(
      id: 'kexp',
      name: 'KEXP',
      streamUrl: 'https://radio.test/kexp',
    );
    final at = DateTime.utc(2026, 12, 16, 12);
    final last = LastStation(station, at);
    expect(last.station, station);
    expect(last.playedAt, at);
  });
}
