/// Whether [guid] is an http(s) URL with `user@` or `user:password@` in its
/// authority. A feed without episode identifiers uses the audio URL as the
/// GUID, so a private feed's login can end up inside it (S8 of
/// `odd/tasks/build-22.md`).
///
/// Such an episode keeps its identity on the device but is never sent to the
/// server (sync) or shared (links), and the data export replaces its GUID with
/// an opaque marker. The server has the same rule in Go
/// (`guidHasUserInfo` in `server/internal/httpapi`).
bool guidHasUserInfo(String guid) => _userInfo.hasMatch(guid);

/// The scheme is matched in ASCII only (no Unicode case folding): `httpſ://`
/// is not http, here or in Go.
final _userInfo = RegExp(r'^[Hh][Tt][Tt][Pp][Ss]?://[^/?#]*@');
