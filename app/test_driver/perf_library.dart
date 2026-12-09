// Driver of integration_test/perf_library_test.dart (run it with
// tool/device_perf.sh): saves the frame timing report the test hands over
// with `reportData` to build/perf_library.json and prints its summary lines.
import 'dart:convert';
import 'dart:io';

import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
  // Importing hundreds of feeds on a phone takes a while.
  timeout: const Duration(minutes: 90),
  responseDataCallback: (data) async {
    final file = File('build/perf_library.json');
    await file.create(recursive: true);
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(data ?? const {}),
    );
    final summary = data?['summary'];
    if (summary is List) {
      for (final line in summary) {
        // ignore: avoid_print
        print(line);
      }
    }
    // ignore: avoid_print
    print('PERF_JSON ${file.absolute.path}');
  },
);
