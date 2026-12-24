import 'dart:async' show unawaited;
import 'dart:ui' show Locale;

import 'package:audio_service/audio_service.dart' as audio;
import 'package:intl/date_symbol_data_local.dart' show initializeDateFormatting;

import '../../domain/browse_tree.dart';
import '../../l10n/generated/app_localizations.dart';

/// `MediaConstants.PLAYBACK_STATUS` of androidx.media (the extra
/// `android.media.extra.PLAYBACK_STATUS`): 0 not played, 1 partially played,
/// 2 completed. Android Auto draws a tick or a progress mark from it.
const playbackStatusExtra = 'android.media.extra.PLAYBACK_STATUS';

/// `DESCRIPTION_EXTRAS_KEY_COMPLETION_PERCENTAGE`: 0.0 to 1.0, the progress
/// bar under a partially played item.
const completionPercentageExtra =
    'androidx.media.MediaItem.Extras.COMPLETION_PERCENTAGE';

/// Root hints for Android Auto (`androidBrowsableRootExtras`): content style
/// is supported and both nodes and episodes are shown as lists, and the
/// search button is offered. The root's four children show as tabs.
const browseRootExtras = <String, dynamic>{
  'android.media.browse.CONTENT_STYLE_SUPPORTED': true,
  'android.media.browse.CONTENT_STYLE_BROWSABLE_HINT': 1,
  'android.media.browse.CONTENT_STYLE_PLAYABLE_HINT': 1,
  'android.media.browse.SEARCH_SUPPORTED': true,
};

/// The system media item of [item]. A node is browsable, an episode or a
/// station playable (an episode with its completion status). The art is the
/// http(s) URL the car loads
/// itself: audio_service hands an `artUri` of a browse item to Android
/// unchanged, and offers no content provider for `file://` art (only the
/// notification of the item that plays caches art to a file).
///
/// With [dateSubtitle] (the Android Auto browse rows) an episode's row
/// subtitle is its release date, when it has one, instead of the podcast name
/// (I53). The album line and [BrowseItem.subtitle] (CarPlay) keep the podcast;
/// the session queue does not ask for it.
audio.MediaItem browseMediaItem(BrowseItem item, {bool dateSubtitle = false}) =>
    audio.MediaItem(
      id: item.id,
      title: item.title,
      // Android Auto reads a row's subtitle from the artist line when there is
      // no display title (`MediaMetadataCompat.getDescription`), so a station
      // ("En directo" or the stream's title) puts it there; a node's
      // `displaySubtitle` is not shown by it, and stays as it is.
      artist:
          (dateSubtitle ? item.dateLabel : null) ??
          item.podcastTitle ??
          (item.playable ? item.subtitle : null),
      album: item.podcastTitle,
      displaySubtitle: item.subtitle,
      artUri: item.artUri,
      duration: item.duration,
      playable: item.playable,
      extras: {
        ?(item.playbackStatus == null ? null : playbackStatusExtra):
            item.playbackStatus,
        ?(item.completion == null ? null : completionPercentageExtra):
            item.completion,
      },
    );

/// The language code of [locale] the app has a translation for (`en` for any
/// other): the car's texts and the language the featured stations rank first.
String browseLanguage(Locale locale) =>
    AppLocalizations.supportedLocales.any(
      (l) => l.languageCode == locale.languageCode,
    )
    ? locale.languageCode
    : 'en';

/// The tree's texts in the language of [locale] (English for a language the
/// app has no translation for).
BrowseStrings browseStringsFor(Locale locale) {
  final language = browseLanguage(locale);
  final l10n = lookupAppLocalizations(Locale(language));
  // The car can start the app with no screen, so nothing has loaded the date
  // symbols the way the UI's localizations delegates do: load them (local
  // data, synchronous) before the first date is written.
  var datesReady = false;
  String episodeDate(DateTime date) {
    if (!datesReady) {
      unawaited(initializeDateFormatting(language));
      datesReady = true;
    }
    return l10n.episodeDate(date);
  }

  return BrowseStrings(
    upNext: l10n.queueTitle,
    continueListening: l10n.continueListeningTitle,
    library: l10n.libraryTitle,
    lists: l10n.smartListsHeader,
    episodeCount: l10n.episodeCount,
    live: l10n.playerLive,
    stations: l10n.carStationsSection,
    featured: l10n.radioFeaturedHeader,
    episodeDate: episodeDate,
    emptyTitles: {
      BrowseTab.upNext: l10n.queueEmpty,
      BrowseTab.continueListening: l10n.podcastEmptyInProgress,
      BrowseTab.library: l10n.homeEmptyLibrary,
      BrowseTab.lists: l10n.carListsEmpty,
    },
  );
}
