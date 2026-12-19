import 'dart:io';

import 'package:blackholecast/data/local_files/incoming_audio_guard.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/staging_area.dart';

void main() {
  late StagingArea area;
  setUp(() => area = StagingArea.create());

  test('a regular file inside the private folder is accepted', () async {
    final file = area.file('a');
    expect(await area.guard.verify(file.path), file.resolveSymbolicLinksSync());
  });

  test('a file outside the folder is refused', () async {
    final file = File('${area.outside.path}/a')..writeAsBytesSync([1]);
    expect(await area.guard.verify(file.path), isNull);
  });

  test('a sibling folder that shares the prefix is refused', () async {
    final sibling = Directory('${area.dir.path}_evil')..createSync();
    final file = File('${sibling.path}/a')..writeAsBytesSync([1]);
    expect(await area.guard.verify(file.path), isNull);
  });

  test('a dot-dot path that leaves the folder is refused', () async {
    final file = File('${area.outside.path}/a')..writeAsBytesSync([1]);
    expect(await area.guard.verify('${area.dir.path}/../elsewhere/a'), isNull);
    expect(file.existsSync(), isTrue);
  });

  test(
    'a link to a file outside is refused, and the target survives',
    () async {
      final target = File('${area.outside.path}/secret')..writeAsBytesSync([1]);
      final link = Link('${area.dir.path}/l')..createSync(target.path);
      expect(await area.guard.verify(link.path), isNull);
      await area.guard.delete(link.path);
      expect(target.existsSync(), isTrue);
    },
  );

  test('a link to a file inside is still not a regular file', () async {
    final real = area.file('real');
    final link = Link('${area.dir.path}/l')..createSync(real.path);
    expect(await area.guard.verify(link.path), isNull);
  });

  test('a folder, a missing path and no root are refused', () async {
    final folder = Directory('${area.dir.path}/sub')..createSync();
    expect(await area.guard.verify(folder.path), isNull);
    expect(await area.guard.verify('${area.dir.path}/nope'), isNull);
    expect(
      await IncomingAudioGuard(() async => null).verify(area.file('b').path),
      isNull,
    );
  });

  test('delete removes a verified file and nothing else', () async {
    final file = area.file('a');
    final other = File('${area.outside.path}/o')..writeAsBytesSync([1]);
    await area.guard.delete(file.path);
    await area.guard.delete(other.path);
    expect(file.existsSync(), isFalse);
    expect(other.existsSync(), isTrue);
  });
}
