import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/opml/opml_exporter.dart';
import '../../data/opml/opml_parser.dart';
import '../../domain/opml_files.dart';
import '../../domain/podcast_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/opml_import_controller.dart';
import '../../state/providers.dart';
import 'opml_import_screen.dart';

/// Import entry point (S4): choose a file, read it, open the preview.
/// Problems with the file are shown in a snackbar.
Future<void> startOpmlImport(BuildContext context, WidgetRef ref) async {
  final List<int>? bytes;
  try {
    bytes = await ref.read(opmlFilePickerProvider).pickFile();
  } catch (e) {
    if (context.mounted) showOpmlImportError(context, e);
    return;
  }
  if (bytes == null || !context.mounted) return;
  await openOpmlImport(context, ref, bytes);
}

/// A file opened with the app from outside: the same preview as the picker's,
/// or the error the file deserves.
Future<void> openOpenedOpmlFile(
  BuildContext context,
  WidgetRef ref,
  OpenedOpmlFile file,
) async {
  final bytes = file.bytes;
  if (bytes == null) {
    showOpmlImportError(
      context,
      file.failure == OpenedOpmlFailure.tooLarge
          ? const OpmlParseException(OpmlParseErrorKind.tooLarge)
          : file.failure,
    );
    return;
  }
  await openOpmlImport(context, ref, bytes);
}

/// Parses [bytes] and opens the import preview; problems are shown in a
/// snackbar.
Future<void> openOpmlImport(
  BuildContext context,
  WidgetRef ref,
  List<int> bytes,
) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  final repository = ref.read(podcastRepositoryProvider);
  void show(String message) =>
      messenger.showSnackBar(SnackBar(content: Text(message)));

  try {
    final feeds = parseOpml(bytes);
    if (feeds.isEmpty) {
      show(l10n.opmlNoPodcastsFound);
      return;
    }
    final subscribed = {
      for (final p in await ref.read(subscriptionsProvider.future))
        normalizeFeedUrl(p.feedUrl),
    };
    await navigator.push<void>(
      MaterialPageRoute(
        builder: (_) => OpmlImportScreen(
          controller: OpmlImportController(
            repository: repository,
            feeds: feeds,
            subscribed: subscribed,
            states: ref.read(episodeStateRepositoryProvider),
            coverPreloader: ref.read(coverPreloaderProvider),
            resolveFeed: ref.read(feedPageFinderProvider).resolveIvoox,
          ),
        ),
      ),
    );
  } on OpmlParseException catch (e) {
    show(_parseError(l10n, e.kind));
  }
}

/// Shows why a file could not be read as an import: the parse error of an
/// [OpmlParseException], else the generic read error.
void showOpmlImportError(BuildContext context, Object? error) {
  final l10n = AppLocalizations.of(context);
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        error is OpmlParseException
            ? _parseError(l10n, error.kind)
            : l10n.opmlErrorRead,
      ),
    ),
  );
}

String _parseError(AppLocalizations l10n, OpmlParseErrorKind kind) =>
    switch (kind) {
      OpmlParseErrorKind.tooLarge => l10n.opmlErrorTooLarge,
      OpmlParseErrorKind.notOpml => l10n.opmlErrorNotOpml,
    };

/// Export entry point (S5): the active subscriptions as an OPML file in the
/// system share sheet. [context] is the tapped widget, used to anchor the
/// share popover on large screens.
Future<void> exportOpmlSubscriptions(
  BuildContext context,
  WidgetRef ref,
) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  void show(String message) =>
      messenger.showSnackBar(SnackBar(content: Text(message)));

  final box = context.findRenderObject();
  final origin = box is RenderBox && box.hasSize
      ? () {
          final topLeft = box.localToGlobal(Offset.zero);
          return ShareOrigin(
            topLeft.dx,
            topLeft.dy,
            box.size.width,
            box.size.height,
          );
        }()
      : null;

  final podcasts = await ref.read(subscriptionsProvider.future);
  if (podcasts.isEmpty) {
    show(l10n.opmlExportEmpty);
    return;
  }
  final now = DateTime.now();
  try {
    await ref
        .read(fileSharerProvider)
        .shareFile(
          fileName: opmlFileName(now),
          bytes: utf8.encode(buildOpml(podcasts, now: now)),
          mimeType: 'text/x-opml',
          origin: origin,
        );
  } catch (_) {
    show(l10n.opmlExportFailed);
  }
}
