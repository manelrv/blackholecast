import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/bookmark.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../podcast/podcast_screen.dart' show formatDuration;
import 'bookmark_note_sheet.dart';

/// Saves a bookmark at the current position right away (the full player and
/// the player-only view share it); the snack bar offers a note, which can
/// also be added later.
Future<void> saveBookmarkNow(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  // The root navigator outlives the calling screen: the action still works
  // after the player was closed.
  final sheetContext = Navigator.of(context, rootNavigator: true).context;
  final Bookmark? saved;
  try {
    saved = await ref.read(bookmarkNowProvider)();
  } on InvalidBookmarkException {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(l10n.bookmarkCouldNotSave)));
    return;
  }
  if (saved == null) return;
  final bookmark = saved;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(l10n.bookmarkSaved(formatDuration(bookmark.position))),
        action: SnackBarAction(
          label: l10n.bookmarkAddNote,
          onPressed: () {
            if (sheetContext.mounted) {
              unawaited(showBookmarkNoteSheet(sheetContext, bookmark));
            }
          },
        ),
      ),
    );
}
