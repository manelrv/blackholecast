import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/folder.dart' show Folder;
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/smart_list.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_folder_icons.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/filled_search_field.dart';
import '../widgets/group_label.dart';
import '../widgets/readable_width.dart';
import 'smart_list_labels.dart';
import 'smart_list_words_field.dart';
import '../widgets/bhc_app_bar.dart';

const _placeholderId = '00000000-0000-4000-8000-000000000000';
const _defaultDays = 7;
const _defaultLimit = 25;
const _defaultKeep = 5;

/// Creates a smart list or edits [list] (S4): a full screen with Save and
/// Cancel, one section per filter, a live preview of how many episodes match,
/// the validation messages of the list, and a guard against losing changes.
/// Auto-download (with its keep picker, 1 to 100) and Notify new are plain
/// switches of the definition.
class SmartListEditorScreen extends ConsumerStatefulWidget {
  const SmartListEditorScreen({super.key, this.list});

  /// The list to edit; null creates a new one.
  final SmartList? list;

  @override
  ConsumerState<SmartListEditorScreen> createState() =>
      _SmartListEditorScreenState();
}

class _SmartListEditorScreenState extends ConsumerState<SmartListEditorScreen> {
  late final _name = TextEditingController(text: widget.list?.name ?? '');
  late final _min = TextEditingController(
    text: widget.list?.definition.minMinutes?.toString() ?? '',
  );
  late final _max = TextEditingController(
    text: widget.list?.definition.maxMinutes?.toString() ?? '',
  );
  late final _days = TextEditingController(
    text: (widget.list?.definition.publishedWithinDays ?? _defaultDays)
        .toString(),
  );
  late final _limit = TextEditingController(
    text: (widget.list?.definition.limit ?? _defaultLimit).toString(),
  );
  final _search = TextEditingController();

  late SmartListColour _colour = widget.list?.colour ?? SmartListColour.mist;
  late SmartListDefinition _def =
      widget.list?.definition ?? const SmartListDefinition();
  late final SmartListColour _initialColour = _colour;
  late final SmartListDefinition _initialDef = _def;
  late final String _initialName = _name.text;

  /// The podcast filter is a chosen set (even an empty one) rather than All.
  late bool _pick = _def.podcasts != null;
  String _query = '';
  bool _attempted = false;
  bool _saving = false;
  bool _saved = false;
  Set<SmartListIssue> _refused = const {};

