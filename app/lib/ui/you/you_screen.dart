import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/account_repository.dart';
import '../../domain/listening_stats.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../account/sign_in_screen.dart';
import '../account/sync_text.dart';
import '../downloads/downloads_screen.dart';
import '../history/history_screen.dart';
import '../opml/opml_flows.dart';
import '../settings/about_screen.dart';
import '../settings/account_screen.dart';
import '../settings/settings_screen.dart';
import '../stats/stats_screen.dart';
import '../theme/bhc_colors.dart';
import '../bookmarks/bookmarks_screen.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/format_bytes.dart';
import '../widgets/group_label.dart';
import '../widgets/hairline_rule.dart';
import '../widgets/screen_header.dart';

/// The "You" tab (S10): the account card, the week's listening time and the
/// entries in three groups: Listening (History, Bookmarks, Statistics), Library
/// (Downloads, OPML) and App (Settings, About). No amber.
class YouScreen extends ConsumerStatefulWidget {
  /// [clock] is the current time (tests set it; the week of the strip follows).
  const YouScreen({super.key, this.clock});

  final DateTime Function()? clock;

  @override
  ConsumerState<YouScreen> createState() => _YouScreenState();
}

class _YouScreenState extends ConsumerState<YouScreen> {
  /// Redraws "Synced 5 minutes ago" while the tab stays open.
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  DateTime Function() get _clock => widget.clock ?? DateTime.now;

  void _open(Widget screen) => unawaited(
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => screen)),
  );

  Future<void> _opml(BuildContext entryContext) async {
    final l10n = AppLocalizations.of(context);
    final choice = await showModalBottomSheet<bool>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.file_download_outlined),
              title: Text(l10n.settingsImportOpml),
              subtitle: Text(l10n.settingsImportOpmlHint),
              onTap: () => Navigator.of(context).pop(true),
            ),
            ListTile(
              leading: const Icon(Icons.file_upload_outlined),
              title: Text(l10n.settingsExportOpml),
              subtitle: Text(l10n.settingsExportOpmlHint),
              onTap: () => Navigator.of(context).pop(false),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !entryContext.mounted) return;
    if (choice) {
      await startOpmlImport(entryContext, ref);
    } else {
      await exportOpmlSubscriptions(entryContext, ref);
    }
  }

  Widget _entry(
    IconData icon,
    String title,
    VoidCallback onTap, {
    String? subtitle,
  }) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
    leading: Icon(icon),
    title: Text(title),
    subtitle: subtitle == null
        ? null
        : Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitleTextStyle: Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: BhcColors.of(context).muted),
    onTap: onTap,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final bytes = ref.watch(downloadedBytesProvider).value;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.only(bottom: BhcSpacing.xl),
          children: [
            ScreenHeader(
              title: l10n.navYou,
              titleKey: const ValueKey('you-title'),
            ),
            _AccountCard(onOpenDetails: () => _open(const AccountScreen())),
            _WeekStrip(
              clock: _clock,
              onOpen: () => _open(StatsScreen(clock: _clock)),
            ),
            GroupLabel(l10n.youGroupListening),
            _entry(
              Icons.history,
              l10n.historyTitle,
              () => _open(HistoryScreen(clock: _clock)),
            ),
            _entry(
              Icons.bookmark_border,
              l10n.bookmarksTitle,
              () => _open(const BookmarksScreen()),
            ),
            _entry(
              Icons.bar_chart,
              l10n.statsTitle,
              () => _open(StatsScreen(clock: _clock)),
            ),
            const HairlineRule(indent: BhcSpacing.edge),
            GroupLabel(l10n.youGroupLibrary),
            _entry(
              Icons.download,
              l10n.downloadsTitle,
              () => _open(const DownloadsScreen()),
              subtitle: bytes == null
                  ? null
                  : l10n.downloadsTotalSize(formatBytes(bytes, locale)),
            ),
            Builder(
              builder: (entryContext) => _entry(
                Icons.swap_vert,
                l10n.youOpml,
                () => unawaited(_opml(entryContext)),
              ),
            ),
            const HairlineRule(indent: BhcSpacing.edge),
            GroupLabel(l10n.youGroupApp),
            _entry(
              Icons.settings,
              l10n.settingsTitle,
              () => _open(const SettingsScreen()),
            ),
            _entry(
              Icons.info_outline,
              l10n.settingsAbout,
              () => _open(const AboutScreen()),
            ),
          ],
        ),
      ),
    );
  }
}

