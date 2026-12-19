/// The data export ZIP (T1 of `odd/tasks/data-export.md`).
///
/// The database is read on the calling isolate (a handful of queries); the
/// ZIP is written on a short-lived isolate to a temporary file, one transcript
/// at a time streamed from its file, so the UI thread never compresses and
/// memory stays near the largest single transcript (at most 5 MiB) plus the
/// JSON documents. The finished archive is read back once to hand to the
/// share sheet; the temporary file is always removed.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:drift/drift.dart';

import '../../domain/data_export.dart';
import '../../domain/local_files.dart' show isLocalFeedUrl;
import '../database/app_database.dart';
import '../opml/opml_exporter.dart';
import '../transcripts/generated_transcript_store.dart';
import '../../domain/podcast.dart';
import 'export_documents.dart';
import 'export_readme.dart';

class ArchiveDataExporter implements DataExporter {
  ArchiveDataExporter({
    required this.db,
    required this.transcripts,
    required this.tempDirectory,
    this.appVersion = '',
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final GeneratedTranscriptStore transcripts;

  /// Where the archive is staged; the file is deleted before [export]
  /// returns.
  final Future<Directory> Function() tempDirectory;
  final String appVersion;
  final DateTime Function() _clock;

  @override
  Future<DataExport> export({
    void Function(DataExportProgress)? onProgress,
  }) async {
    final now = _clock();
    onProgress?.call(const DataExportProgress(0, 0));

    final redactions = GuidRedactions();
    final documents = await buildExportDocuments(
      db,
      now,
      redactions: redactions,
    );
    final podcasts = await (db.select(
      db.podcasts,
    )..where((p) => p.removed.equals(false))).get();
    final opml = buildOpml([
      for (final p in podcasts)
        Podcast(
          feedUrl: Uri.parse(p.feedUrl),
          title: p.title,
          link: p.link == null ? null : Uri.tryParse(stripUserInfo(p.link!)),
        ),
    ], now: now);

    // Only transcripts this device holds as a file; the rest of the synced
    // rows have nothing to write.
    // A row not downloaded describes bytes this device does not hold (a
    // replacement is pending), so it has nothing to write.
    final rows =
        await (db.select(db.generatedTranscripts)
              ..where(
                (t) => t.removed.equals(false) & t.downloaded.equals(true),
              )
              ..orderBy([(t) => OrderingTerm.asc(t.id)]))
            .get();
    final files = <Map<String, Object?>>[];
    final byFile = <String, (String, String)>{};
    for (final row in rows) {
      if (isLocalFeedUrl(row.feedUrl)) continue; // My files stay on the device
      final file = await transcripts.vttFile(Uri.parse(row.feedUrl), row.guid);
      if (file != null) {
        final entry = transcriptIndexEntry(row, redactions);
        byFile[entry['file']! as String] = (row.feedUrl, row.guid);
        files.add({'path': file.path, 'entry': entry});
      }
    }

    final dir = await tempDirectory();
    final target = File(
      '${dir.path}/export-${now.microsecondsSinceEpoch}-$pid.zip.tmp',
    );
    try {
      final job = _Job(
        target: target.path,
        readme: exportReadme(exportedAt: now.toUtc(), appVersion: appVersion),
        opml: opml,
        documents: documents,
        transcriptFiles: files,
        now: now,
      );
      await _build(job, onProgress, (files) {
        for (final f in files) {
          final key = byFile[f];
          if (key != null) redactions.written(key.$1, key.$2);
        }
      });
      final bytes = await target.readAsBytes();
      final titles = {
        for (final p in await db.select(db.podcasts).get()) p.feedUrl: p.title,
      };
      return DataExport(
        fileName: dataExportFileName(now),
        bytes: bytes,
        redactions: [
          for (final e in redactions.counts.entries)
            GuidRedaction(titles[e.key] ?? Uri.parse(e.key).host, e.value),
        ]..sort((a, b) => a.podcast.compareTo(b.podcast)),
      );
    } finally {
      try {
        if (target.existsSync()) target.deleteSync();
      } on FileSystemException {
        // A leftover in the temporary directory is swept by the system.
      }
    }
  }
}

class _Job {
  _Job({
    required this.target,
    required this.readme,
    required this.opml,
    required this.documents,
    required this.transcriptFiles,
    required this.now,
  });

  final String target;
  final String readme;
  final String opml;
  final Map<String, Map<String, Object?>> documents;
  final List<Map<String, Object?>> transcriptFiles;
  final DateTime now;
}

Future<void> _build(
  _Job job,
  void Function(DataExportProgress)? onProgress,
  void Function(List<String> files) onAdded,
) async {
  final port = ReceivePort();
  final done = Completer<void>();
  final sub = port.listen((message) {
    if (message is List && message.length == 2 && message[0] == 'added') {
      onAdded((message[1] as List).cast<String>());
    } else if (message is List &&
        message.length == 2 &&
        message[0] == 'progress') {
      onProgress?.call(
        DataExportProgress(
          (message[1] as List)[0] as int,
          (message[1] as List)[1] as int,
        ),
      );
    } else if (message == 'done') {
      if (!done.isCompleted) done.complete();
    } else if (!done.isCompleted) {
      // An error report from the isolate, or its exit before it finished.
      done.completeError(StateError('Export isolate failed: $message'));
    }
  });
  Isolate? isolate;
  try {
    isolate = await Isolate.spawn(
      _worker,
      [
        port.sendPort,
        job.target,
        job.readme,
        job.opml,
        {
          for (final e in job.documents.entries)
            e.key: const JsonEncoder.withIndent('  ').convert(e.value),
        },
        job.transcriptFiles,
        job.now.toUtc().millisecondsSinceEpoch,
      ],
      onError: port.sendPort,
      onExit: port.sendPort,
    );
    await done.future;
  } finally {
    await sub.cancel();
    port.close();
    isolate?.kill(priority: Isolate.immediate);
  }
}

void _worker(List<Object?> args) async {
  final out = args[0] as SendPort;
  try {
    final target = args[1] as String;
    final readme = args[2] as String;
    final opml = args[3] as String;
    final documents = (args[4] as Map).cast<String, String>();
    final files = (args[5] as List).cast<Map<Object?, Object?>>();
    final now = DateTime.fromMillisecondsSinceEpoch(
      args[6] as int,
      isUtc: true,
    );

    final zip = ZipFileEncoder()..create(target, modified: now);
    void text(String name, String content) =>
        zip.addArchiveFile(ArchiveFile.bytes(name, utf8.encode(content)));
    text('README.md', readme);
    text('subscriptions.opml', opml);
    for (final e in documents.entries) {
      text(e.key, e.value);
    }
    final added = <Map<String, Object?>>[];
    out.send([
      'progress',
      [0, files.length],
    ]);
    for (final f in files) {
      final entry = (f['entry'] as Map).cast<String, Object?>();
      final file = File(f['path'] as String);
      if (!file.existsSync()) continue;
      // One transcript at a time (at most 5 MiB). The index must describe
      // exactly the bytes archived: a file that is not what its row hashes
      // (a replacement still pending) is left out, never written under the
      // row's hash.
      final bytes = file.readAsBytesSync();
      if (bytes.length != entry['size'] ||
          sha256.convert(bytes).toString() != entry['sha256']) {
        out.send([
          'progress',
          [added.length, files.length],
        ]);
        continue;
      }
      zip.addArchiveFile(ArchiveFile.bytes(entry['file'] as String, bytes));
      added.add(entry);
      out.send([
        'progress',
        [added.length, files.length],
      ]);
    }
    text(
      'transcripts/index.json',
      const JsonEncoder.withIndent('  ')
          .convert(transcriptsIndexDocument(now, added)),
    );
    await zip.close();
    out.send([
      'added',
      [for (final e in added) e['file']! as String],
    ]);
    out.send('done');
  } catch (e) {
    out.send(['error', e.runtimeType.toString()]);
  }
}
