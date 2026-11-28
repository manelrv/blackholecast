import 'package:blackholecast/domain/folder.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/search/search_actions.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

final en = lookupAppLocalizations(const Locale('en'));
final es = lookupAppLocalizations(const Locale('es'));

List<SearchActionKind> kinds(List<SearchAction> actions) => [
  for (final a in actions) a.kind,
];

List<SearchAction> find(
  String query, {
  AppLocalizations? l10n,
  bool playing = true,
  List<SmartList> lists = const [],
  List<Folder> folders = const [],
  int limit = maxSearchActions,
}) => matchSearchActions(
  query,
  searchActionCatalogue(
    l10n ?? en,
    playing: playing,
    smartLists: lists,
    folders: folders,
  ),
  limit: limit,
);

SmartList listOf(String name, [String id = 'l1']) => SmartList(
  id: id,
  name: name,
  colour: SmartListColour.sky,
  definition: const SmartListDefinition(),
);

Folder folderOf(String name, [String id = 'f1']) => Folder(
  id: id,
  name: name,
  colour: SmartListColour.sky,
  icon: FolderIcon.news,
  position: 0,
);

void main() {
  test('settings is found by its title and by keywords in every language', () {
    expect(kinds(find('sett')), [SearchActionKind.settings]);
    expect(kinds(find('ajus', l10n: es)), [SearchActionKind.settings]);
    expect(kinds(find('preferencias', l10n: es)), [SearchActionKind.settings]);
    expect(kinds(find('configuracion', l10n: es)), [SearchActionKind.settings]);
    expect(find('sett').single.title, 'Settings');
    expect(find('ajus', l10n: es).single.title, 'Ajustes');
  });

  test('case and accents are ignored', () {
    expect(kinds(find('ESTADISTICAS', l10n: es)), [
      SearchActionKind.statistics,
    ]);
    expect(kinds(find('estadísticas', l10n: es)), [
      SearchActionKind.statistics,
    ]);
  });

  test('keywords find actions the title does not', () {
    expect(kinds(find('queue')), [SearchActionKind.upNext]);
    expect(kinds(find('cola')), [SearchActionKind.upNext]);
    expect(kinds(find('solo repro')), [SearchActionKind.playerOnly]);
    expect(kinds(find('descargas')), [SearchActionKind.downloads]);
    expect(kinds(find('historial')), [SearchActionKind.history]);
    expect(kinds(find('marcadores')), [SearchActionKind.bookmarks]);
    expect(kinds(find('nuevos ep')), [SearchActionKind.newEpisodes]);
    expect(kinds(find('importar')), [SearchActionKind.importOpml]);
  });

  test('playback actions only appear when something is loaded', () {
    expect(kinds(find('temporizador')), [SearchActionKind.sleepTimer]);
    expect(find('temporizador', playing: false), isEmpty);
    expect(kinds(find('mini')), [SearchActionKind.playerOnly]);
    expect(find('mini', playing: false), isEmpty);
  });

  test('smart lists and folders are found by name', () {
    final found = find(
      'morn',
      lists: [listOf('Morning')],
      folders: [folderOf('Mornings off')],
    );
    expect(kinds(found), [SearchActionKind.smartList, SearchActionKind.folder]);
    expect(found.first.title, 'List: Morning');
    expect(found.first.targetId, 'l1');
    expect(found.last.title, 'Folder: Mornings off');
    expect(found.last.targetId, 'f1');
    expect(kinds(find('carp', l10n: es, folders: [folderOf('Noticias')])), [
      SearchActionKind.folder,
    ]);
    expect(
      find('carp', l10n: es, folders: [folderOf('Noticias')]).single.title,
      'Carpeta: Noticias',
    );
  });

  test('a name with accents is found without them', () {
    expect(find('musica', lists: [listOf('Música')]).single.targetId, 'l1');
  });

  test(
    'ranking: title prefix, then keyword prefix, then word, then inside',
    () {
      // "opml": a keyword of both OPML actions; the list name starts a word of
      // its title; "pml" is only inside.
      final lists = [listOf('Opml club', 'l1')];
      final found = find('opml', lists: lists);
      expect(kinds(found), [
        SearchActionKind.importOpml,
        SearchActionKind.exportOpml,
        SearchActionKind.smartList,
      ]);
      // A title that starts with the text beats a keyword of an earlier one.
      final first = find(
        'sett',
        lists: [listOf('Sett')],
        folders: [folderOf('Settle')],
      );
      expect(kinds(first).first, SearchActionKind.settings);
      expect(find('pml').map((a) => a.kind), [
        SearchActionKind.importOpml,
        SearchActionKind.exportOpml,
      ]);
      // Title prefix over a keyword prefix over a word prefix.
      final mixed = [
        const SearchAction(
          kind: SearchActionKind.history,
          title: 'The sleep log',
        ),
        const SearchAction(
          kind: SearchActionKind.downloads,
          title: 'Quiet',
          keywords: ['sleep well'],
        ),
        const SearchAction(
          kind: SearchActionKind.bookmarks,
          title: 'Sleep now',
        ),
      ];
      expect(kinds(matchSearchActions('sleep', mixed)), [
        SearchActionKind.bookmarks,
        SearchActionKind.downloads,
        SearchActionKind.history,
      ]);
    },
  );

  test('at most four actions, and nothing for one letter', () {
    final lists = [for (var i = 0; i < 9; i++) listOf('Mix $i', 'l$i')];
    expect(find('mix', lists: lists), hasLength(4));
    expect(find('mix', lists: lists, limit: 2), hasLength(2));
    expect(find('s'), isEmpty);
    expect(find('  '), isEmpty);
    expect(find('zzzz'), isEmpty);
  });
}
