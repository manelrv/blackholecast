import 'package:file_picker/file_picker.dart';

import '../../domain/data_import.dart';

/// [DataArchivePicker] over the system document picker (`file_picker`),
/// limited to `.zip` files; a file over [dataImportMaxArchiveBytes] is refused
/// before it is read.
class SystemDataArchivePicker implements DataArchivePicker {
  const SystemDataArchivePicker();

  @override
  Future<List<int>?> pickArchive() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['zip'],
    );
    if (file == null) return null;
    final length = file.lengthSync() ?? await file.length();
    if (length != null && length > dataImportMaxArchiveBytes) {
      throw const DataImportException(DataImportFailure.tooLarge);
    }
    return file.readAsBytes();
  }
}
