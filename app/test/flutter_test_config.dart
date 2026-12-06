import 'dart:async';

import 'package:blackholecast/data/network/platform_http_client.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;

/// Widget and unit tests run on the host: keep the dart:io HTTP client there
/// instead of URLSession (see [debugHostPlatform]).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  debugHostPlatform = TargetPlatform.linux;
  await testMain();
}
