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
/// Linux: libsecret, which talks to a Secret Service on the session bus (GNOME
/// Keyring or KWallet); `LinuxOptions` has nothing to configure. Without one
/// (a bare window manager, a container) or with a locked keyring the plugin
/// answers with a `PlatformException`, never a crash: a stored feed login then
/// reads as unavailable (the feed asks to sign in again), a new login cannot
/// be saved, and the account session reads as unreadable (`AccountUnreadable`)
/// without being deleted.
const keychainStorage = FlutterSecureStorage(
  aOptions: AndroidOptions(resetOnError: false),
  iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  mOptions: MacOsOptions(usesDataProtectionKeychain: false),
);
