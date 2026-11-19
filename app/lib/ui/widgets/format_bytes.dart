import 'package:intl/intl.dart';

/// A size for people, in decimal units: `512 B`, `830 KB`, `12.5 MB`,
/// `1.2 GB` (`12,5 MB` in Spanish). The unit letters are the same in every
/// locale; the number follows [locale].
String formatBytes(int bytes, String locale) {
  final whole = NumberFormat('#,##0', locale);
  final tenths = NumberFormat('#,##0.0', locale);
  if (bytes < 1000) return '${whole.format(bytes < 0 ? 0 : bytes)} B';
  if (bytes < 1000000) return '${whole.format(bytes / 1000)} KB';
  if (bytes < 1000000000) return '${tenths.format(bytes / 1000000)} MB';
  return '${tenths.format(bytes / 1000000000)} GB';
}
