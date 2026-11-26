import 'package:blackholecast/data/url_launcher_opener.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

class _FakeLauncher extends Fake
    with MockPlatformInterfaceMixin
    implements UrlLauncherPlatform {
  final launched = <(String, LaunchOptions)>[];
  var result = true;
  Object? error;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched.add((url, options));
    final e = error;
    if (e != null) throw e;
    return result;
  }
}

void main() {
  late _FakeLauncher platform;
  const opener = UrlLauncherOpener();

  setUp(() {
    platform = _FakeLauncher();
    UrlLauncherPlatform.instance = platform;
  });

  test('opens an https address in the external browser, as given', () async {
    const url = 'https://example.com/donate?ref=feed#top';
    expect(await opener.open(url), isTrue);
    expect(platform.launched, hasLength(1));
    expect(platform.launched.single.$1, url);
    expect(
      platform.launched.single.$2.mode,
      PreferredLaunchMode.externalApplication,
    );
  });

  test('http is allowed too', () async {
    expect(await opener.open('http://example.com/d'), isTrue);
  });

  test('other schemes and hostless addresses are refused untouched', () async {
    for (final s in [
      'mailto:a@b.c',
      'javascript:alert(1)',
      'file:///etc/hosts',
      'ftp://example.com/x',
      'https:///nohost',
    ]) {
      expect(await opener.open(s), isFalse, reason: s);
    }
    expect(platform.launched, isEmpty);
  });

  test('a launcher that says no, or throws, answers false', () async {
    const url = 'https://example.com/';
    platform.result = false;
    expect(await opener.open(url), isFalse);
    platform
      ..result = true
      ..error = StateError('no browser');
    expect(await opener.open(url), isFalse);
  });

  test('hands the platform the exact string, not a re-spelled Uri', () async {
    const url = 'https://creator.test/donate?next=%2fmember&sig=AbC123';
    expect(await opener.open(url), isTrue);
    expect(platform.launched.single.$1, url);
  });
}
