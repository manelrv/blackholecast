import 'package:blackholecast/ui/widgets/format_bytes.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sizes use decimal units with one decimal from MB up', () {
    expect(formatBytes(0, 'en'), '0 B');
    expect(formatBytes(999, 'en'), '999 B');
    expect(formatBytes(1000, 'en'), '1 KB');
    expect(formatBytes(830400, 'en'), '830 KB');
    expect(formatBytes(12500000, 'en'), '12.5 MB');
    expect(formatBytes(1200000000, 'en'), '1.2 GB');
    expect(formatBytes(-5, 'en'), '0 B');
  });

  test('the number follows the locale', () {
    expect(formatBytes(1200000000, 'es'), '1,2 GB');
    expect(formatBytes(12500000, 'ca'), '12,5 MB');
    expect(formatBytes(1500000000000, 'en'), '1,500.0 GB');
  });
}
