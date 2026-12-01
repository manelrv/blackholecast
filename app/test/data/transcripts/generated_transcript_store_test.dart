import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:blackholecast/data/downloads/download_naming.dart';
import 'package:blackholecast/data/transcription/device_storage.dart';
import 'package:blackholecast/data/transcripts/generated_transcript_store.dart';
import 'package:flutter_test/flutter_test.dart';

final _feed = Uri.parse('https://feed.example.com/rss');
final _vtt = Uint8List.fromList(
  utf8.encode('WEBVTT\n\n00:00:00.000 --> 00:00:01.000\nHola\n'),
);

class _Storage implements DeviceStorage {
  final excluded = <String>[];

  @override
  Future<int?> freeSpace(String path) async => null;

  @override
  Future<void> excludeFromBackup(String path) async => excluded.add(path);
}

void main() {
  late Directory root;
  late Directory dir;
  late _Storage storage;
  late GeneratedTranscriptStore store;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('generated_store_unit');
    dir = Directory('${root.path}/generated_transcripts');
    storage = _Storage();
    store = GeneratedTranscriptStore(
      directory: () async => dir,
      storage: storage,
      clock: () => DateTime.utc(2026, 12, 1, 9),
    );
  });
  tearDown(() => root.delete(recursive: true));

  test('writes <hash>.vtt and <hash>.json named from the episode alone, '
      'and excludes the directory from backup', () async {
    expect(
      await store.write(_feed, 'g1', _vtt, language: 'ca', model: 'best'),
      isTrue,
    );
    final hash = downloadKeyHash(_feed, 'g1');
    expect(File('${dir.path}/$hash.vtt').readAsBytesSync(), _vtt);
    final meta = jsonDecode(
      File('${dir.path}/$hash.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    expect(meta, {
      'v': 1,
      'feed': 'https://feed.example.com/rss',
      'guid': 'g1',
      'language': 'ca',
      'model': 'best',
      'size': _vtt.length,
      'created': '2026-12-01T09:00:00.000Z',
    });
    expect(storage.excluded, contains(dir.path));
  });

  test('read gives the bytes, or null when there is none', () async {
    expect(await store.read(_feed, 'g1'), isNull);
    await store.write(_feed, 'g1', _vtt);
    expect(await store.read(_feed, 'g1'), _vtt);
    expect(await store.read(_feed, 'g2'), isNull);
  });

  test('list reports each transcript with size and metadata; usage sums '
      'them', () async {
    await store.write(_feed, 'g1', _vtt, language: 'es', model: 'standard');
    await store.write(_feed, 'g2', _vtt);
    final all = await store.list();
    expect(all.map((i) => i.guid).toSet(), {'g1', 'g2'});
    final g1 = all.firstWhere((i) => i.guid == 'g1');
    expect(g1.feedUrl, _feed);
    expect(g1.language, 'es');
    expect(g1.model, 'standard');
    expect(g1.created, DateTime.utc(2026, 12, 1, 9));
    expect(g1.bytes, greaterThan(_vtt.length));
    final usage = await store.usage();
    expect(usage.count, 2);
    expect(usage.bytes, all.fold<int>(0, (a, i) => a + i.bytes));
  });

  test('list ignores a header without its file, a name that does not match '
      'its content, damaged JSON and foreign files', () async {
    await store.write(_feed, 'g1', _vtt);
    final hash = downloadKeyHash(_feed, 'g9');
    File('${dir.path}/$hash.json').writeAsStringSync(
      jsonEncode({'v': 1, 'feed': _feed.toString(), 'guid': 'g9'}),
    );
    final wrong = 'a' * 32;
    File('${dir.path}/$wrong.vtt').writeAsBytesSync(_vtt);
    File('${dir.path}/$wrong.json').writeAsStringSync(
      jsonEncode({'v': 1, 'feed': _feed.toString(), 'guid': 'g1'}),
    );
    final broken = 'b' * 32;
    File('${dir.path}/$broken.vtt').writeAsBytesSync(_vtt);
    File('${dir.path}/$broken.json').writeAsStringSync('{nope');
    File('${dir.path}/notes.txt').writeAsStringSync('mine');
    expect((await store.list()).map((i) => i.guid), ['g1']);
  });

  test('delete removes both files of one episode and nothing else', () async {
    await store.write(_feed, 'g1', _vtt);
    await store.write(_feed, 'g2', _vtt);
    await store.delete(_feed, 'g1');
    expect(await store.read(_feed, 'g1'), isNull);
    expect((await store.list()).map((i) => i.guid), ['g2']);
    await store.delete(_feed, 'nothing');
  });

  test('deleteAll removes transcripts, orphan headers, strays and temporary '
      'files, answers what was kept, and keeps foreign files', () async {
    await store.write(_feed, 'g1', _vtt);
    File('${dir.path}/${'a' * 32}.vtt').writeAsBytesSync(_vtt);
    File('${dir.path}/${'d' * 32}.json').writeAsStringSync('{}');
    File('${dir.path}/${'e' * 32}.vtt.tmp').writeAsBytesSync(_vtt);
    File('${dir.path}/${'f' * 32}.json.tmp').writeAsStringSync('{}');
    File('${dir.path}/notes.txt').writeAsStringSync('mine');
    final removed = await store.deleteAll();
    expect(removed.map((i) => i.guid), ['g1']);
    expect(
      [for (final e in dir.listSync()) e.uri.pathSegments.last],
      ['notes.txt'],
    );
  });

  test('a write requested while deleteAll runs completes after it', () async {
    await store.write(_feed, 'g1', _vtt);
    final all = store.deleteAll();
    final write = store.write(_feed, 'g2', _vtt);
    expect((await all).map((i) => i.guid), ['g1']);
    expect(await write, isTrue);
    expect((await store.list()).map((i) => i.guid), ['g2']);
  });

  test('a link in place of the directory is never followed', () async {
    final target = Directory('${root.path}/elsewhere')..createSync();
    File('${target.path}/${'c' * 32}.vtt').writeAsBytesSync(_vtt);
    Link(dir.path).createSync(target.path);
    expect(await store.write(_feed, 'g1', _vtt), isFalse);
    await store.deleteAll();
    expect(File('${target.path}/${'c' * 32}.vtt').existsSync(), isTrue);
    expect(target.listSync(), hasLength(1));
  });

  test('a transcript over the 5 MiB cap is not written', () async {
    final big = Uint8List(5 * 1024 * 1024 + 1);
    expect(await store.write(_feed, 'g1', big), isFalse);
    expect(await store.list(), isEmpty);
  });
}
