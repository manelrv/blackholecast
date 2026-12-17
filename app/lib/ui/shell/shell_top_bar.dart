import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/account_repository.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/discover.dart';
import '../../state/providers.dart';
import '../account/sync_text.dart';
import '../discover/discover_labels.dart';
import '../search/search_action_ui.dart';
import '../search/search_filter.dart';
import '../search/search_opener.dart';
import '../search/unified_search_controller.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/filled_search_field.dart';
import 'desktop_header.dart';
import 'discover_panel.dart';
import 'key_chips.dart';
import 'search_panel.dart';

/// Height of the unified title bar.
const double shellTopBarHeight = 52;

/// Height of the Linux header bar (client-side decorations): it is the whole
/// title bar, with the window buttons.
const double shellTopBarHeightClientDecorations = 56;

/// Room kept at the start for the window's traffic lights (the native title
/// bar is transparent and the content runs under it).
const double shellTopBarLeadingInset = 78;

/// Widest the search field grows.
const double shellTopBarSearchMaxWidth = 520;

/// Widest the search field grows in the Linux header bar.
const double shellTopBarSearchMaxWidthClientDecorations = 440;

/// The top bar of the unified title bar (macOS, T3d): across the whole
/// window, above the sidebar, content and Now Playing column. Start to end:
/// room for the traffic lights, Back and Forward of the current destination,
/// the search field (centred), the sync status and the account button (opens
/// You).
///
/// Focusing the empty field opens the same panel with compact Discover shelves
/// ("For you" and "Trending", from the Search tab's controller and device
/// cache; nothing when the directory has nothing to show), walked with the
/// same keys; typing replaces them with the results.
///
/// Typing in the field opens the search panel under it (T2, S4: the grouped
/// results, a few rows each, with ↑ ↓ Enter Esc) and does not leave the
/// current destination. "See all results" (or Enter with no row highlighted,
/// or ⌘↩) shows the Search destination, which reads the text from
/// [searchInputProvider]; while that destination is the one shown the panel
/// stays closed and the field drives its query in place.
///
/// The empty area of the bar moves the window (a pan asks the native side to
/// start a drag) and a double tap zooms it, as a native title bar does; the
/// buttons and the field never start a drag.
///
/// On Linux ([PlatformServices.clientDecorations]) the bar is the window's
/// only title bar: no room for traffic lights, 56 dp, the field (with a
/// `Ctrl F` hint, at most 440 dp) centred, the sync status, the ☰ main menu
/// ([AppMenuButton], F10) and the minimize, maximize and close buttons
/// ([WindowButtons]) at the end; the account button is not there (You is a
/// destination and Ctrl+5).
class ShellTopBar extends ConsumerStatefulWidget {
  const ShellTopBar({
    super.key,
    required this.canGoBack,
    required this.canGoForward,
    required this.onBack,
    required this.onForward,
    required this.onSearch,
    required this.onAccount,
    required this.searchActive,
    required this.navigator,
  });

  final bool canGoBack;
  final bool canGoForward;
  final VoidCallback onBack;
  final VoidCallback onForward;

  /// "See all results" or Enter: the shell shows the Search destination.
  final VoidCallback onSearch;

  /// The Search destination is the one shown: no panel, the destination
  /// shows the results.
  final bool searchActive;

  /// The navigator of the destination shown: where a panel result opens.
  final NavigatorState? Function() navigator;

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
  late final _search = UnifiedSearchController(
    ref.read(searchServiceProvider),
    limitPerGroup: searchPanelFilteredLimit,
  );
  late final _opener = SearchOpener(ref, widget.navigator);
  final _portal = OverlayPortalController();
  final _fieldKey = GlobalKey();
  final _tapGroup = Object();

  /// The panel was closed (Escape, a click outside, a result opened) and the
  /// text has not changed since.
  bool _dismissed = false;

  /// The row of the panel the keyboard is on, by [PanelItem.id] (null for
  /// none: the field), so it stays on the same row when rows come or go
  /// before it. [_highlightAt] is where that row was last seen.
  String? _highlightId;
  int _highlightAt = -1;

  void _clearHighlight() {
    _highlightId = null;
    _highlightAt = -1;
  }

  /// The index of the highlighted row in [items]. A row that is gone gives
  /// way to the one before its last place, or to none.
  int _highlightIn(List<PanelItem> items) {
    final id = _highlightId;
    if (id == null) return -1;
    final found = items.indexWhere((item) => item.id == id);
    if (found >= 0) return _highlightAt = found;
    final previous = math.min(_highlightAt - 1, items.length - 1);
    if (previous < 0) {
      _clearHighlight();
      return -1;
    }
    _highlightId = items[previous].id;
    return _highlightAt = previous;
  }

