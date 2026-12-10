import 'dart:ui';

import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/opml_feed.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/opml_import_controller.dart';
import 'package:blackholecast/ui/widgets/feed_error_message.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'opml_import_controller_test.dart' show ScriptedRepository;

void main() {
  test(
    'real 404/410 classification feeds the three localized messages',
    () async {
      final fetcher = FeedFetcher(
        userAgent: 'test',
        client: MockClient(
          (r) async => http.Response('', int.parse(r.url.pathSegments.single)),
        ),
      );
      final repository = ScriptedRepository();
      final feeds = <OpmlFeed>[];
      for (final status in [404, 410, 429, 503]) {
        final url = Uri.parse('https://example.com/$status');
        feeds.add(OpmlFeed(feedUrl: url, title: '$status'));
        try {
          await fetcher.fetch(url);
          fail('Expected error $status');
        } on FeedFetchException catch (error) {
          expect(error.statusCode, status);
          repository.failures[url] = error;
          if (status == 404 || status == 410) {
            expect(error.kind, FeedFetchErrorKind.notFound);
            for (final (locale, text) in [
              ('en', 'This podcast no longer exists on its server.'),
              ('es', 'Este podcast ya no existe en su servidor.'),
              ('ca', 'Aquest podcast ja no existeix al seu servidor.'),
            ]) {
              expect(
                feedErrorMessage(
                  lookupAppLocalizations(Locale(locale)),
                  error.kind,
                ),
                text,
              );
            }
          }
        }
      }
      final controller = OpmlImportController(
        repository: repository,
        feeds: feeds,
        subscribed: const {},
        concurrency: 1,
      );
      addTearDown(controller.dispose);
      await controller.start();
      repository.calls.clear();
      await controller.retryFailed();
      expect(repository.calls, feeds.skip(2).map((f) => f.feedUrl));
    },
  );
}
