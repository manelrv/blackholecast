import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'app/bootstrap.dart';
import 'app/platform_services.dart';
import 'app/startup_error.dart';
import 'data/file_drop/method_channel_file_drop_source.dart';
import 'data/network/windows_tls.dart';
import 'ui/theme/bhc_licenses.dart';

Future<void> main() async {
  // Before any HTTP client exists (they read the overrides when created).
  installWindowsTlsFallback();
  WidgetsFlutterBinding.ensureInitialized();
  registerFontLicenses();
  final List<Override> overrides;
  try {
    overrides = await bootstrapAudio();
  } catch (error, stack) {
    // Without this the process stays alive with no window (S17): the
    // failure (for example the database cannot be opened) is shown.
    debugPrint('Startup failed: $error\n$stack');
    // Nobody will take dropped files: native refuses them, holding no access.
    if (currentPlatformServices.fileDrop) {
      unawaited(MethodChannelFileDropSource().declineDrops());
    }
    runApp(StartupErrorApp(error: error));
    return;
  }
  runApp(ProviderScope(overrides: overrides, child: const BlackholeCastApp()));
}