  @override
  void initState() {
    super.initState();
    _search.addListener(() {
      if (mounted) setState(() {});
    });
    _focus.addListener(() {
      // Clicking into the field again brings the panel back.
      if (_focus.hasFocus && _dismissed) _reopen();
      if (_focus.hasFocus && !_hasText && !widget.searchActive) {
        // The shelves of the empty field (the same ones as the Search tab).
        unawaited(ref.read(discoverControllerProvider.notifier).open());
      }
      if (mounted) setState(() {});
    });
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _portal.show();
    });
  }

  @override
  void didUpdateWidget(ShellTopBar old) {
    super.didUpdateWidget(old);
    if (widget.searchActive && !old.searchActive) {
      // The Search destination answers from here on.
      _search.clear();
      _dismissed = true;
      _clearHighlight();
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool get _hasText => _controller.text.trim().isNotEmpty;

  /// The Discover rows of the empty field, under the field's focus.
  DiscoverPanelRows get _shelves =>
      DiscoverPanelRows.of(ref.read(discoverControllerProvider), {
        for (final p
            in ref.read(subscriptionsProvider).value ?? const <Podcast>[])
          normalizeFeedUrl(p.feedUrl),
      });

  bool get _showsShelves => !_hasText && _focus.hasFocus && !_shelves.isEmpty;

  bool get _open =>
      !widget.searchActive && !_dismissed && (_hasText || _showsShelves);

  void _reopen() {
    if (widget.searchActive) return;
    setState(() {
      _dismissed = false;
      _clearHighlight();
    });
    if (_hasText) _search.setQuery(_controller.text);
  }

  void _dismiss() {
    if (!_dismissed) setState(() => _dismissed = true);
  }

  void _setText(String text) {
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  /// Typing: the panel shows the results (the Search destination, when it is
  /// the one shown, follows [searchInputProvider] itself).
  void _changed(String text) {
    ref.read(searchInputProvider.notifier).setText(text);
    setState(() {
      _dismissed = false;
      _clearHighlight();
    });
    if (!widget.searchActive) _search.setQuery(text);
  }

  /// Enter with no row highlighted: the Search destination runs the search.
  void _submitted(String text) {
    if (text.trim().isEmpty) return;
    _seeAll();
  }

  void _seeAll() {
    if (!_hasText) return;
    setState(() => _dismissed = true);
    widget.onSearch();
    ref.read(searchInputProvider.notifier).submit();
  }

  List<PanelItem> get _items => _hasText
      ? panelItems(
          _search.results,
          ref.read(searchFilterProvider),
          searchActionsFor(
            ref,
            AppLocalizations.of(context),
            _controller.text.trim(),
          ),
        )
      : [for (final p in _shelves.podcasts) PanelDiscover(discoverResult(p))];

  /// Opens [item] where the listener is, and closes the panel.
  void _activate(PanelItem item) {
    final query = _controller.text.trim();
    switch (item) {
      case PanelLink() || PanelSeeAll():
        _seeAll();
        return;
      case PanelAction(:final action):
        runSearchAction(context, ref, action);
      case PanelPodcast(:final podcast):
        _opener.podcast(podcast, query: query);
      case PanelEpisode(:final hit):
        _opener.episode(hit, query: query);
      case PanelTranscript(:final hit):
        _opener.transcript(hit, query: query);
      case PanelBookmark(:final hit):
        _opener.bookmark(hit, query: query);
      case PanelDiscover(:final result):
        // A shelf row (no text) is not a search: nothing to remember.
        unawaited(
          query.isEmpty
              ? _opener.open(result)
              : _opener.discover(result, query: query),
        );
    }
    setState(() => _dismissed = true);
    _focus.unfocus();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final down = event is KeyDownEvent;
    if (key == LogicalKeyboardKey.escape && down) {
      // The first Escape closes the panel, the next one empties the field and
      // gives the keyboard back.
      if (_open) {
        setState(() => _dismissed = true);
        return KeyEventResult.handled;
      }
      if (_controller.text.isNotEmpty) {
        _setText('');
        ref.read(searchInputProvider.notifier).setText('');
        _search.clear();
      }
      _focus.unfocus();
      return KeyEventResult.handled;
    }
    if (widget.searchActive) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      if (!_open) {
        if (key == LogicalKeyboardKey.arrowDown &&
            (_hasText || _showsShelves)) {
          _reopen();
        }
        return KeyEventResult.handled;
      }
      final items = _items;
      final current = _highlightIn(items);
      final next = key == LogicalKeyboardKey.arrowDown
          ? math.min(current + 1, items.length - 1)
          : math.max(current - 1, -1);
      setState(() {
        _highlightId = next < 0 ? null : items[next].id;
        _highlightAt = next;
      });
      return KeyEventResult.handled;
    }
    if (down &&
        _open &&
        (key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter)) {
      if (HardwareKeyboard.instance.isMetaPressed) {
        _seeAll();
        return KeyEventResult.handled;
      }
      final items = _items;
      final highlighted = _highlightIn(items);
      if (highlighted >= 0) {
        _activate(items[highlighted]);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  /// The panel, in the overlay under the field: centred on it, at most
  /// [searchPanelMaxWidth] wide and [searchPanelMaxHeightShare] of the window
  /// high, and kept inside the window.
  Widget _panel(BuildContext context) {
    final window = MediaQuery.sizeOf(context);
    final box = _fieldKey.currentContext?.findRenderObject();
    if (!_open || box is! RenderBox || !box.attached || !box.hasSize) {
      return const SizedBox.shrink();
    }
    final field = box.localToGlobal(Offset.zero) & box.size;
    const margin = BhcSpacing.md;
    final width = math.min(searchPanelMaxWidth, window.width - 2 * margin);
    final left = (field.center.dx - width / 2)
        .clamp(margin, math.max(margin, window.width - width - margin))
        .toDouble();
    final top = field.bottom + BhcSpacing.xs;
    final items = _items;
    final highlight = _highlightIn(items);
    final shelves = _hasText ? null : _shelves;
    return Positioned(
      left: left,
      top: top,
      width: width,
      child: TapRegion(
        groupId: _tapGroup,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: math.min(
              window.height * searchPanelMaxHeightShare,
              window.height - top - margin,
            ),
          ),
          child: shelves != null
              ? DiscoverPanel(
                  rows: shelves,
                  highlight: highlight,
                  onActivate: (p) =>
                      _activate(PanelDiscover(discoverResult(p))),
                )
              : SearchPanel(
                  results: _search.results,
                  items: items,
                  highlight: highlight,
                  query: _controller.text.trim(),
                  onActivate: _activate,
                  onRetry: _search.retry,
                ),
        ),
      ),
    );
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
    // The panel's rows follow the filter.
    ref.watch(searchFilterProvider);
    // The shelves of the empty field follow Discover and the library.
    ref.watch(discoverControllerProvider);
    ref.watch(subscriptionsProvider);
    searchActionSources(ref);
    final window = ref.read(desktopWindowProvider);
    final csd = ref.watch(
      platformServicesProvider.select((s) => s.clientDecorations),
    );
    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Container(
        key: const ValueKey('top-bar'),
        height: csd ? shellTopBarHeightClientDecorations : shellTopBarHeight,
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
              padding: EdgeInsetsDirectional.only(
                // The Windows caption buttons touch the window's edge.
                end: csd
                    ? (Theme.of(context).platform == TargetPlatform.windows
                          ? 0
                          : BhcSpacing.xs)
                    : BhcSpacing.md,
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: csd ? BhcSpacing.sm : shellTopBarLeadingInset,
                  ),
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
                        constraints: BoxConstraints(
                          maxWidth: csd
                              ? shellTopBarSearchMaxWidthClientDecorations
                              : shellTopBarSearchMaxWidth,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: BhcSpacing.sm,
                          ),
                          child: TapRegion(
                            groupId: _tapGroup,
                            onTapOutside: (_) => _dismiss(),
                            child: OverlayPortal(
                              controller: _portal,
                              overlayChildBuilder: _panel,
                              child: Focus(
                                key: _fieldKey,
                                canRequestFocus: false,
                                onKeyEvent: _key,
                                child: FilledSearchField(
                                  fieldKey: const ValueKey('top-bar-search'),
                                  clearKey: const ValueKey(
                                    'top-bar-search-clear',
                                  ),
                                  controller: _controller,
                                  focusNode: _focus,
                                  hint: l10n.searchFieldHint,
                                  dense: true,
                                  emptyTrailing: csd
                                      ? const KeyChips(keys: ['Ctrl', 'F'])
                                      : null,
                                  keyboardType: TextInputType.text,
                                  onChanged: _changed,
                                  onSubmitted: _submitted,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const _SyncIndicator(),
                  if (csd) ...[
                    const AppMenuButton(),
                    const WindowButtons(),
                  ] else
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
