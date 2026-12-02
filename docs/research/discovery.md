# Discovery study: BlackholeCast Phase 4 ("find")

Status: study for D22 phase 4, 2026-12-02. Read-only research; decisions follow in `docs/product-spec.md`.

Sources: repo files as cited (`path:line`), Podcast Index docs and spec repo, Podcasting 2.0 specs, and vendor blogs. Not verified this session: how Overcast, Castro, AntennaPod, Podcast Addict and Fountain do discovery. Those points rely on the existing `docs/research/podcast-apps-study.md`.

## 1. Current state

**What Discover is today:** a name search, nothing more.

- **Client.** The Search tab's "Discover" filter and group call a `SearchRepository` (`app/lib/domain/search_service.dart:70`). The implementations are `ServerSearchRepository` (our server, 8 s timeout) with `ItunesSearchRepository` as fallback (`app/lib/data/search/fallback_search_repository.dart:4`, `itunes_search_repository.dart:7`).
- The directory is asked only when the user types a query. It is debounced and runs after the local results (`unified_search_controller.dart:13`, `search_service.dart:207-222`). A directory failure never throws; it shows in the UI.
- There is no browse, no trending, no categories, no "similar" and no recommendations in the client.
- **Podcasting 2.0 tags.** `podcast:funding` is parsed, along with transcript, chapters, season and episode. `trailer` appears only as `EpisodeType.trailer` (`feed_parser.dart:162`). Nothing parses `podroll`, `soundbite`, `person`, `recommendations` or `location`.

**Endpoints used:**

| Endpoint (ours) | Upstream | Cache / limits |
|---|---|---|
| `GET /v1/search/podcasts?q&limit` (1–50, default 20) | Podcast Index `search/byterm?q&max` | In-memory answer cache, 5 min TTL, 500 entries, key = lowercased query + limit. Rate limit 30/min per client IP (IPv6 per /64). Query max 200 runes. Queries are never logged. 503 when keys are unset. |
| `POST /v1/podcasts/submit` | Podcast Index `add/byfeedurl` (write key) | In-memory 24 h cache, 10 000 entries. |
| iTunes fallback (client direct) | `itunes.apple.com/search` | None; no key. Apple sees the device IP. |

Server search is a stateless proxy. There is no trending, categories or language filter, and no storage of search history. Source: `server/internal/httpapi/search.go`, `server/internal/podcastindex/client.go` (only `search/byterm`, `podcasts/byfeedurl`, `add/byfeedurl`), `server/cmd/blackholecast-server/main.go:287-308`.

**Docs.** D10 says only discovery uses third parties, behind a replaceable interface, and lists a future option: build our own index from Podcast Index data dumps (`docs/product-spec.md` D10). D22 phase 4 is "find (discovery)". The roadmap (`docs/architecture.md` §6, item 4) names: trending and categories from Podcast Index, episode search across podcasts, podcast:person pages, podroll recommendations, local recommendations from the library, and "similar podcasts". S21 forbids trackers and analytics.

## 2. What Podcast Index offers

Authentication: four headers (`User-Agent`, `X-Auth-Date`, `X-Auth-Key`, `Authorization` = SHA-1 of key+secret+date). Source: https://api.podcastindex.org/developer_docs (the docs page at https://podcastindex-org.github.io/docs-api/ renders empty for our fetcher).

