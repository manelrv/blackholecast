import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_theme_file.dart';
import '../theme/bhc_tokens.dart';

/// The localized name of a bundled theme: its ARB string by id, else the
/// name in the file.
String themeName(AppLocalizations l10n, BhcThemeFile theme) =>
    switch (theme.id) {
      'standard' => l10n.themeNameStandard,
      'terminal-fosforo' => l10n.themeNameTerminalFosforo,
      'escritorio-chaflan' => l10n.themeNameEscritorioChaflan,
      _ => theme.name,
    };

/// The painted size of a [Radio] circle, stroke included.
const _radioCircleDiameter = 18.0;

/// Settings > Appearance: the "Theme" label and one radio row per bundled
/// theme. Choosing a row applies the theme at once and stores the id on this
/// device only (S6).
class ThemePicker extends ConsumerWidget {
  const ThemePicker({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final themes = ref.watch(bundledThemesProvider).value ?? const [];
    if (themes.isEmpty) return const SizedBox.shrink();
    final selected = ref.watch(selectedThemeProvider).id;
    final brightness = Theme.of(context).brightness;
    // The radio paints an 18 px circle (radius 8 plus half its stroke) in the
    // middle of a box (tap target size plus density). Pull the box left by
    // the empty space beside the circle so the circle itself starts on the
    // edge; the row stays as tall and as tappable as before.
    final box =
        (kMinInteractiveDimension - 8) +
        Theme.of(context).visualDensity.baseSizeAdjustment.dx;
    final circleInset = (box - _radioCircleDiameter) / 2;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            BhcSpacing.edge,
            16,
            BhcSpacing.edge,
            0,
          ),
          child: Text(
            l10n.settingsTheme,
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
        RadioGroup<String>(
          groupValue: selected,
          onChanged: (id) {
            if (id != null) {
              ref.read(themeChoiceRepositoryProvider).set(id);
            }
          },
          child: Column(
            children: [
              for (final theme in themes)
                RadioListTile<String>(
                  key: ValueKey('theme-${theme.id}'),
                  value: theme.id,
                  contentPadding: EdgeInsetsDirectional.only(
                    start: BhcSpacing.edge - circleInset,
                    end: BhcSpacing.edge,
                  ),
                  title: Text(themeName(l10n, theme)),
                  secondary: _ThemePreview(
                    theme: theme,
                    brightness: brightness,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Three swatches (background, text, corona) of [theme] in its corner shape.
class _ThemePreview extends StatelessWidget {
  const _ThemePreview({required this.theme, required this.brightness});

  final BhcThemeFile theme;
  final Brightness brightness;

  @override
  Widget build(BuildContext context) {
    final p =
        (brightness == Brightness.dark ? theme.dark : theme.light).palette;
    final shapes = theme.shapes;
    return ExcludeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final color in [p.background, p.text, p.corona])
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: DecoratedBox(
                key: ValueKey('theme-${theme.id}-swatch'),
                decoration: shapes.decoration(
                  shapes.cell,
                  color: color,
                  side: BorderSide(color: p.hairline),
                ),
                child: const SizedBox(width: 20, height: 20),
              ),
            ),
        ],
      ),
    );
  }
}
