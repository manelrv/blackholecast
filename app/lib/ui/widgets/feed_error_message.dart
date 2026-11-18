import '../../data/feed/feed_fetcher.dart';
import '../../l10n/generated/app_localizations.dart';

/// Localized text for a failed feed download.
String feedErrorMessage(AppLocalizations l10n, FeedFetchErrorKind kind) =>
    switch (kind) {
      FeedFetchErrorKind.invalidUrl => l10n.feedErrorInvalidUrl,
      FeedFetchErrorKind.network => l10n.feedErrorNetwork,
      FeedFetchErrorKind.timeout => l10n.feedErrorTimeout,
      FeedFetchErrorKind.unauthorized => l10n.feedErrorUnauthorized,
      FeedFetchErrorKind.notFound => l10n.feedErrorNotFound,
      FeedFetchErrorKind.httpStatus => l10n.feedErrorHttpStatus,
      FeedFetchErrorKind.tooManyRedirects => l10n.feedErrorTooManyRedirects,
      FeedFetchErrorKind.tooLarge => l10n.feedErrorTooLarge,
      FeedFetchErrorKind.notAFeed => l10n.feedErrorNotAFeed,
    };
