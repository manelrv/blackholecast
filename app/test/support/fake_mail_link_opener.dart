import 'package:blackholecast/domain/mail_link_opener.dart';

/// [MailLinkOpener] that records what it was asked to open.
class FakeMailLinkOpener implements MailLinkOpener {
  FakeMailLinkOpener({this.succeeds = true});

  /// What [open] answers.
  bool succeeds;
  final opened = <String>[];

  @override
  Future<bool> open(String mailto) async {
    opened.add(mailto);
    return succeeds;
  }
}
