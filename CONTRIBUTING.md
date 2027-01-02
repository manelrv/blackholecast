# Contributing to BlackholeCast

Thanks for helping. BlackholeCast is an open-source podcast player: a Flutter
client in `app/` and a Go sync server in `server/`.

Before a change of any size, read [`AGENTS.md`](AGENTS.md) and `docs/`:
`docs/product-spec.md` is the source of truth for what the app does, and
decisions marked "Decided" there are not reopened in a pull request. For
anything bigger than a fix, open an issue first.

## Sign your commits (DCO)

Contributions are made under the [Developer Certificate of Origin](https://developercertificate.org):
by signing off you state that you wrote the change or have the right to submit
it under the project's licence. Add the sign-off to every commit:

```sh
git commit -s
```

This adds a `Signed-off-by: Your Name <you@example.com>` line. CI rejects a
pull request if any of its commits (merge commits aside) lacks one. To sign
commits you already made, rebase with `--signoff` onto the base branch and push
again.

## Licences of contributions

Inbound = outbound: your contribution is licensed under the licence of the
directory you change (see [`LICENSE.md`](LICENSE.md)): MPL-2.0 for `app/` and
the other files, AGPL-3.0 for `server/`. There is no separate contributor
licence agreement. The name and logo are not part of that grant
([`TRADEMARKS.md`](TRADEMARKS.md)).

## Clean-room rule

We build from ideas and public standards only (RSS, Podcasting 2.0, the Podcast
Index API, OPML, the gpodder API).

- Never copy code, UI text, icons, images, screenshots, names or visual design
  from another product.
- Never decrypt app binaries or bypass DRM.
- Notes about other products go in `docs/research/`, in your own words, with
  the sources listed.

## Checks to run

Setup and build commands are in the [development guide](docs/development.md).

Every behavior change comes with tests. Before you open a pull request:

- In `app/`: `flutter analyze` and `flutter test`.
- In `server/`: `go test ./...`.
- When the audio engine plugin changed (macOS only): `tool/check_swift.sh`.
- When macOS code or plugins changed (macOS only):
  `flutter build macos --debug --dart-define-from-file=dart_defines.dev.json`
  in `app/`.

Other rules:

- UI strings are never hard-coded: add them to the ARB files in English,
  Spanish and Catalan, with ICU plurals.
- API changes start in `server/api/openapi.yaml`; the Dart client models are
  generated from it.
- No ads, trackers or analytics SDKs in the client.
- No payment or store billing code until the plans and prices are written down.

## Commits and pull requests

- [Conventional Commits](https://www.conventionalcommits.org), one reviewable
  unit of work per commit.
- Code, comments, commit messages and docs in English.
- Keep a pull request to one subject.
- CI runs on every pull request and again on `main` after the merge. Once the
  maintainer turns off Coolify's auto-deploy webhook (the cutover in
  `docs/architecture.md`), production deploys only through a request that the Deploy workflow makes after
  that run passes and only if `server/` or the workflow changed since the commit production runs, or the comparison is uncertain (an app-only or site-only merge skips the deploy only when the comparison from the running commit proves no `server/` or deploy-workflow change; production behind an earlier server change, or an uncertain comparison, deploys; see the doc) (Coolify builds `main` as it is then; see the residual race there).
