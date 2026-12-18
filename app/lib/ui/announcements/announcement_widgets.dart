import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/announcements.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/announcements.dart';
import '../../state/providers.dart';
import '../theme/bhc_shapes.dart';
import '../theme/bhc_tokens.dart';

IconData _iconOf(AnnouncementKind kind) => switch (kind) {
  AnnouncementKind.maintenance => Icons.build_outlined,
  AnnouncementKind.outage => Icons.error_outline,
  AnnouncementKind.feature => Icons.auto_awesome,
  AnnouncementKind.update => Icons.system_update,
  AnnouncementKind.info => Icons.info_outline,
};

/// What announcements show at the device's clock now (S3, S6).
({List<AppAnnouncement> cards, List<AppAnnouncement> banners}) _shown(
  WidgetRef ref,
) {
  try {
    final state = ref.watch(announcementsControllerProvider);
    final now = ref.watch(homeClockProvider)();
    return (cards: state.cardsAt(now), banners: state.criticalAt(now));
  } on Object {
    // Whatever goes wrong in here is "nothing to show", never a broken
    // screen (S6).
    return (cards: const [], banners: const []);
  }
}

void _openLink(WidgetRef ref, String link) =>
    unawaited(ref.read(externalLinkOpenerProvider).open(link));

/// The cards at the top of Home: one per current announcement that is not
/// critical and not closed (S3). Nothing when there is none.
class AnnouncementCards extends ConsumerWidget {
  const AnnouncementCards({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cards = _shown(ref).cards;
    if (cards.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.md,
        BhcSpacing.edge,
        0,
      ),
      child: Column(
        children: [
          for (final a in cards)
            Padding(
              key: ValueKey('announcement-card-${a.id}'),
              padding: const EdgeInsets.only(bottom: BhcSpacing.md),
              child: Semantics(
                container: true,
                label: l10n.announcementSemantics(a.title),
                child: Material(
                  color: theme.colorScheme.surfaceContainerHigh,
                  shape: BhcShapes.of(context)
                      .border(BhcShapes.of(context).card),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      BhcSpacing.lg,
                      BhcSpacing.md,
                      BhcSpacing.xs,
                      BhcSpacing.md,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Icon(
                            _iconOf(a.kind),
                            color: a.kind == AnnouncementKind.outage
                                ? theme.colorScheme.error
                                : theme.colorScheme.primary,
                          ),
                        ),
                        const SizedBox(width: BhcSpacing.md),
                        Expanded(
                          child: _Text(
                            announcement: a,
                            moreLabel: l10n.announcementMoreInfo,
                            onMore: (link) => _openLink(ref, link),
                          ),
                        ),
                        IconButton(
                          key: ValueKey('announcement-close-${a.id}'),
                          tooltip: l10n.announcementDismiss,
                          icon: const Icon(Icons.close),
                          onPressed: () => unawaited(
                            ref
                                .read(announcementsControllerProvider.notifier)
                                .dismiss(a.id),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Text extends StatelessWidget {
  const _Text({
    required this.announcement,
    required this.moreLabel,
    required this.onMore,
    this.color,
  });

  final AppAnnouncement announcement;
  final String moreLabel;
  final void Function(String link) onMore;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final link = announcement.link;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          announcement.title,
          style: theme.textTheme.titleSmall?.copyWith(color: color),
        ),
        const SizedBox(height: BhcSpacing.xs),
        Text(
          announcement.body,
          style: theme.textTheme.bodyMedium?.copyWith(color: color),
        ),
        if (link != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              key: ValueKey('announcement-more-${announcement.id}'),
              style: color == null
                  ? null
                  : TextButton.styleFrom(foregroundColor: color),
              onPressed: () => onMore(link),
              child: Text(moreLabel),
            ),
          ),
      ],
    );
  }
}

/// Puts the banners of critical announcements above [child], across the app
/// (S3): not closable, shown while the server returns them (or the device copy
/// is in its window). Without any, [child] is laid out as before.
class AnnouncementBannerFrame extends ConsumerWidget {
  const AnnouncementBannerFrame({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final banners = _shown(ref).banners;
    // Without a banner the child is mounted as it always was, so the tabs'
    // widget and semantics trees do not change (S6).
    if (banners.isEmpty) return child;
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, box) => Column(
        children: [
          // At most a third of the height this frame gets (the shell body, so
          // smaller with the keyboard open), scrolling inside: a long notice
          // never takes the tab from the user.
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: box.maxHeight / 3),
            child: Material(
              color: scheme.errorContainer,
              child: SingleChildScrollView(
                child: SafeArea(
                  bottom: false,
                  child: Column(
                    children: [
                      for (final a in banners)
                        Semantics(
                          container: true,
                          label: l10n.announcementCriticalSemantics(a.title),
                          child: Padding(
                            key: ValueKey('announcement-banner-${a.id}'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: BhcSpacing.edge,
                              vertical: BhcSpacing.sm,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Icon(
                                    _iconOf(a.kind),
                                    color: scheme.onErrorContainer,
                                  ),
                                ),
                                const SizedBox(width: BhcSpacing.md),
                                Expanded(
                                  child: _Text(
                                    announcement: a,
                                    moreLabel: l10n.announcementMoreInfo,
                                    onMore: (link) => _openLink(ref, link),
                                    color: scheme.onErrorContainer,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // The banner took the status bar: the screens below need no top
          // padding of their own.
          // A semantics container of its own: the routes inside block the nodes
          // painted before them in their parent, which would hide the banner
          // from screen readers.
          Expanded(
            child: Semantics(
              container: true,
              explicitChildNodes: true,
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: child,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
