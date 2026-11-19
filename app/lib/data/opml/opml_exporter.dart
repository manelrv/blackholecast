/// OPML writer (S5): the active subscriptions as an OPML 2.0 file.
///
/// Pure Dart. The file contains the feed URLs as stored, so private feeds
/// keep their tokens (the UI warns about it).
library;

import 'package:xml/xml.dart';

import '../../domain/podcast.dart';

/// OPML 2.0 for [podcasts], sorted by title (case-insensitive), created at
/// [now]. One `type="rss"` outline per podcast; `htmlUrl` only when the
/// podcast has a website.
String buildOpml(Iterable<Podcast> podcasts, {required DateTime now}) {
  final sorted = podcasts.toList()
    ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  final builder = XmlBuilder();
  builder.declaration(encoding: 'UTF-8');
  builder.element(
    'opml',
    attributes: {'version': '2.0'},
    nest: () {
      builder.element(
        'head',
        nest: () {
          builder.element('title', nest: 'BlackholeCast subscriptions');
          builder.element('dateCreated', nest: _rfc822(now));
        },
      );
      builder.element(
        'body',
        nest: () {
          for (final podcast in sorted) {
            final title = _clean(podcast.title);
            builder.element(
              'outline',
              attributes: {
                'type': 'rss',
                'text': title,
                'title': title,
                'xmlUrl': podcast.feedUrl.toString(),
                if (podcast.link != null) 'htmlUrl': podcast.link.toString(),
              },
            );
          }
        },
      );
    },
  );
  return '${builder.buildDocument().toXmlString(pretty: true, indent: '  ')}\n';
}

/// `blackholecast-subscriptions-YYYY-MM-DD.opml`, dated by [date] as given.
String opmlFileName(DateTime date) {
  String two(int n) => n.toString().padLeft(2, '0');
  return 'blackholecast-subscriptions-${date.year.toString().padLeft(4, '0')}'
      '-${two(date.month)}-${two(date.day)}.opml';
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _rfc822(DateTime time) {
  final utc = time.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${_weekdays[utc.weekday - 1]}, ${two(utc.day)} '
      '${_months[utc.month - 1]} ${utc.year.toString().padLeft(4, '0')} '
      '${two(utc.hour)}:${two(utc.minute)}:${two(utc.second)} GMT';
}

/// Drops characters XML 1.0 cannot carry.
String _clean(String text) => text.replaceAll(
  RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F\uFFFE\uFFFF]'),
  '',
);
