import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'app/bootstrap.dart';
import 'app/error_hooks.dart';
import 'app/platform_services.dart';
import 'app/startup_error.dart';
import 'data/errors/error_kind.dart';
import 'data/errors/file_recent_error_store.dart';
import 'data/file_drop/method_channel_file_drop_source.dart';
import 'data/network/windows_tls.dart';
import 'domain/recent_errors.dart';
import 'ui/theme/bhc_licenses.dart';

Future<void> main() async {
  // Before any HTTP client exists (they read the overrides when created).
  installWindowsTlsFallback();
  WidgetsFlutterBinding.ensureInitialized();
  // The one object that writes the recent errors (S15, S16): the hooks, the
  // player and "Report a problem" all share it.
  final recentErrors = FileRecentErrorStore();
  installErrorHooks(store: recentErrors);
  // Deletes the copy an earlier build kept in the backed-up support folder
  // (best effort) and purges old entries, once the first frame is on screen
  // (the read decodes JSON on this isolate) rather than at the first error.
  unawaited(
    WidgetsBinding.instance.waitUntilFirstFrameRasterized.then(
      (_) => recentErrors.recent(),
    ),
  );
  registerFontLicenses();
  final List<Override> overrides;
  try {
    overrides = await bootstrapAudio(recentErrors: recentErrors);
  } catch (error, stack) {
    // Without this the process stays alive with no window (S17): the
    // failure (for example the database cannot be opened) is shown.
    debugPrint('Startup failed: $error\n$stack');
    unawaited(
      recentErrors.record(source: ErrorSource.app, kind: errorKind(error)),
    );
    // Nobody will take dropped files: native refuses them, holding no access.
    if (currentPlatformServices.fileDrop) {
      unawaited(MethodChannelFileDropSource().declineDrops());
    }
    runApp(StartupErrorApp(error: error));
    return;
  }
  runApp(ProviderScope(overrides: overrides, child: const BlackholeCastApp()));
}
