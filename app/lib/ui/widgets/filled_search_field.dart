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
    this.onClearPressed,
    this.onSubmitted,
    this.fieldKey,
    this.clearKey,
    this.clearTooltip,
    this.autofocus = false,
    this.focusNode,
    this.enabled = true,
    this.keyboardType,
    this.textCapitalization = TextCapitalization.none,
    this.errorText,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;

  /// Called after the clear button emptied the field.
  final VoidCallback? onClear;

  /// Replaces the default clear action (empty the field, `onChanged('')`,
  /// `onClear`) for a screen that resets more than the text.
  final VoidCallback? onClearPressed;

  /// Called when the keyboard's Search key is pressed.
  final ValueChanged<String>? onSubmitted;

  /// Key of the inner [TextField] (the one tests type into).
  final Key? fieldKey;

  /// Key of the clear button.
  final Key? clearKey;

  /// Tooltip and label of the clear button; the platform's default when null.
  final String? clearTooltip;

  final bool autofocus;

  /// Lets the owner focus the field (the Search shortcut).
  final FocusNode? focusNode;

  /// A disabled field also disables its clear button.
  final bool enabled;

  final TextInputType? keyboardType;
  final TextCapitalization textCapitalization;

  /// Shown under the field (same border: none).
  final String? errorText;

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
        key: fieldKey,
        controller: controller,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        autofocus: autofocus,
        focusNode: focusNode,
        enabled: enabled,
        keyboardType: keyboardType,
        textCapitalization: textCapitalization,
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
                  key: clearKey,
                  icon: const Icon(Icons.close),
                  tooltip:
                      clearTooltip ??
                      MaterialLocalizations.of(context).deleteButtonTooltip,
                  onPressed: !enabled
                      ? null
                      : onClearPressed ??
                            () {
                              controller.clear();
                              onChanged('');
                              onClear?.call();
                            },
                ),
          errorText: errorText,
          border: border,
          enabledBorder: border,
          focusedBorder: border,
          disabledBorder: border,
          errorBorder: border,
          focusedErrorBorder: border,
        ),
      ),
    );
  }
}
