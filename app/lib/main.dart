import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'app/bootstrap.dart';
import 'ui/theme/bhc_licenses.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerFontLicenses();
  final overrides = await bootstrapAudio();
  runApp(ProviderScope(overrides: overrides, child: const BlackholeCastApp()));
}
