import 'package:blackholecast/ui/shell/window_size.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('width to size class: the Material boundaries', () {
    expect(WindowSizeClass.of(0), WindowSizeClass.compact);
    expect(WindowSizeClass.of(599.9), WindowSizeClass.compact);
    expect(WindowSizeClass.of(600), WindowSizeClass.medium);
    expect(WindowSizeClass.of(839.9), WindowSizeClass.medium);
    expect(WindowSizeClass.of(840), WindowSizeClass.expanded);
    expect(WindowSizeClass.of(1199.9), WindowSizeClass.expanded);
    expect(WindowSizeClass.of(1200), WindowSizeClass.large);
    expect(WindowSizeClass.of(3000), WindowSizeClass.large);
  });

  test('a short window (a phone in landscape) gets at most the rail', () {
    // iPhone 13 Pro in landscape: 844 x 390.
    expect(WindowSizeClass.of(844, height: 390), WindowSizeClass.medium);
    expect(WindowSizeClass.of(1300, height: 479.9), WindowSizeClass.medium);
    expect(WindowSizeClass.of(1300, height: 480), WindowSizeClass.large);
    // Narrow stays as it is, whatever the height.
    expect(WindowSizeClass.of(390, height: 300), WindowSizeClass.compact);
    expect(WindowSizeClass.of(700, height: 300), WindowSizeClass.medium);
  });

  test('only expanded and large fit a sidebar', () {
    expect(WindowSizeClass.compact.fitsSidebar, isFalse);
    expect(WindowSizeClass.medium.fitsSidebar, isFalse);
    expect(WindowSizeClass.expanded.fitsSidebar, isTrue);
    expect(WindowSizeClass.large.fitsSidebar, isTrue);
  });
}
