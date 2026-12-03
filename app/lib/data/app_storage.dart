import 'dart:io';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:path_provider/path_provider.dart';

/// The folder for the app's own files on this device: downloads, transcription
/// models, generated transcripts, the device database on Windows. One rule for
/// every platform, so no caller decides it again.
///
/// It is `getApplicationSupportDirectory()` everywhere except Windows, where
/// that is the Roaming folder (`%APPDATA%`, copied between a user's PCs in a
/// domain). These files are large and belong to this device, so there the
/// same subfolders (`<company>\<product>`, as path_provider names them) live
/// in the local app data folder (`%LOCALAPPDATA%`). If the variables are
/// missing or the folder is not under `%APPDATA%`, the folder path_provider
/// gave is kept.
///
/// [platform], [support] and [environment] replace the platform pieces in
/// tests.
Future<Directory> appDataDirectory({
  TargetPlatform? platform,
  Future<Directory> Function()? support,
  Map<String, String>? environment,
}) async {
  final dir = await (support ?? getApplicationSupportDirectory)();
  if ((platform ?? defaultTargetPlatform) != TargetPlatform.windows) return dir;
  final env = environment ?? Platform.environment;
  final roaming = env['APPDATA'];
  final local = env['LOCALAPPDATA'];
  if (roaming == null || roaming.isEmpty || local == null || local.isEmpty) {
    return dir;
  }
  final prefix = roaming.endsWith(r'\') ? roaming : '$roaming\\';
  final path = dir.path;
  if (!path.toLowerCase().startsWith(prefix.toLowerCase())) return dir;
  final base = local.endsWith(r'\') ? local : '$local\\';
  return Directory('$base${path.substring(prefix.length)}');
}
