import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/account_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../account/sync_text.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/filled_search_field.dart';

/// Height of the unified title bar.
const double shellTopBarHeight = 52;

/// Room kept at the start for the window's traffic lights (the native title
/// bar is transparent and the content runs under it).
const double shellTopBarLeadingInset = 78;

/// Widest the search field grows.
const double shellTopBarSearchMaxWidth = 520;

/// The top bar of the unified title bar (macOS, T3d): across the whole
/// window, above the sidebar, content and Now Playing column. Start to end:
/// room for the traffic lights, Back and Forward of the current destination,
/// the search field (centred, it searches in place: the shell shows the
/// Search destination, which reads the text from [searchInputProvider]), the
/// sync status and the account button (opens You).
///
/// The empty area of the bar moves the window (a pan asks the native side to
/// start a drag) and a double tap zooms it, as a native title bar does; the
/// buttons and the field never start a drag.
class ShellTopBar extends ConsumerStatefulWidget {
  const ShellTopBar({
    super.key,
    required this.canGoBack,
    required this.canGoForward,
    required this.onBack,
    required this.onForward,
    required this.onSearch,
    required this.onAccount,
  });

  final bool canGoBack;
  final bool canGoForward;
  final VoidCallback onBack;
  final VoidCallback onForward;

  /// Typing or submitting: the shell shows the Search destination.
  final VoidCallback onSearch;

  /// Opens You.
  final VoidCallback onAccount;

  @override
  ConsumerState<ShellTopBar> createState() => _ShellTopBarState();
}

class _ShellTopBarState extends ConsumerState<ShellTopBar> {
  late final _controller = TextEditingController(
    text: ref.read(searchInputProvider).text,
  );
  final _focus = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _setText(String text) {
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _changed(String text) {
    ref.read(searchInputProvider.notifier).setText(text);
    if (text.trim().isNotEmpty) widget.onSearch();
  }

  void _submitted(String text) {
    if (text.trim().isEmpty) return;
    widget.onSearch();
    ref.read(searchInputProvider.notifier).submit();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    // Escape empties the field and gives the keyboard back.
    if (_controller.text.isNotEmpty) {
      _setText('');
      ref.read(searchInputProvider.notifier).setText('');
    }
    _focus.unfocus();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // The Search destination (or a recent search) may change the text.
    ref.listen(searchInputProvider.select((s) => s.text), (_, text) {
      if (text != _controller.text) _setText(text);
    });
    // The search shortcut (Cmd+F) focuses the field.
    ref.listen(searchFocusRequestProvider, (_, _) {
      _focus.requestFocus();
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
    });
    final window = ref.read(desktopWindowProvider);
    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Container(
        key: const ValueKey('top-bar'),
        height: shellTopBarHeight,
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: BhcColors.of(context).hairline),
          ),
        ),
        child: Stack(
          children: [
            // Under the controls: what they leave empty moves the window.
            Positioned.fill(
              child: GestureDetector(
                key: const ValueKey('top-bar-drag'),
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) => unawaited(window?.startDrag()),
                onDoubleTap: () => unawaited(window?.zoom()),
              ),
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: BhcSpacing.md),
              child: Row(
                children: [
                  const SizedBox(width: shellTopBarLeadingInset),
                  IconButton(
                    key: const ValueKey('top-bar-back'),
                    tooltip: l10n.topBarBack,
                    onPressed: widget.canGoBack ? widget.onBack : null,
                    icon: const Icon(Icons.arrow_back),
                  ),
                  IconButton(
                    key: const ValueKey('top-bar-forward'),
                    tooltip: l10n.topBarForward,
                    onPressed: widget.canGoForward ? widget.onForward : null,
                    icon: const Icon(Icons.arrow_forward),
                  ),
                  Expanded(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: shellTopBarSearchMaxWidth,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: BhcSpacing.sm,
                          ),
                          child: Focus(
                            canRequestFocus: false,
                            onKeyEvent: _key,
                            child: FilledSearchField(
                              fieldKey: const ValueKey('top-bar-search'),
                              clearKey: const ValueKey('top-bar-search-clear'),
                              controller: _controller,
                              focusNode: _focus,
                              hint: l10n.searchFieldHint,
                              dense: true,
                              keyboardType: TextInputType.text,
                              onChanged: _changed,
                              onSubmitted: _submitted,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const _SyncIndicator(),
                  _AccountButton(onPressed: widget.onAccount),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The sync state at a glance (signed in only): an icon whose tooltip is the
/// status line of the account card; tapping it syncs now.
class _SyncIndicator extends ConsumerWidget {
  const _SyncIndicator();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(accountStateProvider).value is! SignedIn) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    final sync =
        ref.watch(syncStatusProvider).value ??
        ref.read(syncControllerProvider).status;
    final colors = BhcColors.of(context);
    final failed = sync.failure != null && !sync.syncing;
    return IconButton(
      key: const ValueKey('top-bar-sync'),
      tooltip: syncStatusText(l10n, sync, ref.read(accountClockProvider)()),
      onPressed: sync.syncing
          ? null
          : () => unawaited(ref.read(syncControllerProvider).syncNow()),
      icon: Icon(
        sync.syncing
            ? Icons.sync
            : failed
            ? Icons.sync_problem_outlined
            : Icons.cloud_done_outlined,
        size: 20,
        color: failed ? Theme.of(context).colorScheme.error : colors.muted,
      ),
    );
  }
}

/// The initial of the signed-in email (or a person icon): opens You.
class _AccountButton extends ConsumerWidget {
  const _AccountButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final state = ref.watch(accountStateProvider).value;
    final email = state is SignedIn ? state.email.trim() : '';
    return IconButton(
      key: const ValueKey('top-bar-account'),
      tooltip: l10n.topBarAccount,
      onPressed: onPressed,
      icon: email.isEmpty
          ? const Icon(Icons.person_outline)
          : Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: theme.colorScheme.surfaceContainerHigh,
              ),
              child: Text(
                String.fromCharCode(email.runes.first).toUpperCase(),
                style: theme.textTheme.labelLarge?.copyWith(
                  color: BhcColors.of(context).text,
                ),
              ),
            ),
    );
  }
}
