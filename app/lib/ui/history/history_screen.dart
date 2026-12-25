import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/readable_width.dart';
import '../widgets/screen_header.dart';
import 'history_content.dart';

/// The listening history screen (S2, S3, S8): a back arrow and the title, then
/// [HistoryContent] (also the Library's Historial section, I25).
class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key, this.clock = DateTime.now});

  /// The current time, for the Today and Yesterday headers.
  final DateTime Function() clock;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ReadableInset(
          builder: (context, inset) => CustomScrollView(
            slivers: [
              SliverPadding(
                padding: inset.add(
                  const EdgeInsets.only(bottom: BhcSpacing.xl),
                ),
                sliver: HistoryContent(
                  clock: clock,
                  header: (context, actions) => ScreenHeader(
                    title: l10n.historyTitle,
                    titleKey: const ValueKey('history-title'),
                    actions: actions,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
