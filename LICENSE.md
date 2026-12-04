# Licences

BlackholeCast is open source. Which licence applies depends on the directory:

| Path | Licence | Text |
| --- | --- | --- |
| `app/` (the Flutter client) | [Mozilla Public License 2.0](https://www.mozilla.org/MPL/2.0/) | [`app/LICENSE`](app/LICENSE) |
| `server/` (the Go sync server) | [GNU Affero General Public License 3.0](https://www.gnu.org/licenses/agpl-3.0.html) | [`server/LICENSE`](server/LICENSE) |
| Everything else: `docs/`, `design/`, `tool/`, `packaging/`, `.github/`, the root files | MPL-2.0, the same as the app | [`app/LICENSE`](app/LICENSE) |

Everything outside `app/` and `server/` is documentation, design material and
tooling for the app, so it follows the app's licence. The server is the only
part under the AGPL: if you run a modified server for other people over a
network, you must offer them its source.

## Notices

We do not put a licence header in every source file. MPL-2.0 allows the notice
to live in a `LICENSE` file in the directory, and `app/LICENSE` and
`server/LICENSE` are those files.

## Third-party code

Code we vendor keeps its own licence and its own licence file:

| Path | Licence |
| --- | --- |
| `app/packages/whisper_engine/third_party/whisper.cpp/` (whisper.cpp and ggml) | MIT, `LICENSE` in that directory |
| `app/third_party/just_audio/` (just_audio with a patched Android side) | MIT, `LICENSE` in that directory |
| `app/assets/fonts/space_grotesk/` (Space Grotesk font) | SIL Open Font License 1.1, `OFL.txt` in that directory |

Dependencies that we do not vendor (pub packages, Go modules) are used under
their own licences.

## Name and logo

The name "BlackholeCast" and the logo are not licensed by any of the licences
above. See [`TRADEMARKS.md`](TRADEMARKS.md).

## Contributions

Contributions are licensed under the licence of the directory they change
(inbound = outbound) and need a DCO sign-off. See
[`CONTRIBUTING.md`](CONTRIBUTING.md).
