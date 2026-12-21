import 'package:material_ui/material_ui.dart';

import '../../app/platform_services.dart';
import '../../l10n/generated/app_localizations.dart';
import '../widgets/readable_width.dart';
import '../widgets/screen_header.dart';
import 'account_about_settings.dart';
import 'data_settings.dart';
import 'downloads_settings.dart';
import 'general_settings.dart';
import 'notifications_settings.dart';
import 'playback_settings_section.dart';
import 'transcription_settings_group.dart';

/// The concept sections of Settings, in display order (S2 of
/// `odd/tasks/settings-sections.md`).
enum SettingsSection {
  general(Icons.tune),
  playback(Icons.play_circle_outline),
  downloads(Icons.download_outlined),
  transcription(Icons.subtitles_outlined),
  notifications(Icons.notifications_none),
  data(Icons.swap_vert),
  accountAbout(Icons.person_outline);

  const SettingsSection(this.icon);

  final IconData icon;

  /// The section list in order. Notifications are left out where the platform
  /// has no background refresh to post them (macOS).
  static List<SettingsSection> visible() => [
    for (final s in values)
      if (s != notifications || currentPlatformServices.backgroundRefresh) s,
  ];

  String title(AppLocalizations l10n) => switch (this) {
    general => l10n.settingsSectionGeneral,
    playback => l10n.settingsSectionPlayback,
    downloads => l10n.settingsSectionDownloads,
    transcription => l10n.settingsSectionTranscription,
    notifications => l10n.settingsSectionNotifications,
    data => l10n.settingsSectionData,
    accountAbout => l10n.settingsSectionAccountAbout,
  };

  String summary(AppLocalizations l10n) => switch (this) {
    general => l10n.settingsSectionGeneralSummary,
    playback => l10n.settingsSectionPlaybackSummary,
    downloads => l10n.settingsSectionDownloadsSummary,
    transcription => l10n.settingsSectionTranscriptionSummary,
    notifications => l10n.settingsSectionNotificationsSummary,
    data => l10n.settingsSectionDataSummary,
    accountAbout => l10n.settingsSectionAccountAboutSummary,
  };
}

/// A row of a section a deep entry scrolls to.
enum SettingsTarget {
  /// The Downloads group (the mobile data switch).
  downloads,

  /// The transcription models (the Storage group).
  models,

  /// The My files automatic deletion rows.
  myFiles,
}

/// Tells the section screens how to open another section: the wide layout
/// selects it in its pane, the phone layout pushes its screen.
class SettingsPaneScope extends InheritedWidget {
  const SettingsPaneScope({
    super.key,
    required this.select,
    required super.child,
  });

  final void Function(SettingsSection section, SettingsTarget? target) select;

  static SettingsPaneScope? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SettingsPaneScope>();

  @override
  bool updateShouldNotify(SettingsPaneScope oldWidget) => false;
}

/// Opens [section] (scrolled to [target]) from inside Settings.
Future<void> openSettingsSection(
  BuildContext context,
  SettingsSection section, {
  SettingsTarget? target,
}) async {
  final pane = SettingsPaneScope.maybeOf(context);
  if (pane != null) {
    pane.select(section, target);
    return;
  }
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => SettingsSectionScreen(section: section, target: target),
    ),
  );
}

/// The settings of one section, built from the widgets that each own their
/// rows.
Widget buildSettingsSection(SettingsSection section, SettingsTarget? target) =>
    switch (section) {
      SettingsSection.general => const GeneralSettings(),
      SettingsSection.playback => const PlaybackSettingsSection(),
      SettingsSection.downloads => DownloadsSettings(target: target),
      SettingsSection.transcription => const TranscriptionSettingsGroup(),
      SettingsSection.notifications => const NotificationsSettings(),
      SettingsSection.data => const DataSettings(),
      SettingsSection.accountAbout => const AccountAboutSettings(),
    };

/// A section's settings in a scroll view, capped at the readable width.
class SettingsSectionBody extends StatelessWidget {
  const SettingsSectionBody({
    super.key,
    required this.section,
    this.target,
    this.inPane = false,
  });

  final SettingsSection section;
  final SettingsTarget? target;

  /// In the wide layout's pane the rows start at the start edge, next to the
  /// sidebar, instead of being centred in the width.
  final bool inPane;

  @override
  Widget build(BuildContext context) => inPane
      ? SingleChildScrollView(
          child: Align(
            alignment: AlignmentDirectional.topStart,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: readableMaxWidth),
              child: buildSettingsSection(section, target),
            ),
          ),
        )
      : _centred();

  Widget _centred() => ReadableInset(
    // Every row is built (a lazy list could not scroll to one off screen).
    builder: (context, inset) => SingleChildScrollView(
      padding: inset,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [buildSettingsSection(section, target)],
      ),
    ),
  );
}

/// One section pushed over the list (narrow windows).
class SettingsSectionScreen extends StatelessWidget {
  const SettingsSectionScreen({super.key, required this.section, this.target});

  final SettingsSection section;
  final SettingsTarget? target;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            ReadableWidth(
              child: ScreenHeader(
                title: section.title(l10n),
                titleKey: const ValueKey('settings-section-title'),
              ),
            ),
            Expanded(
              child: SettingsSectionBody(section: section, target: target),
            ),
          ],
        ),
      ),
    );
  }
}
