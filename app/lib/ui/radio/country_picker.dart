import 'package:material_ui/material_ui.dart';

import '../../domain/library_view.dart' show foldForSearch;
import '../../l10n/generated/app_localizations.dart';
import '../widgets/filled_search_field.dart';
import 'country_names.dart';

/// Asks for the country of the radio shelves: a sheet with a search field and
/// the countries by name in the app language, [current] marked. Returns the
/// chosen code; null when it is dismissed.
Future<String?> showRadioCountryPicker(
  BuildContext context, {
  required String current,
}) => showModalBottomSheet<String>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (context) => _CountrySheet(current: current),
);

class _CountrySheet extends StatefulWidget {
  const _CountrySheet({required this.current});

  final String current;

  @override
  State<_CountrySheet> createState() => _CountrySheetState();
}

class _CountrySheetState extends State<_CountrySheet> {
  final _controller = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final language = Localizations.localeOf(context).languageCode;
    final codes = {...radioCountryCodes, widget.current};
    final named = [
      for (final code in codes)
        (code: code, name: radioCountryName(code, language)),
    ]..sort((a, b) => foldForSearch(a.name).compareTo(foldForSearch(b.name)));
    final query = foldForSearch(_query.trim());
    final shown = [
      for (final c in named)
        if (query.isEmpty ||
            foldForSearch(c.name).contains(query) ||
            c.code.toLowerCase() == query)
          c,
    ];
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.8,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              l10n.radioCountryTitle,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: FilledSearchField(
              fieldKey: const ValueKey('radio-country-search'),
              controller: _controller,
              hint: l10n.radioCountrySearchHint,
              onChanged: (value) => setState(() => _query = value),
            ),
          ),
          Expanded(
            child: shown.isEmpty
                ? Center(child: Text(l10n.radioCountryNone))
                : ListView.builder(
                    itemCount: shown.length,
                    itemBuilder: (context, i) {
                      final c = shown[i];
                      return ListTile(
                        key: ValueKey('radio-country-${c.code}'),
                        title: Text(c.name),
                        trailing: c.code == widget.current
                            ? const Icon(Icons.check)
                            : null,
                        onTap: () => Navigator.of(context).pop(c.code),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
