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
/// domain). These files are large and belong to this device, so there it is
/// `getApplicationCacheDirectory()`: path_provider_windows resolves it from
/// the OS local app data known folder (`FOLDERID_LocalAppData`), with the same
/// `<company>\<product>` subfolders as the support one. No environment
/// variable is read, so a missing or mismatched one never falls back to
/// Roaming.
///
/// [platform], [support] and [cache] replace the platform pieces in tests.
Future<Directory> appDataDirectory({
  TargetPlatform? platform,
  Future<Directory> Function()? support,
  Future<Directory> Function()? cache,
}) {
  if ((platform ?? defaultTargetPlatform) == TargetPlatform.windows) {
    return (cache ?? getApplicationCacheDirectory)();
  }
  return (support ?? getApplicationSupportDirectory)();
}
