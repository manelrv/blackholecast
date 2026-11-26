import 'package:blackholecast/domain/external_link_opener.dart';

/// [ExternalLinkOpener] that records what it was asked to open.
class FakeExternalLinkOpener implements ExternalLinkOpener {
  FakeExternalLinkOpener({this.succeeds = true});

  /// What [open] answers.
  bool succeeds;
  final opened = <String>[];

  @override
  Future<bool> open(String url) async {
    opened.add(url);
    return succeeds;
  }
}
