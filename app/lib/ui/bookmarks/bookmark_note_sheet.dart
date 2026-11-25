import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/bookmark.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_tokens.dart';

/// Opens the note editor of [bookmark]. The note is optional: saving an empty
/// field clears it.
Future<void> showBookmarkNoteSheet(BuildContext context, Bookmark bookmark) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => BookmarkNoteSheet(bookmark: bookmark),
    );

/// Refuses an edit that would leave more than [maxBookmarkNoteLength]
/// characters (runes, as the server counts them).
class _MaxRunes extends TextInputFormatter {
  const _MaxRunes();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) => newValue.text.runes.length > maxBookmarkNoteLength ? oldValue : newValue;
}

/// A small editor for the note of one bookmark. The field refuses control
/// characters other than line feed and tab and more than 1000 characters, so
/// what it saves is what the server accepts.
class BookmarkNoteSheet extends ConsumerStatefulWidget {
  const BookmarkNoteSheet({super.key, required this.bookmark});

  final Bookmark bookmark;

  @override
  ConsumerState<BookmarkNoteSheet> createState() => _BookmarkNoteSheetState();
}

class _BookmarkNoteSheetState extends ConsumerState<BookmarkNoteSheet> {
  late final _controller = TextEditingController(text: widget.bookmark.note);
  bool _failed = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final navigator = Navigator.of(context);
    try {
      await ref
          .read(bookmarkRepositoryProvider)
          .setNote(widget.bookmark.id, _controller.text);
    } on InvalidBookmarkException {
      if (mounted) setState(() => _failed = true);
      return;
    }
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        0,
        BhcSpacing.edge,
        BhcSpacing.lg + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.bookmarkNoteTitle,
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: BhcSpacing.md),
          TextField(
            key: const ValueKey('bookmark-note-field'),
            controller: _controller,
            autofocus: true,
            minLines: 2,
            maxLines: 6,
            keyboardType: TextInputType.multiline,
            textCapitalization: TextCapitalization.sentences,
            inputFormatters: [
              FilteringTextInputFormatter.deny(
                RegExp(
                  r'[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f-\u009f]',
                ),
              ),
              const _MaxRunes(),
            ],
            decoration: InputDecoration(
              hintText: l10n.bookmarkNoteHint,
              errorText: _failed ? l10n.bookmarkCouldNotSave : null,
            ),
          ),
          const SizedBox(height: BhcSpacing.md),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: FilledButton(
              key: const ValueKey('bookmark-note-save'),
              onPressed: _save,
              child: Text(l10n.bookmarkNoteSave),
            ),
          ),
        ],
      ),
    );
  }
}
