import 'package:blackholecast/data/player/linux_audio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('useLibmpvPlayback', () {
    test('returns true and logs nothing when libmpv loads', () {
      final lines = <String>[];
      var calls = 0;
      expect(
        useLibmpvPlayback(initialize: () => calls++, log: lines.add),
        true,
      );
      expect(calls, 1);
      expect(lines, isEmpty);
    });

    test('without libmpv it does not throw and the log says what is '
        'missing', () {
      final lines = <String>[];
      final ok = useLibmpvPlayback(
        initialize: () => throw ArgumentError('libmpv.so.2 not found'),
        log: lines.add,
      );
      expect(ok, false);
      expect(lines, hasLength(1));
      expect(lines.single, contains('libmpv'));
      expect(lines.single, contains('libmpv2'));
    });
  });
}
