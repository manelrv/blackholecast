import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The platform keychain, configured once for everything the app keeps in it
/// (feed logins, account tokens).
///
/// Android: a value that cannot be decrypted (e.g. after a restore) must
/// throw, not be wiped and read as "nothing stored" (the plugin's default
/// resets the storage). iOS: readable after the first unlock, because
/// background work runs while the phone is locked. macOS: the file-based
/// login keychain (`usesDataProtectionKeychain: false`), which needs no
/// `keychain-access-groups` entitlement and so no paid developer team; entries
/// are still encrypted by the system and, with the sandbox, private to the app.
const keychainStorage = FlutterSecureStorage(
  aOptions: AndroidOptions(resetOnError: false),
  iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  mOptions: MacOsOptions(usesDataProtectionKeychain: false),
);
