import '../../domain/local_files.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/my_files.dart';

/// The accepted formats as shown to the user (`MP3, M4A, ...`): the one list
/// of [localFileExtensions], upper-cased.
String localFileFormatsText() =>
    localFileExtensions.map((e) => e.toUpperCase()).join(', ');

/// The common formats (`MP3, M4A, ...`), the ones named under Add audio and
/// in the empty state, which add "and more" (see `myFilesFormats`).
String localFileCommonFormatsText() =>
    localFileCommonExtensions.map((e) => e.toUpperCase()).join(', ');

/// The message for a file that was not added: a refused extension is named,
/// together with the accepted formats (S11).
String myFilesErrorText(AppLocalizations l10n, MyFilesImportError error) {
  final formats = localFileFormatsText();
  switch (error.failure) {
    case LocalFileImportFailure.unreadable:
      return l10n.myFilesUnreadable(error.name);
    case LocalFileImportFailure.tooLarge:
      return l10n.myFilesTooLarge(error.name);
    case LocalFileImportFailure.unsupported:
      final extension = error.extension;
      return extension == null || localFileExtensions.contains(extension)
          ? l10n.myFilesRefusedContent(error.name, formats)
          : l10n.myFilesRefusedExtension(error.name, extension, formats);
  }
}
