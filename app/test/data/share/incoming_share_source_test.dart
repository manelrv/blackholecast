import 'package:blackholecast/data/share/incoming_share_source.dart';
import 'package:blackholecast/domain/share_link.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('blackholecast/share_open');

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late List<String> pending;
  late int takeCalls;

  setUp(() {
    pending = [];
    takeCalls = 0;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      if (call.method == 'takePending') {
        takeCalls++;
        final out = List<String>.of(pending);
        pending.clear();
        return out;
      }
      return null;
    });
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
  });

  Future<void> nativeOpen(Object? url) =>
      binding.defaultBinaryMessenger.handlePlatformMessage(
        _channel.name,
        const StandardMethodCodec().encodeMethodCall(MethodCall('open', url)),
        (_) {},
      );

  test('an open call while running delivers the link', () async {
    final got = <ShareLink>[];
    MethodChannelIncomingShareSource().listen(got.add);
    await nativeOpen('https://share.blackholecast.com/k3m9x2abq?t=60');
    expect(got, [const ShareLink('k3m9x2abq', startAt: Duration(seconds: 60))]);
  });

  test('links that arrived before Dart listened come once, in order, '
      'then the later ones follow', () async {
    pending = [
      'https://share.blackholecast.com/aaaaaaaa1',
      'blackholecast://share/bbbbbbbb2',
    ];
    final got = <ShareLink>[];
    MethodChannelIncomingShareSource().listen(got.add);
    await Future<void>.delayed(Duration.zero);
    expect([for (final l in got) l.code], ['aaaaaaaa1', 'bbbbbbbb2']);
    expect(takeCalls, 1);
    await nativeOpen('https://share.blackholecast.com/cccccccc3');
    expect(
      [for (final l in got) l.code],
      ['aaaaaaaa1', 'bbbbbbbb2', 'cccccccc3'],
    );
    expect(pending, isEmpty);
  });

  test('payloads that are not one of our links are ignored', () async {
    pending = ['https://evil.example/k3m9x2abq'];
    final got = <ShareLink>[];
    MethodChannelIncomingShareSource().listen(got.add);
    await Future<void>.delayed(Duration.zero);
    await nativeOpen(42);
    await nativeOpen(null);
    await nativeOpen('blackholecast://player');
    expect(got, isEmpty);
  });

  test('no native side is not an error', () async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    final got = <ShareLink>[];
    MethodChannelIncomingShareSource().listen(got.add);
    await Future<void>.delayed(Duration.zero);
    expect(got, isEmpty);
  });
}
