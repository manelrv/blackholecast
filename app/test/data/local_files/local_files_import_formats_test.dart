import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/local_files/drift_local_file_library.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

int crc(List<int> bytes, int width, int poly) {
  var state = 0;
  for (final byte in bytes) {
    state ^= byte << (width - 8);
    for (var bit = 0; bit < 8; bit++) {
      final carry = state & (1 << (width - 1));
      state = ((state << 1) ^ (carry == 0 ? 0 : poly)) & ((1 << width) - 1);
    }
  }
  return state;
}

List<int> silentFlac() {
  final frame = <int>[0xff, 0xf8, 0x60, 0x08, 0, 15];
  frame.add(crc(frame, 8, 7));
  frame.addAll([0, 0, 0]); // constant subframe, 16 zero samples.
  final check = crc(frame, 16, 0x8005);
  return [
    ...ascii.encode('fLaC'),
    0x80,
    0,
    0,
    34,
    0,
    16,
    0,
    16,
    0,
    0,
    0,
    0,
    0,
    0,
    1,
    0xf4,
    0,
    0xf0,
    0,
    0,
    0,
    16,
    ...List.filled(16, 0),
    ...frame,
    check >> 8,
    check & 255,
  ];
}

/// An ID3v2.3 tag of [body] zero bytes, with the footer flag when [footer].
List<int> id3Prefix(int body, {bool footer = false}) => [
  ...ascii.encode('ID3'),
  3,
  0,
  footer ? 0x10 : 0,
  0,
  0,
  0,
  body,
  ...List.filled(body, 0),
  ...(footer ? List.filled(10, 0) : const <int>[]),
];

void main() {
  late Directory root;
  late AppDatabase db;
  late DriftLocalFileLibrary lib;
  setUp(() {
    root = Directory.systemTemp.createTempSync('local_formats_');
    db = AppDatabase(NativeDatabase.memory());
    lib = DriftLocalFileLibrary(
      db,
      directory: () async => Directory('${root.path}/audio'),
    );
  });
  tearDown(() async {
    await db.close();
    root.deleteSync(recursive: true);
  });
  File source(String name, List<int> bytes) =>
      File('${root.path}/$name')..writeAsBytesSync(bytes);

  test(
    'a FLAC imports byte-for-byte, with or without an ID3v2 prefix',
    () async {
      final flac = silentFlac();
      final plain = await lib.import(source('plain.flac', flac).path);
      expect(File(plain.path).readAsBytesSync(), flac);
      for (final footer in [false, true]) {
        final tagged = [...id3Prefix(16, footer: footer), ...flac];
        final input = source('tagged$footer.flac', tagged);
        final copy = await lib.import(input.path);
        expect(
          File(copy.path).readAsBytesSync(),
          tagged,
          reason: 'footer $footer',
        );
        expect(input.readAsBytesSync(), tagged);
      }
    },
  );

  test(
    'an ID3 prefix does not turn other content into a FLAC or a WAV',
    () async {
      final notFlac = source('a.flac', [
        ...id3Prefix(16),
        ...List.filled(64, 1),
      ]);
      final webp = [
        ...ascii.encode('RIFF'),
        0x1a,
        0,
        0,
        0,
        ...ascii.encode('WEBP'),
        ...List.filled(40, 0),
      ];
      final notWav = source('b.wav', [...id3Prefix(16), ...webp]);
      for (final src in [notFlac, notWav]) {
        await expectLater(
          lib.import(src.path),
          throwsA(
            isA<LocalFileImportException>().having(
              (e) => e.failure,
              'failure',
              LocalFileImportFailure.unsupported,
            ),
          ),
        );
      }
      expect(await db.select(db.localFiles).get(), isEmpty);
      expect(Directory('${root.path}/audio').existsSync(), isFalse);
    },
  );

  test('imports a real v2.4 footer with a multi-byte syncsafe size', () async {
    List<int> size(int n) => [
      n >> 21 & 127,
      n >> 14 & 127,
      n >> 7 & 127,
      n & 127,
    ];
    final payload = [...ascii.encode('example.org'), 0, ...List.filled(130, 0)];
    final body = [
      ...ascii.encode('PRIV'),
      ...size(payload.length),
      0,
      0,
      ...payload,
    ];
    final fields = [4, 0, 0x10, ...size(body.length)];
    final bytes = [
      ...ascii.encode('ID3'),
      ...fields,
      ...body,
      ...ascii.encode('3DI'),
      ...fields,
      ...silentFlac(),
    ];
    final input = source('footer.flac', bytes);
    expect(File((await lib.import(input.path)).path).readAsBytesSync(), bytes);
    expect(input.readAsBytesSync(), bytes);
  });

  test('rejects invalid ID3 sizes', () async {
    final original = <int>[
      for (var i = 0; i < 8; i++) ...[
        0xff,
        0xfb,
        0x90,
        0,
        ...List.filled(413, 0),
      ],
    ];
    final cases = <String, List<int>>{
      'short.flac': [...ascii.encode('ID3'), 4, 0, 0, 0, 0, 0],
      'truncated.flac': [
        ...ascii.encode('ID3'),
        4,
        0,
        0,
        0x7f,
        0x7f,
        0x7f,
        0x7f,
        ...silentFlac(),
      ],
      'short-footer.flac': [
        ...ascii.encode('ID3'),
        4,
        0,
        0x10,
        0,
        0,
        0,
        0,
        0,
        0,
      ],
      'oversized.mp3': [
        ...ascii.encode('ID3'),
        4,
        0,
        0,
        0x7f,
        0x7f,
        0x7f,
        0x7f,
        ...original,
      ],
      'invalid-size.mp3': [
        ...ascii.encode('ID3'),
        4,
        0,
        0,
        0xff,
        0x7f,
        0x7f,
        0x7f,
        ...original,
      ],
    };
    for (final name in cases.keys) {
      final content = cases[name]!;
      final input = source(name, content);
      await expectLater(
        lib.import(input.path),
        throwsA(
          isA<LocalFileImportException>().having(
            (e) => e.toString(),
            'error',
            'LocalFileImportException(unsupported: not audio)',
          ),
        ),
        reason: name,
      );
      expect(input.readAsBytesSync(), content);
      expect(await db.select(db.localFiles).get(), isEmpty);
      expect(Directory('${root.path}/audio').existsSync(), isFalse);
    }
  });
}
