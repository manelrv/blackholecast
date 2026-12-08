import 'dart:async';

import '../../app/title_bar_inset.dart' show TitleBarScope;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/shortcuts.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/first_run.dart';
import '../../state/providers.dart';
import '../account/sign_in_screen.dart';
import '../opml/opml_flows.dart';
import '../shell/window_size.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_effects.dart';
import '../theme/bhc_typography.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import 'welcome_illustration.dart';

/// How the welcome was left. Closing it any other way (Android back on the
/// first screen) reads as [skip].
enum WelcomeExit { skip, start, search, importOpml, signIn }

/// Width of the welcome dialog on tablet and desktop layouts.
const welcomeDialogWidth = 440.0;

/// Shows the welcome (S1 of `odd/tasks/first-run.md`): three full-screen pages
/// on a phone, a [welcomeDialogWidth] modal dialog from the medium size class
/// up; then remembers it as seen and runs what the listener chose on the
/// last page. [context] is the shell's: it stays mounted behind the welcome.
Future<void> showWelcome(BuildContext context, WidgetRef ref) async {
  final size = MediaQuery.sizeOf(context);
  final wide =
      WindowSizeClass.of(size.width, height: size.height) !=
      WindowSizeClass.compact;
  final exit = wide
      ? await showDialog<WelcomeExit>(
          context: context,
          barrierDismissible: false,
          builder: (_) => const WelcomeFlow(dialog: true),
        )
      : await Navigator.of(context, rootNavigator: true).push<WelcomeExit>(
          MaterialPageRoute(builder: (_) => const WelcomeFlow(dialog: false)),
        );
  // Skipping and finishing both set the flag; so does any action.
  await ref.read(welcomeRepositoryProvider).markSeen();
  if (!context.mounted) return;
  final shortcuts = ref.read(shortcutDispatcherProvider);
  switch (exit ?? WelcomeExit.skip) {
    case WelcomeExit.skip:
      break;
    case WelcomeExit.start:
      shortcuts.dispatch(ShortcutAction.home);
    case WelcomeExit.search:
      shortcuts.dispatch(ShortcutAction.search);
    case WelcomeExit.importOpml:
      await startOpmlImport(context, ref);
    case WelcomeExit.signIn:
      await openSignIn(context);
  }
}

const _steps = 3;

/// The three welcome pages. [dialog] picks the wide layout (a card of
/// [welcomeDialogWidth]) over the full-screen one. Leaves through
/// `Navigator.pop` with a [WelcomeExit].
class WelcomeFlow extends StatefulWidget {
  const WelcomeFlow({super.key, required this.dialog});

  final bool dialog;

  @override
  State<WelcomeFlow> createState() => _WelcomeFlowState();
}

class _WelcomeFlowState extends State<WelcomeFlow> {
  int _step = 1;

  void _exit(WelcomeExit exit) => Navigator.of(context).pop(exit);

