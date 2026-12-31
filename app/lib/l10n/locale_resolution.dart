/// How the app picks its language from the device's: one rule for every place
/// that needs it.
library;

import 'dart:ui' show Locale;

import 'generated/app_localizations.dart';

/// The supported locale for the first of [locales] whose language the app has
/// a translation for; English when none is, or when [locales] is null or
/// empty. (Flutter's default falls back to the first supported locale, which
/// is Catalan.)
Locale resolveAppLocale(
  List<Locale>? locales,
  Iterable<Locale> supportedLocales,
) {
  for (final wanted in locales ?? const <Locale>[]) {
    for (final supported in supportedLocales) {
      if (supported.languageCode == wanted.languageCode) return supported;
    }
  }
  return const Locale('en');
}

/// The app's languages, for callers that have no `MaterialApp`.
Locale resolveSupportedAppLocale(List<Locale>? locales) =>
    resolveAppLocale(locales, AppLocalizations.supportedLocales);
