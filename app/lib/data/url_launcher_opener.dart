import 'package:url_launcher/url_launcher.dart';

import '../domain/external_link_opener.dart';

/// [ExternalLinkOpener] on `url_launcher`: only http and https addresses,
/// opened in the system browser (`LaunchMode.externalApplication`) exactly as
/// given. Anything else, or a platform failure, is a `false` answer.
///
/// No `canLaunchUrl` check: it needs `<queries>` entries on Android 11+, and
/// `launchUrl` itself reports a missing browser by returning false.
class UrlLauncherOpener implements ExternalLinkOpener {
  const UrlLauncherOpener();

  @override
  Future<bool> open(Uri url) async {
    if (!(url.isScheme('http') || url.isScheme('https')) || url.host.isEmpty) {
      return false;
    }
    try {
      return await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }
}