  void _go(int step) {
    if (step < 1 || step > _steps || step == _step) return;
    setState(() => _step = step);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final motion = BhcMotion.of(context);
    final page = _Page(
      key: ValueKey(_step),
      step: _step,
      dialog: widget.dialog,
      onExit: _exit,
    );
    final body = AnimatedSwitcher(
      duration: reduce ? Duration.zero : motion.enter,
      switchInCurve: motion.enterCurve,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, 0.03),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      ),
      child: page,
    );
    final footer = _Footer(
      step: _step,
      dialog: widget.dialog,
      onBack: () => _go(_step - 1),
      onNext: () => _go(_step + 1),
      onExit: _exit,
    );
    final colors = BhcColors.of(context);
    return PopScope(
      // Back goes to the previous page; on the first one it leaves (skip).
      canPop: _step == 1,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _go(_step - 1);
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              _exit(WelcomeExit.skip),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              _go(_step + 1),
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              _go(_step - 1),
        },
        child: FocusScope(
          autofocus: true,
          child: widget.dialog
              ? Dialog(
                  child: ConstrainedBox(
                    key: const ValueKey('welcome-dialog'),
                    constraints: const BoxConstraints(
                      maxWidth: welcomeDialogWidth,
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(22),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          body,
                          const SizedBox(height: BhcSpacing.lg),
                          footer,
                        ],
                      ),
                    ),
                  ),
                )
              : Scaffold(
                  body: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(-0.64, -1),
                        radius: 1.1,
                        colors: [
                          colors.glow.withValues(
                            alpha: BhcEffects.of(context).welcomeGlowOpacity,
                          ),
                          colors.glow.withValues(alpha: 0),
                        ],
                      ),
                    ),
                    child: SafeArea(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          BhcSpacing.edge,
                          // No bar of its own: clear of the traffic lights.
                          TitleBarScope.topOf(context),
                          BhcSpacing.edge,
                          BhcSpacing.xl,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _TopBar(
                              step: _step,
                              onSkip: () => _exit(WelcomeExit.skip),
                            ),
                            Expanded(child: SingleChildScrollView(child: body)),
                            const SizedBox(height: BhcSpacing.lg),
                            footer,
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      ),
    ).withLabel(widget.dialog ? l10n.welcomeKicker(_step) : null);
  }
}

extension on Widget {
  /// Names the modal region for a screen reader (the dialog only: the
  /// full-screen page is a route of its own).
  Widget withLabel(String? label) => label == null
      ? this
      : Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: label,
          child: this,
        );
}

/// "Bienvenida · 1 de 3" and "Saltar" (the last page has Skip at the bottom).
class _TopBar extends StatelessWidget {
  const _TopBar({required this.step, required this.onSkip});

  final int step;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: Row(
        children: [
          Expanded(child: _Kicker(l10n.welcomeKicker(step))),
          if (step < _steps) _SkipButton(onPressed: onSkip),
        ],
      ),
    );
  }
}

class _Kicker extends StatelessWidget {
  const _Kicker(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text.toUpperCase(),
    style: Theme.of(context).textTheme.labelSmall?.copyWith(
      color: BhcColors.of(context).muted,
      letterSpacing: 0.18 * 11,
    ),
  );
}

class _SkipButton extends StatelessWidget {
  const _SkipButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    key: const ValueKey('welcome-skip'),
    onPressed: onPressed,
    style: TextButton.styleFrom(
      minimumSize: const Size(BhcSpacing.touch, BhcSpacing.touch),
      textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
        decoration: TextDecoration.underline,
        decorationColor: BhcColors.of(context).text,
      ),
    ),
    child: Text(AppLocalizations.of(context).welcomeSkip),
  );
}

/// Progress dots (read as "Screen N of 3") and the buttons of the page.
class _Footer extends StatelessWidget {
  const _Footer({
    required this.step,
    required this.dialog,
    required this.onBack,
    required this.onNext,
    required this.onExit,
  });

