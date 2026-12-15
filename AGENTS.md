# AGENTS.md — BlackholeCast

Instructions for AI coding agents working in this repository. Read this file and everything under `docs/` before making changes.

## Project

BlackholeCast is an open-source podcast player. Flutter client (`app/`), Go sync server (`server/`). Mobile first (iOS, Android); desktop (macOS, Windows, Linux) later from the same codebase.

- `docs/product-spec.md`: MVP requirements (S1–S21) and decisions (D1–D7). The spec is the source of truth.
- `docs/architecture.md`: client packages, sync model, server design, open questions.
- `docs/research/`: studies of other products.

## Decisions

- Decided decisions (marked "Decided" in `docs/product-spec.md`) are not reopened without the maintainer.
- **D4 (licensing and monetization) is decided** (2026-12-04, see `docs/product-spec.md`): app MPL-2.0, server AGPL-3.0, contributions under the DCO (`Signed-off-by` on every commit). Still do not add payment code or store billing until the plans and prices are written down.
- When a new decision is made, record it in `docs/product-spec.md` (and `docs/architecture.md` if technical) in the same change.

## Clean-room rule

We build from ideas and public standards only (RSS, Podcasting 2.0, Podcast Index API, OPML, gpodder API).

- Never copy code, UI text, icons, images, screenshots, names or visual design from another product.
- Never decrypt app binaries or bypass DRM.
- Research findings about other products go in `docs/research/`, written in our own words, with the sources listed.

## REA (Reverse Engineer Anything)

REA is available as the MCP server `rea` (codemode) and the skill `reverse-engineer-anything`.

- Use it only to (1) study the observable behavior and public structure of other apps, under the clean-room rule above, and (2) audit our own release builds before publishing (e.g. `audit_release_exposure` for leaked source maps, credentials or debug files).
- Do not use it during normal feature work unless the task asks for it.

## Conventions

- Code, comments, commit messages and repository docs in English.
- UI strings never hard-coded: ARB files in en, es, ca with ICU plurals (D7). Every new string gets all three translations.
- Every behavior change comes with tests. Before finishing: `flutter analyze`, `flutter test` in `app/`; `go test ./...` in `server/`; `tool/check_swift.sh` when the audio engine plugin changed (macOS only; CI does not run it; the pre-push hook runs it after `git config core.hooksPath tool/git-hooks`).
- API changes start in `server/api/openapi.yaml`; Dart client models are generated from it, not written by hand.
- No ads, trackers or analytics SDKs in the client (S21).
- Minimum OS versions: iOS 16, Android 8 (API 26), macOS 12. When macOS code or plugins changed (macOS only): `flutter build macos --debug --dart-define-from-file=dart_defines.dev.json` in `app/`. Platform-specific services are gated in `app/lib/app/platform_services.dart`.
- `odd/` (tester inbox, ODD task documents, community and marketing drafts) is local working material that holds testers' personal data, so it is never added to this public repository (`.git/info/exclude`). It is its own Git repository, backed up to the private `manelrv/blackholecast-odd`: commit and push inside `odd/` at the end of a working session. Docs may cite `odd/tasks/*.md`; those files are not public.
- Commits: Conventional Commits, one reviewable unit of work each, signed off with `git commit -s` (DCO; CI rejects commits without `Signed-off-by`). See `CONTRIBUTING.md`. Never push, open pull requests or publish to stores without the maintainer's explicit request.