Endpoints from the official collection (https://github.com/Podcastindex-org/docs-api/blob/master/Postman%20Docs/PodcastIndex.postman_collection.json) and the OpenAPI sources (`api_src/root.yaml`):

- **`/podcasts/trending`**: `max`, `since`, `lang`, `cat`, `notcat` (category by name or ID). The best fit for "trends by category/language".
- **`/categories/list`**: category IDs and names, for a picker.
- **`/recent/episodes`**, **`/recent/feeds`**, **`/recent/newfeeds`**, **`/recent/newvaluefeeds`**, **`/recent/data`** (by index discovery date), **`/recent/soundbites`**: "what's new" and episode highlights.
- **`/episodes/random`**: random pick, useful for a "surprise me" card.
- **`/episodes/live`**: live items; niche.
- **`/podcasts/bymedium?medium=`** (podcast, music, video, audiobook, …): filter the directory to podcasts.
- **`/podcasts/bytag`**, **`/search/byperson?q=`** (person search, for person pages), **`/podcasts/byguid`**, **`/podcasts/batch/byguid`**, **`/podcasts/dead`**.
- **`/value/*`** (value-for-value splits): useful later, not for discovery now.
- **`similar`** is a parameter on `search/byterm` and `search/bytitle` ("prioritizes title matches"), not a separate similar-shows endpoint (`api_src/components/parameters/similar.yaml`). Do not promise "similar shows" from Podcast Index alone.
- There is no documented recommendations endpoint.

**Rate limits and caching.** Podcast Index applies rate limiting and answers 429 (https://github.com/Podcastindex-org/docs-api/issues/30, updated May 2026). I did not find published numbers. Plan: cache trending and categories for at least 1 h (categories 24 h), key by `lang`+`cat`+`max`, keep per-IP limits on our endpoint, and ask the maintainer for a key quota before launch. Podcast Index asks clients to identify themselves in `User-Agent` (our server already does: `BlackholeCast-server/<version>`).

**Phase-3 caution.** D10's future index option (data dumps) removes the runtime dependency. It is a larger project (L) and not needed for trending via the API.

## 3. Podcasting 2.0 tags for discovery

| Tag | What it does | Status in app | Use for us |
|---|---|---|---|
| `podcast:podroll` (`<podcast:remoteItem feedGuid feedUrl title>`) | Creator's "shows you might like" (https://podcasting2.org/docs/podcast-namespace/tags/podroll). Recommended for the feed's own channel. | Not parsed | Best creator-curated, tracker-free recommendation. Show on the podcast page. Use `feedUrl` directly; resolve GUID-only items via Podcast Index `podcasts/byguid` (through our server). |
| `podcast:recommendations` | Proposal v1.0, 2021-08-31: a JSON file of recommended podcasts, episodes or soundbites, per language or topic (https://github.com/Podcastindex-org/podcast-namespace/blob/main/proposal-docs/recommendations/recommendations.md). | Not parsed | Adoption unverified. Only parse if apps in the Podcasting 2.0 list support it. Otherwise Phase-5 candidate. |
| `podcast:soundbite` (`startTime`, `duration`, title) | Highlight clips of an episode, for previews and "highlights" (https://podcasting2.org/docs/podcast-namespace/tags/soundbite). | Not parsed | "Highlighted single episodes": show soundbites in episode rows and as a Discover card. Check that the audio URL is the episode's enclosure. |
| `podcast:trailer` | Trailer episodes with `pubdate`, `url`, `type`, season. | Parsed as `EpisodeType.trailer` only | Show "Trailer" badge; a Discover card for trailers of new shows. |
| `podcast:person` | People in the show or episode, with role, image and link (`podcasts.podcastindex.org` spec). | Not parsed | Person pages: list the person's other shows via Podcast Index `search/byperson`. Medium effort. |
| `podcast:location` | Location of the show or episode. | Not parsed | Optional "local" browse; low priority, privacy neutral. |

Parser effort: `podroll`, `trailer` and `soundbite` are S each (new fields on `Podcast` / `Episode`, drift migration, tests). `person` is M (table). Feed fields are public; parsing adds no network calls.

## 4. How leading apps do discovery

- **Pocket Casts.** Discover tab with Featured, Trending (Top 100), Popular, "You Might Like" (from your listening), "Loved by listeners of" (what similar users like), and "If you like" (metadata similarity). Each podcast has a "You Might Like" tab that also shows creator-curated recommendations. Source: https://blog.pocketcasts.com/2025/05/29/recommendations/ (May 2025); https://support.pocketcasts.com/knowledge-base/subscribing-to-podcasts/; https://automattic.design/2025/08/15/smarter-more-open-podcasting-with-pocket-casts/ (Aug 2025: podroll recommendations, "Because you follow…", "Loved by listeners of…" from listener activity).
- **Apple Podcasts.** Personalized recommendation sections on Listen Now based on shows you already listen to (since iOS 15, Sep 2021). Source: https://www.engadget.com/apple-personalized-recommendations-podcasts-104032273.html. Current curation is server-side and opaque.
- **Spotify.** Editorial and algorithmic shelves, daily mixes, video podcasts (Partner Program). Source: local study `docs/research/podcast-apps-study.md` (Spotify newsroom links there).
- **Overcast, Castro, AntennaPod, Podcast Addict, Fountain.** The local study records them as lighter on discovery: Overcast and Castro lean on search and a directory; AntennaPod has no central recommendations; Fountain focuses on value-for-value and creator discovery. Not re-verified here; cite the study.

Patterns to take:
1. Creator-curated first (podroll), then behaviour-based ("because you follow"), then trends by category.
2. Every shelf explains itself ("Because you follow X").
3. Trending is a pre-computed, cached list, not personal data.

## 5. Privacy-preserving options

**A. On-device (no new data leaves the device).**
- "Because you follow X": rank candidates by category and language overlap with the user's subscriptions. Needs category data per subscription (from feeds, or Podcast Index lookup once and cache).
- "If you like X": podroll of X (feed data), then category overlap with X's own metadata.
- Podcast Index trending filtered locally by the user's languages and categories. Fetch once per day, store locally, filter offline.
- Recent-episode highlights from subscriptions: episodes with soundbites or trailers.

Cost: client-only, no identifiers, works offline with cached data, fits D10 and S21.

**B. Server-side aggregates (needs an explicit decision).**
- Co-subscription counts across users ("Loved by listeners of X"). Our server already holds synced subscriptions per account, so this is possible, but it breaks the current design principle that the server stores only each user's own state (`docs/architecture.md`).
- If done: opt-in (off by default, its own switch); count only pairs of podcast GUIDs; publish only pairs with at least k distinct accounts (k ≥ 20 suggested); no per-user output; aggregate job runs server-side on a schedule; delete raw inputs after the job; document in the privacy policy (D4 still open). Differential privacy noise is an option, but k-threshold is enough for a first version.
- Recommendation: defer until the maintainer decides; it is the only option that needs cross-user data.

**C. No new data collection at all.** Podroll, trailers, soundbites, trending by category with the user's own language and category settings, and the existing search proxy. These are the first slice.

## 6. Ranked candidate features

Effort: S (days), M (1–2 weeks), L (several weeks). Value is my judgment.

| # | Feature | Effort | Value | Privacy | Dependencies |
|---|---|---|---|---|---|
| 1 | **Podroll on the podcast screen** ("Shows this creator recommends"). Parse `podcast:remoteItem`, use `feedUrl`, open or subscribe. | S (parse) + S (UI) | High | Creator-chosen; no new data | Feed parser, `Podcast` model, drift migration, l10n in en/es/ca |
| 2 | **Trending browse** (Discover → Browse): `GET /v1/discover/trending?lang&cat&max` and `GET /v1/discover/categories`, cached 1 h / 24 h; filtered by the user's languages and categories on-device. | M | High | Coarse request keyed by lang/category; no user identity | OpenAPI first (AGENTS.md), server handler with cache, PI key quota |
| 3 | **Soundbites and trailers** on episode rows and in Discover ("Highlights"). | S (parse) + S–M (UI) | Medium–high | None | Feed parser; soundbite audio = enclosure |
| 4 | **"Because you follow X"** (local, from subscriptions' categories and language, applied to cached trending and podroll). | M | High | On-device | Feature 2 (cached trending), category data |
| 5 | **"If you like X"** on a podcast: podroll first, then Podcast Index search with the show's title keywords or categories (through our search proxy). | M | Medium | Query goes to our server, same as search; no account link | Feature 1; search endpoint |
| 6 | **Person pages** (`podcast:person` + `search/byperson`). | M | Medium | Name query to our server | Parser; person table |
| 7 | **New shows** (`recent/newfeeds`) and **new value feeds** shelf. | S | Low–medium | Coarse request | Feature 2 pattern |
| 8 | **Recommendations JSON** (`podcast:recommendations`). | M | Unknown | None | Only if adoption is confirmed |
| 9 | **Co-subscription aggregate** ("Loved by listeners of"). | L | High for mature catalogue | Needs opt-in, k-threshold, a privacy decision | Sync data on server, D4 privacy policy, new endpoint |
| 10 | **Own index from Podcast Index data dumps** (D10 future option). | L | Medium (independence) | Removes runtime dependency | Data pipeline; not for Phase 4 |

**Suggested first slice (about 2–3 weeks, one reviewable PR each):**
1. Parse `podcast:remoteItem` podroll and show "Shows this creator recommends" on the podcast screen (feature 1). No server changes.
2. Add `GET /v1/discover/trending` and `GET /v1/discover/categories` (feature 2): OpenAPI first, handler with cache and rate limit, tests with a fake searcher.
3. Discover → Browse screen with category and language chips, filtered on-device (feature 2 client part). Each new string in en, es and ca.
4. Soundbites and trailers (feature 3) if time allows.

Feature 4 follows once the trending cache exists. Features 5 and up wait for the maintainer.

**Decisions for the maintainer before building:**
- Accept a server endpoint that proxies trending and categories (keeps the Podcast Index key off the device, consistent with D10). Recommended.
- Podcast Index rate-limit quota for our key.
- Whether co-subscription aggregates (feature 9) are in scope, and at what opt-in and k-threshold; this also needs D4 and the privacy policy.
- Whether to keep `podcast:recommendations` on the roadmap given unclear adoption.

## Uncertainties

- Podcast Index rate limits: not found; 429 confirmed by a public issue.
- The Podcast Index docs site renders empty for our fetcher; endpoint details come from the Postman collection and the OpenAPI sources in `docs-api`.
- Podcasting 2.0 adoption of `podcast:recommendations` and `podcast:person` among apps: not checked here.
- Overcast, Castro, AntennaPod, Podcast Addict and Fountain: relied on `docs/research/podcast-apps-study.md`; not re-verified.