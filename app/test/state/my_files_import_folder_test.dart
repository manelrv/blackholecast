import 'package:blackholecast/domain/local_file_picker.dart';
import 'package:blackholecast/state/my_files.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_local_files.dart';

void main() {
  late FakeLocalFilePicker picker;
  late FakeLocalFileLibrary library;
  late MemoryImportFolderStore store;

  ProviderContainer build([String? stored]) {
    picker = FakeLocalFilePicker();
    library = FakeLocalFileLibrary();
    store = MemoryImportFolderStore(stored);
    final c = ProviderContainer(
      overrides: [
        localFilePickerProvider.overrideWithValue(picker),
        localFileLibraryProvider.overrideWithValue(library),
        importFolderStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('the picker is asked for nothing until a file was imported', () async {
    final c = build();
    await c.read(myFilesImportProvider.notifier).pickAndImport();
    expect(picker.askedFolders, [null]);
  });

  test('the picker is given the stored folder', () async {
    final c = build('/music/podcasts');
    await c.read(myFilesImportProvider.notifier).pickAndImport();
    expect(picker.askedFolders, ['/music/podcasts']);
  });

  test('a successful import stores the folder of the file', () async {
    final c = build('/old');
    picker.next = const [PickedAudio(path: '/music/new/a.mp3', name: 'a.mp3')];
    await c.read(myFilesImportProvider.notifier).pickAndImport();
    expect(store.folder, '/music/new');
    await c.read(myFilesImportProvider.notifier).pickAndImport();
    expect(picker.askedFolders.last, '/music/new');
  });

  test('a refused file leaves the stored folder as it was', () async {
    final c = build('/old');
    library.unreadable.add('bad.mp3');
    picker.next = const [
      PickedAudio(path: '/music/new/bad.mp3', name: 'bad.mp3'),
      PickedAudio(path: null, name: 'nopath.mp3'),
    ];
    await c.read(myFilesImportProvider.notifier).pickAndImport();
    expect(store.folder, '/old');
  });

  test('a cancelled picker leaves the stored folder as it was', () async {
    final c = build('/old');
    await c.read(myFilesImportProvider.notifier).pickAndImport();
    expect(store.folder, '/old');
  });

  test('the last file that was added decides the folder', () async {
    final c = build();
    library.unreadable.add('bad.mp3');
    picker.next = const [
      PickedAudio(path: '/one/a.mp3', name: 'a.mp3'),
      PickedAudio(path: '/two/b.mp3', name: 'b.mp3'),
      PickedAudio(path: '/three/bad.mp3', name: 'bad.mp3'),
    ];
    await c.read(myFilesImportProvider.notifier).pickAndImport();
    expect(store.folder, '/two');
  });
}
