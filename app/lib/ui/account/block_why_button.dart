import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/block_status.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';

/// "Why?" next to the block notice: opens the page that explains the block,
/// in the language of the app, in the browser.
class BlockWhyButton extends ConsumerWidget {
  const BlockWhyButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final url = blockInfoUrl(Localizations.localeOf(context).languageCode);
    return TextButton(
      onPressed: () =>
          unawaited(ref.read(externalLinkOpenerProvider).open(url)),
      child: Text(l10n.accountBlockedWhy),
    );
  }
}
