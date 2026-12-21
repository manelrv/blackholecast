import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../shell/window_size.dart';
import '../theme/bhc_colors.dart';
import '../widgets/readable_width.dart';
import '../widgets/screen_header.dart';
import 'settings_section.dart';

export 'settings_section.dart'
    show SettingsSection, SettingsSectionScreen, SettingsTarget;

const _listKey = ValueKey('settings-section-list');

/// The width of the section sidebar in the wide layout.
const double settingsSidebarWidth = 280;

/// Whether the window is wide enough for the sidebar and pane layout: the
/// window sizes where the shell shows its rail or sidebar.
bool settingsLayoutIsWide(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return WindowSizeClass.of(size.width, height: size.height) !=
      WindowSizeClass.compact;
}

/// Opens Settings on [section] scrolled to [target]. A wide window shows the
/// section in the pane; a narrow one pushes the list and the section screen
/// over it, so Back returns to the list.
Future<void> _openSettingsAt(
  BuildContext context,
  SettingsSection section,
  SettingsTarget target,
) {
  final navigator = Navigator.of(context);
  if (settingsLayoutIsWide(context)) {
    return navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(initialSection: section, target: target),
      ),
    );
  }
  navigator.push(
    MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
  );
  return navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => SettingsSectionScreen(section: section, target: target),
    ),
  );
}

/// Opens Settings at the My files automatic deletion rows of Downloads and
/// storage.
Future<void> openSettingsAtMyFilesDeletion(BuildContext context) =>
    _openSettingsAt(context, SettingsSection.downloads, SettingsTarget.myFiles);

/// Opens Settings at the Downloads group (the mobile data switch) of
/// Downloads and storage.
Future<void> openSettingsAtDownloads(BuildContext context) => _openSettingsAt(
  context,
  SettingsSection.downloads,
  SettingsTarget.downloads,
);

/// App settings in concept sections (S2): General, Playback, Downloads and
/// storage, Transcription, Notifications, Subscriptions and data, Account and
/// about. A narrow window shows the list of sections and each one is its own
/// screen (S3); a wide one shows the list as a sidebar with the selected
/// section in a pane (S4).
class SettingsScreen extends ConsumerStatefulWidget {
  /// With [initialSection] (wide layout) that section is selected, scrolled to
  /// [target].
  const SettingsScreen({super.key, this.initialSection, this.target});

  final SettingsSection? initialSection;
  final SettingsTarget? target;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  SettingsSection? _selected;
  SettingsTarget? _target;
  int _epoch = 0;

  @override
  void initState() {
    super.initState();
    _selected = widget.initialSection;
    _target = widget.target;
  }

  void _select(SettingsSection section, SettingsTarget? target) => setState(() {
    _selected = section;
    _target = target;
    _epoch++;
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final sections = SettingsSection.visible();
    final wide = settingsLayoutIsWide(context);
    final selected = sections.contains(_selected) ? _selected! : sections.first;
    final header = ScreenHeader(
      title: l10n.settingsTitle,
      titleKey: const ValueKey('settings-title'),
    );
    final Widget body;
    if (wide) {
      body = Column(
        children: [
          header,
          Expanded(
            child: Row(
              // The pane gets the full height (a centred cross axis would
              // float its content in the middle).
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: settingsSidebarWidth,
                  child: ListView(
                    key: _listKey,
                    children: [
                      for (final s in sections)
                        _SectionTile(
                          section: s,
                          selected: s == selected,
                          onTap: () => _select(s, null),
                        ),
                    ],
                  ),
                ),
                VerticalDivider(
                  width: 1,
                  color: BhcColors.of(context).hairline,
                ),
                Expanded(
                  child: SettingsSectionBody(
                    key: ValueKey('${selected.name}-$_epoch'),
                    section: selected,
                    target: _target,
                    inPane: true,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    } else {
      body = Column(
        children: [
          ReadableWidth(child: header),
          Expanded(
            child: ReadableInset(
              builder: (context, inset) => ListView(
                key: _listKey,
                padding: inset,
                children: [
                  for (final s in sections)
                    _SectionTile(
                      section: s,
                      selected: false,
                      onTap: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => SettingsSectionScreen(section: s),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    }
    final scaffold = Scaffold(body: SafeArea(bottom: false, child: body));
    // Only the pane selects a section; the narrow layout pushes screens.
    return wide
        ? SettingsPaneScope(select: _select, child: scaffold)
        : scaffold;
  }
}

/// One section in the list or sidebar: a button labelled with its title, and
/// announced as selected in the sidebar.
class _SectionTile extends StatelessWidget {
  const _SectionTile({
    required this.section,
    required this.selected,
    required this.onTap,
  });

  final SettingsSection section;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = BhcColors.of(context);
    final wide = settingsLayoutIsWide(context);
    return Semantics(
      button: true,
      selected: selected,
      label: section.title(l10n),
      onTap: onTap,
      excludeSemantics: true,
      child: ListTile(
        key: ValueKey('settings-section-${section.name}'),
        selected: selected,
        selectedColor: colors.text,
        selectedTileColor: colors.raised,
        leading: Icon(section.icon),
        title: Text(section.title(l10n)),
        subtitle: Text(section.summary(l10n)),
        trailing: wide ? null : Icon(Icons.chevron_right, color: colors.muted),
        onTap: onTap,
      ),
    );
  }
}
