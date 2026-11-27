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

  test('only expanded and large fit a sidebar', () {
    expect(WindowSizeClass.compact.fitsSidebar, isFalse);
    expect(WindowSizeClass.medium.fitsSidebar, isFalse);
    expect(WindowSizeClass.expanded.fitsSidebar, isTrue);
    expect(WindowSizeClass.large.fitsSidebar, isTrue);
  });
}
