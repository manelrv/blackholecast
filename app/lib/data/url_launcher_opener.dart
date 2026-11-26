import 'package:url_launcher/url_launcher_string.dart';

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
  Future<bool> open(String url) async {
    final parsed = Uri.tryParse(url);
    if (parsed == null ||
        !(parsed.isScheme('http') || parsed.isScheme('https')) ||
        parsed.host.isEmpty) {
      return false;
    }
    try {
      // The string goes to the platform untouched (launchUrl would re-spell
      // it through a Uri).
      return await launchUrlString(url, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }
}
