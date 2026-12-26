import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/account_repository.dart';
import '../../domain/sync.dart';
import '../../domain/listening_stats.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../account/sign_in_screen.dart';
import '../account/block_why_button.dart';
import '../account/sync_text.dart';
import '../settings/about_screen.dart';
import '../settings/account_screen.dart';
import '../settings/settings_screen.dart';
import '../stats/stats_screen.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_typography.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/group_label.dart';
import '../widgets/hairline_rule.dart';
import '../widgets/screen_header.dart';
import '../widgets/readable_width.dart';

/// The "You" tab (S10): the account card, the week's listening time (opens
/// Statistics) and the App group (Settings, About). History, Downloads,
/// Bookmarks and Statistics are on Home; OPML is in Settings. No amber.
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
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ReadableInset(
          builder: (context, inset) => ListView(
            padding: inset.add(const EdgeInsets.only(bottom: BhcSpacing.xl)),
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
              if (ref.watch(platformServicesProvider).supportLink)
                const _SupportCard(),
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
                  fontFamily: BhcTypography.of(context).display,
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
                child: Wrap(
                  children: [
                    TextButton(
                      onPressed: sync.syncing
                          ? null
                          : () => unawaited(
                              ref.read(syncControllerProvider).syncNow(),
                            ),
                      child: Text(l10n.accountSyncNow),
                    ),
                    if (sync.block != null &&
                        sync.failure == SyncFailureKind.network)
                      const BlockWhyButton(),
                  ],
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
        shape: BhcShapes.of(context).border(BhcShapes.of(context).card),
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
                      fontFamily: BhcTypography.of(context).display,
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

/// The support card (Windows and Linux only, donations S5 and S6): outlined,
/// no fill and no amber; support wording, never a purchase. The button opens
/// the Ko-fi page; on a narrow width it wraps under the text.
class _SupportCard extends ConsumerWidget {
  const _SupportCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final shapes = BhcShapes.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.md,
        BhcSpacing.edge,
        BhcSpacing.md,
      ),
      child: DecoratedBox(
        key: const ValueKey('you-support-card'),
        decoration: ShapeDecoration(
          shape: shapes.border(
            shapes.card,
            side: BorderSide(color: colors.hairline),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(BhcSpacing.lg),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.favorite_border, color: colors.text),
              const SizedBox(width: BhcSpacing.md),
              Expanded(
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: BhcSpacing.lg,
                  runSpacing: BhcSpacing.md,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.youSupportTitle,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontFamily: BhcTypography.of(context).display,
                              fontWeight: BhcType.medium,
                              color: colors.text,
                            ),
                          ),
                          const SizedBox(height: BhcSpacing.xs),
                          Text(
                            l10n.youSupportBody,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => unawaited(
                        ref.read(externalLinkOpenerProvider).open(supportUrl),
                      ),
                      icon: const Icon(Icons.open_in_new),
                      label: Text(l10n.youSupportButton),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
