import 'package:material_ui/material_ui.dart';

import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';

/// The filled search field of the Search tab (S7), for in-screen filtering:
/// rounded (`card` radius), `surfaceContainerHigh` fill, no border, a search
/// icon and a clear button once it has text.
class FilledSearchField extends StatelessWidget {
  const FilledSearchField({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
    this.onClear,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;

  /// Called after the clear button emptied the field.
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(BhcRadius.card),
      borderSide: BorderSide.none,
    );
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => TextField(
        controller: controller,
        onChanged: onChanged,
        autocorrect: false,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          filled: true,
          fillColor: Theme.of(context).colorScheme.surfaceContainerHigh,
          hintText: hint,
          hintStyle: TextStyle(color: colors.muted),
          prefixIcon: const Icon(Icons.search),
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: MaterialLocalizations.of(context)
                      .deleteButtonTooltip,
                  onPressed: () {
                    controller.clear();
                    onChanged('');
                    onClear?.call();
                  },
                ),
          border: border,
          enabledBorder: border,
          focusedBorder: border,
          disabledBorder: border,
        ),
      ),
    );
  }
}
