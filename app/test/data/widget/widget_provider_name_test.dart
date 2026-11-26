import 'package:blackholecast/data/widget/widget_publisher.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('recognises our providers in the short form Android reports', () {
    // ComponentName.shortClassName drops the package when the class is
    // inside it (home_widget reports that form).
    expect(isOurWidgetProvider('.widget.CompactWidgetProvider'), isTrue);
    expect(isOurWidgetProvider('.widget.LargeWidgetProvider'), isTrue);
  });

  test('recognises the package-qualified form', () {
    expect(
      isOurWidgetProvider('com.blackholecast.app.widget.LargeWidgetProvider'),
      isTrue,
    );
  });

  test('ignores other providers and missing names', () {
    expect(isOurWidgetProvider('.widget.OtherProvider'), isFalse);
    expect(
      isOurWidgetProvider('com.example.widget.CompactWidgetProvider'),
      isFalse,
    );
    expect(isOurWidgetProvider(null), isFalse);
  });
}
