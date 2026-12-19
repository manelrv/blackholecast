import 'package:blackholecast/data/local_files/method_channel_watched_folder.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/watched_folder.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('blackholecast/watched_folder');

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late List<MethodCall> calls;
  late Object? Function(MethodCall call) answer;

  setUp(() {
    calls = [];
    answer = (_) => null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      calls.add(call);
      return answer(call);
    });
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
  });

  final platform = MethodChannelWatchedFolder();

  test('pick returns the folder the user chose', () async {
    answer = (_) => {'uri': 'content://tree/Music', 'name': 'Music'};
    final folder = await platform.pick();
    expect(
      folder,
      const WatchedFolder(uri: 'content://tree/Music', name: 'Music'),
    );
    expect(calls.single.method, 'pick');
  });

  test('pick returns null when the user cancels', () async {
    expect(await platform.pick(), isNull);
  });

  test('pick refuses an answer that is not a content tree URI', () async {
    for (final bad in [
      {'uri': 'file:///sdcard/Music', 'name': 'Music'},
      {'uri': 'https://example.com/x', 'name': 'x'},
      {'uri': '', 'name': 'x'},
      {'name': 'x'},
      'text',
    ]) {
      answer = (_) => bad;
      await expectLater(
        platform.pick(),
        throwsA(
          isA<WatchedFolderException>().having(
            (e) => e.problem,
            'problem',
            WatchedFolderProblem.pickFailed,
          ),
        ),
        reason: '$bad',
      );
    }
  });

  test('pick maps a platform error to pickFailed', () async {
    answer = (_) => throw PlatformException(code: 'pick_failed');
    await expectLater(
      platform.pick(),
      throwsA(
        isA<WatchedFolderException>().having(
          (e) => e.problem,
          'problem',
          WatchedFolderProblem.pickFailed,
        ),
      ),
    );
  });

  test('list decodes the documents and skips malformed ones', () async {
    answer = (_) => [
      {'id': 'a', 'name': 'one.mp3', 'lastModified': 1000},
      {'id': 'b', 'name': 'two.mp3'},
      {'id': 7, 'name': 'bad.mp3', 'lastModified': 1},
      {'name': 'noid.mp3', 'lastModified': 1},
      'junk',
    ];
    final entries = await platform.list('content://tree/Music');
    expect(entries, hasLength(2));
    expect(entries[0].id, 'a');
    expect(entries[0].name, 'one.mp3');
    expect(entries[0].lastModified, 1000);
    expect(entries[1].lastModified, 0);
    expect(calls.single.arguments, 'content://tree/Music');
  });

  for (final (code, problem) in [
    ('revoked', WatchedFolderProblem.revoked),
    ('missing', WatchedFolderProblem.missing),
  ]) {
    test('list maps the "$code" error', () async {
      answer = (_) => throw PlatformException(code: code);
      await expectLater(
        platform.list('content://tree/Music'),
        throwsA(
          isA<WatchedFolderException>().having(
            (e) => e.problem,
            'problem',
            problem,
          ),
        ),
      );
    });
  }

  test('stage returns a scratch path, never any other', () async {
    answer = (_) => '/data/cache/incoming_audio/7d2f';
    expect(
      await platform.stage('content://tree/Music', 'primary:Music/a.mp3'),
      '/data/cache/incoming_audio/7d2f',
    );
    expect(calls.single.arguments, {
      'uri': 'content://tree/Music',
      'id': 'primary:Music/a.mp3',
    });
    for (final bad in ['/sdcard/Music/a.mp3', '/data/cache/x/../a', null, 3]) {
      answer = (_) => bad;
      await expectLater(
        platform.stage('content://tree/Music', 'd'),
        throwsA(isA<LocalFileImportException>()),
        reason: '$bad',
      );
    }
  });

  test('stage errors: revoked turns the watch off, too large and any other '
      'failure are about that file only', () async {
    answer = (_) => throw PlatformException(code: 'revoked');
    await expectLater(
      platform.stage('content://tree/Music', 'd'),
      throwsA(
        isA<WatchedFolderException>().having(
          (e) => e.problem,
          'problem',
          WatchedFolderProblem.revoked,
        ),
      ),
    );
    for (final (code, failure) in [
      ('tooLarge', LocalFileImportFailure.tooLarge),
      ('unreadable', LocalFileImportFailure.unreadable),
      ('missing', LocalFileImportFailure.unreadable),
      // Only the shared staging limit was full: tried again later.
      ('busy', LocalFileImportFailure.unreadable),
    ]) {
      answer = (_) => throw PlatformException(code: code);
      await expectLater(
        platform.stage('content://tree/Music', 'd'),
        throwsA(
          isA<LocalFileImportException>().having(
            (e) => e.failure,
            'failure',
            failure,
          ),
        ),
        reason: code,
      );
    }
  });

  test('release passes the URI', () async {
    await platform.release('content://tree/Music');
    expect(calls.single.method, 'release');
    expect(calls.single.arguments, 'content://tree/Music');
  });

  test('without a native side it is unavailable and harmless', () async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    expect(await platform.pick(), isNull);
    expect(await platform.list('content://tree/Music'), isEmpty);
    await platform.release('content://tree/Music');
  });
}