  @override
  void dispose() {
    for (final c in [_name, _min, _max, _days, _limit, _search]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _dirty =>
      _name.text != _initialName ||
      _colour != _initialColour ||
      _def != _initialDef;

  void _set(SmartListDefinition d) => setState(() {
    _def = d;
    _refused = const {};
  });

  /// The problems of the draft; the name's only once there is something to
  /// say about it (text, or a Save attempt).
  Set<SmartListIssue> get _issues {
    final found = SmartList(
      id: widget.list?.id ?? _placeholderId,
      name: _name.text,
      colour: _colour,
      definition: _def,
    ).issues;
    return {
      for (final i in found)
        if (i != SmartListIssue.name || _attempted || _name.text.isNotEmpty) i,
      ..._refused,
    };
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _attempted = true);
    if (_issues.isNotEmpty) return;
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final repo = ref.read(smartListRepositoryProvider);
    setState(() => _saving = true);
    try {
      final list = widget.list;
      if (list == null) {
        await repo.create(name: _name.text, colour: _colour, definition: _def);
      } else {
        await repo.update(
          list.copyWith(name: _name.text, colour: _colour, definition: _def),
        );
      }
    } on InvalidSmartListException catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _refused = e.issues;
        });
      }
      return;
    } catch (_) {
      if (mounted) setState(() => _saving = false);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.smartListSaveFailed)));
      return;
    }
    if (!mounted) return;
    setState(() => _saved = true);
    navigator.pop();
  }

  Future<void> _confirmDiscard() async {
    final l10n = AppLocalizations.of(context);
    final navigator = Navigator.of(context);
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.smartListDiscardTitle),
        content: Text(l10n.smartListDiscardBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.smartListKeepEditing),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.smartListDiscardConfirm),
          ),
        ],
      ),
    );
    if (discard == true && mounted) {
      setState(() => _saved = true);
      navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final editing = widget.list != null;
    return PopScope(
      canPop: !_dirty || _saved,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_confirmDiscard());
      },
      child: Scaffold(
        appBar: BhcAppBar(
          leadingWidth: 104,
          leading: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: BhcSpacing.sm),
              child: TextButton(
                onPressed: () => unawaited(Navigator.of(context).maybePop()),
                child: Text(l10n.dialogCancel),
              ),
            ),
          ),
          title: Text(
            editing
                ? l10n.smartListEditorEditTitle
                : l10n.smartListEditorNewTitle,
          ),
          centerTitle: true,
          actions: [
            Padding(
              padding: const EdgeInsetsDirectional.only(end: BhcSpacing.sm),
              child: TextButton(
                onPressed: _saving ? null : () => unawaited(_save()),
                child: Text(l10n.smartListSave),
              ),
            ),
          ],
        ),
        body: ReadableInset(
          builder: (context, inset) => ListView(
            padding: inset.add(const EdgeInsets.only(bottom: BhcSpacing.xl)),
            children: [
              _nameSection(l10n),
              _podcastsSection(l10n),
              _foldersSection(l10n),
              _stateSection(l10n),
              _switchesSection(l10n),
              _durationSection(l10n),
              _publishedSection(l10n),
              _wordsSection(l10n),
              _sortSection(l10n),
              _limitSection(l10n),
              _automationSection(l10n),
            ],
          ),
        ),
        bottomNavigationBar: _SummaryBar(definition: _def, issues: _issues),
      ),
    );
  }

  EdgeInsets get _pad =>
      const EdgeInsets.symmetric(horizontal: BhcSpacing.edge);

  Widget _nameSection(AppLocalizations l10n) => Padding(
    padding: const EdgeInsets.fromLTRB(
      BhcSpacing.edge,
      BhcSpacing.md,
      BhcSpacing.edge,
      0,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: const ValueKey('smart-list-name'),
          controller: _name,
          textCapitalization: TextCapitalization.sentences,
          inputFormatters: [LengthLimitingTextInputFormatter(80)],
          decoration: InputDecoration(labelText: l10n.smartListNameLabel),
          onChanged: (_) => setState(() => _refused = const {}),
        ),
        const SizedBox(height: BhcSpacing.lg),
        Wrap(
          spacing: BhcSpacing.md,
          runSpacing: BhcSpacing.sm,
          children: [
            for (final c in SmartListColour.values)
              ColourSwatch(
                key: ValueKey('colour-${c.name}'),
                colour: c,
                label: smartListColourName(l10n, c),
                selected: c == _colour,
                onTap: () => setState(() => _colour = c),
              ),
          ],
        ),
      ],
    ),
  );

  Widget _podcastsSection(AppLocalizations l10n) {
    final all = [...?ref.watch(subscriptionsProvider).value]
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    final chosen = _def.podcasts ?? const <String>[];
    final needle = foldForMatching(_query.trim());
    final shown = [
      for (final p in all)
        if (needle.isEmpty || foldForMatching(p.title).contains(needle)) p,
    ];
    String keyOf(Podcast p) => normalizeFeedUrl(p.feedUrl).toString();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GroupLabel(l10n.smartListPodcastsLabel),
        Padding(
          padding: _pad,
          child: Wrap(
            spacing: BhcSpacing.sm,
            children: [
              ChoiceChip(
                key: const ValueKey('podcasts-all'),
                label: Text(l10n.smartListPodcastsAll),
                selected: !_pick,
                onSelected: (_) => setState(() {
                  _pick = false;
                  _set(_def.copyWith(clearPodcasts: true));
                }),
              ),
              ChoiceChip(
                key: const ValueKey('podcasts-pick'),
                label: Text(l10n.smartListPodcastsPick),
                selected: _pick,
                onSelected: (_) => setState(() {
                  _pick = true;
                  _set(_def.copyWith(podcasts: _def.podcasts ?? const []));
                }),
              ),
            ],
          ),
        ),
        if (_pick) ...[
          Padding(
            padding: _pad.copyWith(top: BhcSpacing.sm),
            child: Text(
              l10n.smartListPodcastsSelected(chosen.length),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: BhcColors.of(context).muted),
            ),
          ),
          Padding(
            padding: _pad.copyWith(top: BhcSpacing.sm, bottom: BhcSpacing.xs),
            child: FilledSearchField(
              key: const ValueKey('podcasts-search'),
              controller: _search,
              hint: l10n.smartListPodcastsSearch,
              onChanged: (q) => setState(() => _query = q),
            ),
          ),
          for (final p in shown)
            CheckboxListTile(
              key: ValueKey('podcast-option-${keyOf(p)}'),
              contentPadding: _pad,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(p.title),
              value: chosen.contains(keyOf(p)),
              onChanged: (on) => _set(
                _def.copyWith(
                  podcasts: on ?? false
                      ? [...chosen, keyOf(p)]
                      : [
                          for (final u in chosen)
                            if (u != keyOf(p)) u,
                        ],
                ),
              ),
            ),
        ],
      ],
    );
  }

  /// The folder filter: a podcast matches when it is in a chosen folder (or
  /// in the podcasts picked above). Ids of folders that are gone stay in the
  /// definition (the lists ignore them) and are not shown.
  Widget _foldersSection(AppLocalizations l10n) {
    final folders = ref.watch(foldersProvider).value ?? const <Folder>[];
    final chosen = _def.folders;
    final known = {for (final f in folders) f.id};
    final shown = chosen.where(known.contains).length;
    void toggle(String id, bool on) => _set(
      _def.copyWith(
        folders: on
            ? [...chosen, id]
            : [
                for (final c in chosen)
                  if (c != id) c,
              ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GroupLabel(l10n.smartListFoldersLabel),
        if (folders.isEmpty)
          Padding(
            padding: _pad,
            child: Text(
              l10n.smartListFoldersNone,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: BhcColors.of(context).muted),
            ),
          )
        else ...[
          Padding(
            padding: _pad,
            child: Text(
              l10n.smartListFoldersSelected(shown),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: BhcColors.of(context).muted),
            ),
          ),
          Padding(
            padding: _pad.copyWith(top: BhcSpacing.xs, bottom: BhcSpacing.xs),
            child: Text(
              l10n.smartListFoldersHint,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: BhcColors.of(context).muted),
            ),
          ),
          for (final f in folders)
            CheckboxListTile(
              key: ValueKey('folder-option-${f.id}'),
              contentPadding: _pad,
              controlAffinity: ListTileControlAffinity.leading,
              secondary: Icon(
                BhcFolderIcons.icon(f.icon),
                color: BhcColors.of(context).listMarker(f.colour),
              ),
              title: Text(f.name),
              value: chosen.contains(f.id),
              onChanged: (on) => toggle(f.id, on ?? false),
            ),
        ],
      ],
    );
  }

  Widget _stateSection(AppLocalizations l10n) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      GroupLabel(l10n.smartListStateLabel),
      Padding(
        padding: _pad,
        child: Wrap(
          spacing: BhcSpacing.sm,
          children: [
            for (final s in SmartListState.values)
              FilterChip(
                label: Text(smartListStateName(l10n, s)),
                selected: _def.states.contains(s),
                onSelected: (on) => _set(
                  _def.copyWith(
                    // Always in the order of the enum.
                    states: [
                      for (final o in SmartListState.values)
                        if (o == s ? on : _def.states.contains(o)) o,
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    ],
  );

  Widget _switchesSection(AppLocalizations l10n) => Column(
    children: [
      SwitchListTile(
        key: const ValueKey('downloaded-only'),
        contentPadding: _pad,
        title: Text(l10n.smartListDownloadedOnly),
        value: _def.downloadedOnly,
        onChanged: (v) => _set(_def.copyWith(downloadedOnly: v)),
      ),
      SwitchListTile(
        key: const ValueKey('include-archived'),
        contentPadding: _pad,
        title: Text(l10n.smartListIncludeArchived),
        value: _def.includeArchived,
        onChanged: (v) => _set(_def.copyWith(includeArchived: v)),
      ),
    ],
  );

  Widget _numberField(
    Key key,
    TextEditingController controller,
    String label,
    ValueChanged<int?> onChanged, {
    int maxLength = 4,
  }) => TextField(
    key: key,
    controller: controller,
    keyboardType: TextInputType.number,
    inputFormatters: [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(maxLength),
    ],
    decoration: InputDecoration(labelText: label),
    onChanged: (t) => onChanged(t.isEmpty ? null : int.parse(t)),
  );

  Widget _durationSection(AppLocalizations l10n) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      GroupLabel(l10n.smartListDurationLabel),
      Padding(
        padding: _pad,
        child: Row(
          children: [
            Expanded(
              child: _numberField(
                const ValueKey('min-minutes'),
                _min,
                l10n.smartListMinMinutes,
                (v) => _set(
                  v == null
                      ? _def.copyWith(clearMinMinutes: true)
                      : _def.copyWith(minMinutes: v),
                ),
              ),
            ),
            const SizedBox(width: BhcSpacing.md),
            Expanded(
              child: _numberField(
                const ValueKey('max-minutes'),
                _max,
                l10n.smartListMaxMinutes,
                (v) => _set(
                  v == null
                      ? _def.copyWith(clearMaxMinutes: true)
                      : _def.copyWith(maxMinutes: v),
                ),
              ),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _optionalNumber({
    required Key switchKey,
    required Key fieldKey,
    required String title,
    required String offLabel,
    required String fieldLabel,
    required int? value,
    required TextEditingController controller,
    required int initial,
    required SmartListDefinition Function(int?) apply,
    int maxLength = 4,
  }) => Column(
    children: [
      SwitchListTile(
        key: switchKey,
        contentPadding: _pad,
        title: Text(title),
        subtitle: value == null ? Text(offLabel) : null,
        value: value != null,
        onChanged: (on) {
          if (on) {
            controller.text = initial.toString();
            _set(apply(initial));
          } else {
            _set(apply(null));
          }
        },
      ),
      if (value != null)
        Padding(
          padding: _pad,
          child: _numberField(
            fieldKey,
            controller,
            fieldLabel,
            (v) => _set(apply(v)),
            maxLength: maxLength,
          ),
        ),
    ],
  );

  Widget _publishedSection(AppLocalizations l10n) => _optionalNumber(
    switchKey: const ValueKey('within-switch'),
    fieldKey: const ValueKey('within-days'),
    title: l10n.smartListPublishedWithin,
    offLabel: l10n.smartListAnyTime,
    fieldLabel: l10n.smartListDaysField,
    value: _def.publishedWithinDays,
    controller: _days,
    initial: _defaultDays,
    apply: (v) => v == null
        ? _def.copyWith(clearPublishedWithinDays: true)
        : _def.copyWith(publishedWithinDays: v),
  );

  Widget _wordsSection(AppLocalizations l10n) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: _pad.copyWith(top: BhcSpacing.lg),
        child: SmartListWordsField(
          key: const ValueKey('include-words-field'),
          inputKey: const ValueKey('include-words'),
          label: l10n.smartListTitleIncludes,
          hint: l10n.smartListWordHint,
          words: _def.includeWords,
          onChanged: (w) => _set(_def.copyWith(includeWords: w)),
        ),
      ),
      Padding(
        padding: _pad.copyWith(top: BhcSpacing.lg),
        child: SmartListWordsField(
          key: const ValueKey('exclude-words-field'),
          inputKey: const ValueKey('exclude-words'),
          label: l10n.smartListTitleExcludes,
          hint: l10n.smartListWordHint,
          words: _def.excludeWords,
          onChanged: (w) => _set(_def.copyWith(excludeWords: w)),
        ),
      ),
    ],
  );

  Widget _sortSection(AppLocalizations l10n) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      GroupLabel(l10n.smartListSortLabel),
      Padding(
        padding: _pad,
        child: Wrap(
          spacing: BhcSpacing.sm,
          children: [
            for (final s in SmartListSort.values)
              ChoiceChip(
                label: Text(smartListSortName(l10n, s)),
                selected: _def.sort == s,
                onSelected: (_) => _set(_def.copyWith(sort: s)),
              ),
          ],
        ),
      ),
    ],
  );

  Widget _limitSection(AppLocalizations l10n) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      GroupLabel(l10n.smartListLimitLabel),
      _optionalNumber(
        switchKey: const ValueKey('limit-switch'),
        fieldKey: const ValueKey('limit-value'),
        title: l10n.smartListLimitLabel,
        offLabel: l10n.smartListNoLimit,
        fieldLabel: l10n.smartListLimitField,
        value: _def.limit,
        controller: _limit,
        initial: _defaultLimit,
        maxLength: 4,
        apply: (v) => v == null
            ? _def.copyWith(clearLimit: true)
            : _def.copyWith(limit: v),
      ),
    ],
  );

  Widget _automationSection(AppLocalizations l10n) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      GroupLabel(l10n.smartListAutomationLabel),
      SwitchListTile(
        key: const ValueKey('auto-download'),
        contentPadding: _pad,
        title: Text(l10n.smartListAutoDownload),
        subtitle: Text(l10n.smartListAutoDownloadHelp),
        value: _def.autoDownload,
        // `keep` is required while auto-download is on and meaningless off.
        onChanged: (on) => _set(
          on
              ? _def.copyWith(
                  autoDownload: true,
                  keep: _def.keep ?? _defaultKeep,
                )
              : _def.copyWith(autoDownload: false, clearKeep: true),
        ),
      ),
      if (_def.autoDownload) _keepPicker(l10n),
      SwitchListTile(
        key: const ValueKey('notify-new'),
        contentPadding: _pad,
        title: Text(l10n.smartListNotifyNew),
        subtitle: Text(l10n.smartListNotifyNewHelp),
        value: _def.notifyNew,
        onChanged: (on) => _set(_def.copyWith(notifyNew: on)),
      ),
    ],
  );

  Widget _keepPicker(AppLocalizations l10n) {
    final keep = (_def.keep ?? _defaultKeep).clamp(1, maxSmartListKeep);
    return Padding(
      padding: _pad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.smartListKeep(keep),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          Slider(
            key: const ValueKey('keep-slider'),
            min: 1,
            max: maxSmartListKeep.toDouble(),
            divisions: maxSmartListKeep - 1,
            value: keep.toDouble(),
            label: '$keep',
            onChanged: (v) => _set(_def.copyWith(keep: v.round())),
          ),
        ],
      ),
    );
  }
}

/// The bottom bar: the problems of the list, then how many episodes match.
class _SummaryBar extends ConsumerWidget {
  const _SummaryBar({required this.definition, required this.issues});

  final SmartListDefinition definition;
  final Set<SmartListIssue> issues;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final count = ref.watch(smartListPreviewProvider(definition)).value;
    final messages = <String>{
      for (final i in SmartListIssue.values)
        if (issues.contains(i)) smartListIssueMessage(l10n, i),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        border: Border(top: BorderSide(color: colors.hairline)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: BhcSpacing.edge,
            vertical: BhcSpacing.md,
          ),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final m in messages)
                  Padding(
                    padding: const EdgeInsets.only(bottom: BhcSpacing.xs),
                    child: Text(
                      m,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
                Text(
                  count == null ? ' ' : l10n.smartListPreview(count),
                  key: const ValueKey('editor-preview'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A colour choice: the marker with a text-coloured ring when selected.