  final int step;
  final bool dialog;
  final VoidCallback onBack;
  final VoidCallback onNext;
  final void Function(WelcomeExit exit) onExit;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = BhcColors.of(context);
    final last = step == _steps;
    final dots = Semantics(
      container: true,
      label: l10n.welcomePageOf(step),
      child: ExcludeSemantics(
        child: Row(
          key: const ValueKey('welcome-dots'),
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 1; i <= _steps; i++)
              Container(
                width: i == step ? 22 : 8,
                height: 8,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: i == step ? colors.text : colors.ringTrack,
                  borderRadius: BorderRadius.circular(
                    BhcShapes.of(context).pill,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    final primary = FilledButton(
      key: ValueKey(last ? 'welcome-start' : 'welcome-next'),
      autofocus: dialog,
      onPressed: last ? () => onExit(WelcomeExit.start) : onNext,
      style: FilledButton.styleFrom(
        minimumSize: Size(dialog ? 0 : double.infinity, dialog ? 44 : 52),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BhcShapes.of(context).pill),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 24),
      ),
      child: Text(last ? l10n.welcomeStart : l10n.welcomeNext),
    );
    final back = OutlinedButton(
      key: const ValueKey('welcome-back'),
      onPressed: onBack,
      style: OutlinedButton.styleFrom(
        minimumSize: Size(dialog ? 0 : BhcSpacing.touch + 8, dialog ? 44 : 52),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BhcShapes.of(context).card),
        ),
      ),
      child: Semantics(
        label: l10n.welcomeBack,
        excludeSemantics: true,
        child: dialog
            ? Text(l10n.welcomeBack)
            : const Icon(Icons.arrow_back, size: 20),
      ),
    );
    if (dialog) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          dots,
          const SizedBox(height: BhcSpacing.lg),
          Row(
            children: [
              _SkipButton(onPressed: () => onExit(WelcomeExit.skip)),
              const Spacer(),
              if (step > 1) ...[back, const SizedBox(width: BhcSpacing.sm)],
              primary,
            ],
          ),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        dots,
        const SizedBox(height: 14),
        if (step == 2)
          Row(
            children: [
              back,
              const SizedBox(width: 10),
              Expanded(child: primary),
            ],
          )
        else
          primary,
        if (last)
          Align(child: _SkipButton(onPressed: () => onExit(WelcomeExit.skip))),
      ],
    );
  }
}

/// The content of one page: illustration, title and text. In the dialog the
/// illustration sits beside the text (above the actions on the last page).
class _Page extends StatelessWidget {
  const _Page({
    super.key,
    required this.step,
    required this.dialog,
    required this.onExit,
  });

