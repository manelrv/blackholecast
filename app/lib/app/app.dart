import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';

import '../l10n/generated/app_localizations.dart';
import '../ui/library/library_screen.dart';
import 'download_automation.dart';
import 'lifecycle_flush.dart';
import 'refresh_on_resume.dart';
import 'sync_automation.dart';

/// Root widget: theme, localization and the first screen.
class BlackholeCastApp extends StatelessWidget {
  const BlackholeCastApp({super.key, this.locale});

  /// Forces a locale (tests, settings). Null follows the device language.
  final Locale? locale;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
      locale: locale,
      // Not AppLocalizations.localizationsDelegates: the generated list uses
      // flutter_localizations' Material delegate, while this app uses the
      // material_ui / cupertino_ui packages.
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData(colorSchemeSeed: Colors.deepPurple),
      darkTheme: ThemeData(
        colorSchemeSeed: Colors.deepPurple,
        brightness: Brightness.dark,
      ),
      builder: (context, child) => SyncAutomation(
        child: RefreshOnResume(
          child: DownloadAutomation(child: LifecycleFlush(child: child!)),
        ),
      ),
      home: const LibraryScreen(),
    );
  }
}
