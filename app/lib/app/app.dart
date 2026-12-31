import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/appearance_mode.dart';
import '../l10n/generated/app_localizations.dart';
import '../l10n/locale_resolution.dart';
import '../state/providers.dart';
import '../ui/shell/app_shell.dart';
import '../ui/theme/bhc_theme.dart';
import '../ui/update/update_required_screen.dart';
import 'desktop_menu_bar.dart';
import 'download_automation.dart';
import 'lifecycle_flush.dart';
import 'notification_open_automation.dart';
import 'file_drop_automation.dart';
import 'opml_open_automation.dart';
import 'share_link_automation.dart';
import 'watched_folder_automation.dart';
import 'refresh_on_resume.dart';
import 'shortcuts_automation.dart';
import 'sponsor_skip_notice.dart';
import 'sync_automation.dart';
import 'title_bar_inset.dart';
import 'window_controls_inset.dart';

/// Root widget: theme, localization and the first screen.
class BlackholeCastApp extends ConsumerWidget {
  const BlackholeCastApp({super.key, this.locale});

  /// Forces a locale (tests, settings). Null follows the device language.
  final Locale? locale;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearance =
        ref.watch(appearanceProvider).value ?? AppearanceMode.system;
    final selected = ref.watch(selectedThemeProvider);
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
      localeListResolutionCallback: resolveAppLocale,
      theme: BhcTheme.fromFile(selected, Brightness.light),
      darkTheme: BhcTheme.fromFile(selected, Brightness.dark),
      themeMode: switch (appearance) {
        AppearanceMode.system => bhcThemeMode,
        AppearanceMode.dark => ThemeMode.dark,
        AppearanceMode.light => ThemeMode.light,
      },
      builder: (context, child) => WindowControlsInset(
        child: TitleBarInset(
          // Over everything else ("Bloqueo total", D57); the app below stays
          // mounted, so its refresh on resume can lift the block.
          child: UpdateRequiredGate(
            child: DesktopMenuBar(
              child: SyncAutomation(
                child: RefreshOnResume(
                  every: periodicRefreshFor(defaultTargetPlatform),
                  child: DownloadAutomation(
                    child: LifecycleFlush(
                      child: ShortcutsAutomation(
                        child: SponsorSkipNotice(child: child!),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      home: const NotificationOpenAutomation(
        child: OpmlOpenAutomation(
          child: ShareLinkAutomation(
            child: FileDropAutomation(
              child: WatchedFolderAutomation(child: AppShell()),
            ),
          ),
        ),
      ),
    );
  }
}
