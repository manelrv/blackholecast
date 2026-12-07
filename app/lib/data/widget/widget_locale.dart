/// The language of the widget's words: the app's, which follows the device.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';

/// The strings for the first of [locales] the app supports (English when
/// none is), the way the app itself resolves its language.
AppLocalizations widgetLocalizationsFor(List<Locale>? locales) {
  final locale = basicLocaleListResolution(
    locales,
    AppLocalizations.supportedLocales,
  );
  return lookupAppLocalizations(locale);
}

/// The strings now and again after every change of the device languages.
Stream<AppLocalizations> deviceWidgetLabels() {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  late final _LocaleObserver observer;
  final controller = StreamController<AppLocalizations>.broadcast(
    onCancel: () => binding.removeObserver(observer),
  );
  observer = _LocaleObserver(
    () => controller.add(
      widgetLocalizationsFor(binding.platformDispatcher.locales),
    ),
  );
  binding.addObserver(observer);
  return _startingWith(
    widgetLocalizationsFor(binding.platformDispatcher.locales),
    controller.stream,
  );
}

Stream<T> _startingWith<T>(T first, Stream<T> rest) async* {
  yield first;
  yield* rest;
}

class _LocaleObserver with WidgetsBindingObserver {
  _LocaleObserver(this._changed);

  final void Function() _changed;

  @override
  void didChangeLocales(List<Locale>? locales) => _changed();
}
