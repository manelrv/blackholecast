import 'package:url_launcher/url_launcher_string.dart';

import '../domain/mail_link_opener.dart';

/// [MailLinkOpener] on `url_launcher`: only `mailto:` links, handed to the
/// platform untouched. No `canLaunchUrl` check (it needs `<queries>` entries
/// on Android 11+); `launchUrlString` returns false when no app handles it.
class UrlLauncherMailOpener implements MailLinkOpener {
  const UrlLauncherMailOpener();

  @override
  Future<bool> open(String mailto) async {
    if (!mailto.startsWith('mailto:')) return false;
    try {
      return await launchUrlString(
        mailto,
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      return false;
    }
  }
}
