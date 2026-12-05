// Driver of integration_test/store_screenshots_test.dart (run it with
// tool/store-screenshots/run.sh). The pictures are taken by run.sh with adb,
// not through the driver: `onScreenshot` only runs after the whole test, when
// the screen has long changed.
import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver();
