import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/smart_list.dart';
import '../theme/bhc_tokens.dart';

/// A words input: the words as chips (delete to remove), and a field that
/// adds the typed word when submitted. A word is kept as typed, trimmed; a
/// repeat is ignored.
class SmartListWordsField extends StatefulWidget {
  const SmartListWordsField({
    super.key,
    required this.inputKey,
    required this.label,
    required this.hint,
    required this.words,
    required this.onChanged,
  });

  final Key inputKey;
  final String label;
  final String hint;
  final List<String> words;
  final ValueChanged<List<String>> onChanged;

  @override
  State<SmartListWordsField> createState() => _SmartListWordsFieldState();
}

class _SmartListWordsFieldState extends State<SmartListWordsField> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _add(String text) {
    final word = text.trim();
    _controller.clear();
    if (word.isEmpty || widget.words.contains(word)) return;
    widget.onChanged([...widget.words, word]);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (widget.words.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: BhcSpacing.sm),
          child: Wrap(
            spacing: BhcSpacing.sm,
            children: [
              for (final w in widget.words)
                InputChip(
                  label: Text(w),
                  deleteIcon: const Icon(Icons.close, size: 16),
                  onDeleted: () => widget.onChanged([
                    for (final o in widget.words)
                      if (o != w) o,
                  ]),
                ),
            ],
          ),
        ),
      TextField(
        key: widget.inputKey,
        controller: _controller,
        textInputAction: TextInputAction.done,
        inputFormatters: [
          LengthLimitingTextInputFormatter(maxSmartListWordLength),
        ],
        decoration: InputDecoration(
          labelText: widget.label,
          hintText: widget.hint,
        ),
        onSubmitted: _add,
      ),
    ],
  );
}
