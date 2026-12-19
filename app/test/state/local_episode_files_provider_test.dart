import 'dart:io';

import 'package:blackholecast/domain/download_manager.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_download_manager.dart';
import '../support/fake_local_files.dart';
import '../support/local_file_samples.dart';

/// S13 of `odd/tasks/i42-local-audio.md`: the transcription job finds the
/// audio of a file of My files where the player does; the audio of a
/// downloaded episode is still answered by the downloads.
void main() {
  test('the one lookup answers a stored file with its copy, and defers every '
      'other feed to the downloads', () async {
    final dir = Directory.systemTemp.createTempSync('local_files_lookup');
    addTearDown(() => dir.deleteSync(recursive: true));
    final copy = File('${dir.path}/a.mp3')..writeAsBytesSync([1, 2, 3]);
    final base = localFileOf('a');
    final file = LocalFile(
      id: base.id,
      title: base.title,
      path: copy.path,
      originalName: base.originalName,
      sizeBytes: 3,
      mimeType: base.mimeType,
      addedAt: base.addedAt,
    );
    final container = ProviderContainer(
      overrides: [
        localFileLibraryProvider.overrideWithValue(
          FakeLocalFileLibrary([file]),
        ),
        downloadManagerProvider.overrideWithValue(FakeDownloadManager()),
      ],
    );
    addTearDown(container.dispose);
    final LocalEpisodeFiles files = container.read(localEpisodeFilesProvider);

    expect(await files.localPath(localFilesFeedUrl, 'a'), copy.path);
    expect(await files.localPath(localFilesFeedUrl, 'gone'), isNull);
    // The downloads answer for everything else (the fake has none).
    expect(
      await files.localPath(Uri.parse('https://a.example.com/feed'), 'g1'),
      isNull,
    );
  });
}
