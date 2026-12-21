import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/ui/widgets/cover_image.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_local_files.dart';
import '../../support/local_file_samples.dart';
import 'my_files_helpers.dart';

/// S15: a file completed from a followed podcast's episode shows its title and
/// the episode's cover (a remote URL) in My files.
void main() {
  testWidgets('the row shows the matched title and the remote cover', (
    tester,
  ) async {
    final base = localFileOf('a', title: 'LODE 17x10', album: 'La Órbita');
    final file = LocalFile(
      id: base.id,
      title: base.title,
      album: base.album,
      path: base.path,
      coverUrl: Uri.parse('https://img.example.com/episode.jpg'),
      originalName: base.originalName,
      sizeBytes: base.sizeBytes,
      mimeType: base.mimeType,
      addedAt: base.addedAt,
    );
    await openMyFiles(tester, library: FakeLocalFileLibrary([file]));

    expect(find.text('LODE 17x10'), findsOneWidget);
    final cover = tester.widget<CoverImage>(find.byType(CoverImage));
    expect(cover.url, Uri.parse('https://img.example.com/episode.jpg'));
  });

  testWidgets('reading the list asks for the completion once', (tester) async {
    final library = FakeLocalFileLibrary([localFileOf('a')]);
    await openMyFiles(tester, library: library);
    expect(library.completions, 1);
  });

  testWidgets('artist and album that are the same text show once', (
    tester,
  ) async {
    await openMyFiles(
      tester,
      library: FakeLocalFileLibrary([
        localFileOf(
          'a',
          title: 'One',
          artist: 'La Órbita',
          album: ' la  órbita ',
        ),
        localFileOf('b', title: 'Two', artist: 'Ann', album: 'Disc', minute: 1),
      ]),
    );
    expect(find.text('La Órbita'), findsOneWidget);
    expect(find.text('Ann · Disc'), findsOneWidget);
  });
}