  final int step;
  final bool dialog;
  final void Function(WelcomeExit exit) onExit;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);

    final (title, label, icon, satellites) = switch (step) {
      1 => (
        l10n.welcome1Title,
        l10n.welcome1Illustration,
        Icons.shield_outlined,
        const <WelcomeSatellite>[],
      ),
      2 => (
        l10n.welcome2Title,
        l10n.welcome2Illustration,
        Icons.home_outlined,
        const [
          WelcomeSatellite(Icons.subtitles_outlined, radius: 120),
          WelcomeSatellite(Icons.graphic_eq, radius: 84, degrees: 150),
          WelcomeSatellite(Icons.cloud_outlined, radius: 120, degrees: 60),
        ],
      ),
      _ => (
        l10n.welcome3Title,
        l10n.welcome3Illustration,
        Icons.add,
        const [
          WelcomeSatellite(Icons.search, radius: 120),
          WelcomeSatellite(
            Icons.file_download_outlined,
            radius: 120,
            degrees: 30,
          ),
          WelcomeSatellite(Icons.person_outline, radius: 120, degrees: 150),
        ],
      ),
    };

    Widget illustration(double size) => Center(
      child: WelcomeIllustration(
        size: size,
        value: step / _steps,
        centerIcon: icon,
        label: label,
        satellites: satellites,
        drift: step < _steps,
      ),
    );

    final titleStyle = dialog
        ? theme.textTheme.headlineSmall?.copyWith(
            fontFamily: BhcTypography.of(context).display,
            fontWeight: BhcType.medium,
            fontSize: 22,
            height: 26 / 22,
          )
        : theme.textTheme.displayMedium;
    final heading = Semantics(
      header: true,
      liveRegion: true,
      child: Text(title, style: titleStyle),
    );
    final bodyStyle =
        (dialog ? theme.textTheme.bodyMedium : theme.textTheme.bodyLarge)
            ?.copyWith(color: colors.muted);

    final Widget text = switch (step) {
      1 => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.welcome1Body, style: bodyStyle),
          const SizedBox(height: 14),
          Semantics(
            container: true,
            label: l10n.welcomePromiseLabel,
            child: Wrap(
              spacing: BhcSpacing.sm,
              runSpacing: BhcSpacing.sm,
              children: [
                _Chip(l10n.welcomePromiseNoTrackers, Icons.shield_outlined),
                _Chip(l10n.welcomePromiseNoAds),
                _Chip(l10n.welcomePromiseOpenSource),
              ],
            ),
          ),
        ],
      ),
      2 =>
        dialog
            ? Text(l10n.welcome2Summary, style: bodyStyle)
            : Column(
                children: [
                  _Point(
                    Icons.subtitles_outlined,
                    l10n.welcome2TranscribeTitle,
                    l10n.welcome2TranscribeBody,
                  ),
                  _Point(
                    Icons.graphic_eq,
                    l10n.welcome2SilenceTitle,
                    l10n.welcome2SilenceBody,
                  ),
                  _Point(
                    Icons.cloud_outlined,
                    l10n.welcome2SyncTitle,
                    l10n.welcome2SyncBody,
                  ),
                ],
              ),
      _ => Semantics(
        container: true,
        label: l10n.welcomeWaysLabel,
        child: Column(
          children: [
            _Way(
              key: const ValueKey('welcome-search'),
              icon: Icons.search,
              title: l10n.welcomeSearchTitle,
              body: l10n.welcomeSearchBody,
              onTap: () => onExit(WelcomeExit.search),
            ),
            _Way(
              key: const ValueKey('welcome-import'),
              icon: Icons.file_download_outlined,
              title: l10n.opmlImportAction,
              body: l10n.welcomeImportBody,
              onTap: () => onExit(WelcomeExit.importOpml),
            ),
            _Way(
              key: const ValueKey('welcome-sign-in'),
              icon: Icons.person_outline,
              title: l10n.accountSignIn,
              body: l10n.welcomeSignInBody,
              onTap: () => onExit(WelcomeExit.signIn),
            ),
          ],
        ),
      ),
    };

    final Widget content;
    if (!dialog) {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          illustration(switch (step) {
            1 => 260,
            2 => 220,
            _ => 150,
          }),
          const SizedBox(height: BhcSpacing.lg),
          heading,
          const SizedBox(height: 10),
          text,
        ],
      );
    } else if (step < _steps) {
      content = Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(width: 140, child: illustration(140)),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Kicker(l10n.welcomeKicker(step)),
                const SizedBox(height: 6),
                heading,
                const SizedBox(height: 6),
                text,
              ],
            ),
          ),
        ],
      );
    } else {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              illustration(96),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Kicker(l10n.welcomeKicker(step)),
                    const SizedBox(height: 6),
                    heading,
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: BhcSpacing.md),
          text,
        ],
      );
    }
    return Semantics(container: true, explicitChildNodes: true, child: content);
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.label, [this.icon]);

  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    return Container(
      constraints: const BoxConstraints(minHeight: 32),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        border: Border.all(color: colors.muted),
        borderRadius: BorderRadius.circular(BhcShapes.of(context).card),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 16, color: colors.text),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(label, style: Theme.of(context).textTheme.labelMedium),
          ),
        ],
      ),
    );
  }
}

/// One of the three ideas of page 2: a ringed icon, a title and a line.
class _Point extends StatelessWidget {
  const _Point(this.icon, this.title, this.body);

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: MergeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colors.raised,
                border: Border.all(color: colors.text, width: 1.5),
              ),
              child: Icon(icon, color: colors.text),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontFamily: BhcTypography.of(context).display,
                      fontWeight: BhcType.medium,
                      fontSize: 17,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    body,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.muted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A way to start on the last page: a whole row with a clear destination.
class _Way extends StatelessWidget {
  const _Way({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String body;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 60),
          padding: const EdgeInsets.symmetric(vertical: BhcSpacing.sm),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: colors.hairline)),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: colors.raised,
                  borderRadius: BorderRadius.circular(
                    BhcShapes.of(context).small * 2,
                  ),
                  border: Border.all(color: colors.hairline),
                ),
                child: Icon(icon, color: colors.text),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontFamily: BhcTypography.of(context).display,
                        fontWeight: BhcType.medium,
                      ),
                    ),
                    Text(
                      body,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: colors.muted),
            ],
          ),
        ),
      ),
    );
  }
}