/// The account at the top of You: signed in shows the email, the sync status
/// and a quiet Sync now; signed out, one line about the optional sync and a
/// Sign in button; unavailable, a muted line.
class _AccountCard extends ConsumerWidget {
  const _AccountCard({required this.onOpenDetails});

  final VoidCallback onOpenDetails;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: colors.muted);
    final available = ref.watch(accountsAvailableProvider);
    final account = ref.watch(accountStateProvider).value;
    final sync =
        ref.watch(syncStatusProvider).value ??
        ref.read(syncControllerProvider).status;

    VoidCallback? onTap;
    final Widget content;
    if (!available) {
      content = Text(l10n.accountUnavailable, style: muted);
    } else {
      switch (account) {
        case null:
          return const SizedBox.shrink();
        case SignedOut():
          content = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.accountSignInPrompt, style: muted),
              const SizedBox(height: BhcSpacing.md),
              OutlinedButton(
                onPressed: () => openSignIn(context),
                child: Text(l10n.accountSignIn),
              ),
            ],
          );
        case AccountUnreadable():
          onTap = onOpenDetails;
          content = Text(l10n.accountUnreadable, style: muted);
        case SignedIn(:final email):
          onTap = onOpenDetails;
          content = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.accountSignedInAs(email),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontFamily: BhcType.display,
                  fontWeight: BhcType.medium,
                  color: colors.text,
                ),
              ),
              const SizedBox(height: BhcSpacing.xs),
              Text(
                syncStatusText(l10n, sync, ref.read(accountClockProvider)()),
                style: muted,
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: sync.syncing
                      ? null
                      : () => unawaited(
                          ref.read(syncControllerProvider).syncNow(),
                        ),
                  child: Text(l10n.accountSyncNow),
                ),
              ),
            ],
          );
      }
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        0,
        BhcSpacing.edge,
        BhcSpacing.md,
      ),
      child: Material(
        key: const ValueKey('you-account-card'),
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(BhcRadius.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(BhcSpacing.lg),
            child: Row(
              children: [
                Expanded(child: content),
                if (onTap != null)
                  Icon(Icons.chevron_right, color: colors.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "This week · 5 h 12 min": the listening time of the current calendar week
/// from the statistics; nothing while the week has no time. Opens Statistics.
class _WeekStrip extends ConsumerWidget {
  const _WeekStrip({required this.clock, required this.onOpen});

  final DateTime Function() clock;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = BhcColors.of(context);
    final now = clock().toLocal();
    final (from, to) = statsWeekBounds(
      DateTime(now.year, now.month, now.day),
      MaterialLocalizations.of(context).firstDayOfWeekIndex,
    );
    final listened = ref
        .watch(listeningStatsProvider((from, to, StatsBucket.day)))
        .value
        ?.total
        .listened;
    if (listened == null || listened <= Duration.zero) {
      return const SizedBox.shrink();
    }
    return Column(
      children: [
        const HairlineRule(indent: BhcSpacing.edge),
        InkWell(
          key: const ValueKey('you-week-strip'),
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: BhcSpacing.edge,
              vertical: BhcSpacing.lg,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.historyThisWeek(formatStatsDuration(l10n, listened)),
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontFamily: BhcType.display,
                      fontWeight: BhcType.medium,
                      color: colors.text,
                    ),
                  ),
                ),
                Icon(Icons.chevron_right, color: colors.muted),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
