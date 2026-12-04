# Pricing for the hosted service: a cost-cover estimate

Input for D4 (licensing and monetization, still **Proposed**). Nothing here is
decided, and no billing code may be written until the maintainer closes D4
(AGENTS.md).

Question from the maintainer (2026-12-03): looking at other podcast apps, and
aiming to **cover costs and little more**, how much should a user pay per year?

## 1. What other podcast apps charge

Prices seen on 2026-12-03 in the Spanish App Store (VAT included) and on the
vendors' websites. Only prices are recorded, nothing else from these products.

| App | Paid plan | Price |
|---|---|---|
| Pocket Casts | Plus | EUR 3.99/month or **EUR 44.99/year** |
| Pocket Casts | Patron (support tier) | EUR 9.99/month or EUR 99.99/year |
| Overcast | Premium | several in-app items: EUR 19.99, 22.99 and 44.99 (the listing does not say which period each one covers) |
| Castro | Plus | EUR 3.99/month, EUR 9.99/quarter or **EUR 24.99/year**; family plan EUR 39.99 |
| Snipd | Premium (AI features) | USD 6.99/month (website) |
| AntennaPod, Apple Podcasts | none | free |

Paid podcast apps sit between about **EUR 20 and 45 a year**; open-source
apps are free.

## 2. What the hosted service costs us

Estimates from the server schema (`server/internal/store/migrations`), not
measured on the live database. Section 5 has the queries to measure it.

### Storage per active user

| Data | Size |
|---|---|
| Subscriptions, settings, folders, smart lists, bookmarks | a few KB |
| Episode states (position, played) | about 0.5-2 MB over the years |
| Listening history (titles, URLs) | about 1 MB per year for a heavy listener |
| Daily listening statistics | about 0.5 MB per year |
| **Plain sync, with indexes** | **about 2-5 MB per year** |
| Generated transcripts (D35: about 50-100 KB per hour of audio, gzip) | 0 for most users; about 50-100 MB per year for someone who transcribes everything; capped today at 100 MiB and 1000 transcripts per user |

Transcripts are the only data that weighs anything. Transcription itself runs
on the user's own Mac or PC, so the server does no heavy computing.

### Growth (assuming 1 in 10 users transcribes heavily)

| Users | Sync database | Transcripts | Rough infrastructure |
|---|---|---|---|
| 1,000 | about 3-5 GB | about 5-10 GB | fits the current small OCI server |
| 10,000 | about 30-50 GB | about 50-100 GB | Postgres on a small server; transcripts moved to object storage through `store.BlobStore` (about USD 2-3/month) |
| 100,000 | about 300-500 GB | about 0.5-1 TB | managed Postgres (about USD 100-300/month) plus object storage (about USD 15-25/month) plus monitoring and backups |

### Fixed yearly costs (estimates)

| Item | Per year |
|---|---|
| Apple Developer Program | about EUR 92 (USD 99) |
| Google Play | USD 25 once |
| Microsoft Store (individual account) | free |
| Domain | about EUR 15 |
| Server | EUR 0-240, depending on whether the OCI instance stays in the free tier |
| Login emails (Resend) | EUR 0 inside the free tier; about EUR 240 on the paid plan |
| Backups and object storage | about EUR 50 |
| **Total** | **about EUR 250-600** |

**Cost per user:** about EUR 0.1-0.6 a year, transcripts included. Running the
service (backups, monitoring, availability, support, GDPR requests) costs more
time than money.

## 3. What reaches the project from one paying user

Assumptions: prices include Spanish VAT of 21% (EU rates range from 17% to
27%); store commission is 15% (the Apple and Google programs for small
developers). Payments on the web would go through a merchant of record that
handles VAT (about 5% plus a fixed fee per payment).

| Price (VAT included) | Net per payer | Payers needed to cover EUR 300-600 |
|---|---|---|
| EUR 9.99/year | about EUR 7 | about 45-90 |
| EUR 12/year ("EUR 1 a month") | about EUR 8.4 | about 35-70 |
| EUR 14.99/year | about EUR 10.5 | about 30-60 |
| EUR 19.99/year | about EUR 14 | about 20-45 |

If sync stays free for everyone and about 10% of users pay, each payer also
carries about EUR 1-5 a year of non-paying users. Every price above still
covers that.

## 4. Suggestion for the maintainer (not a decision)

- **About EUR 12 a year** (or EUR 1.49 a month). Well below Castro and Pocket
  Casts, and easy to explain ("EUR 1 a month").
- **An optional support tier** for people who want to give more (for example
  EUR 30 a year).
- **Charge for what costs or adds something**: a larger transcript quota, more
  devices, the hosted service. Keep **basic sync free**: it is cheap and it is
  what keeps people using the app.
- The project is open source and can be self-hosted, so the paid plan sells
  convenience: not having to run a server.

### To check before deciding

- On iOS, a subscription bought inside the app must use Apple's in-app
  purchase. Rules that allow buying outside the app (EU, United States) change
  often; review them just before launch.
- The meaning of Overcast's EUR 44.99 item (yearly or lifetime) is unknown.
- All storage figures are estimates; measure the real database (section 5).

## 5. Measuring the real database

Run in the Postgres terminal of the Coolify database resource:

```sql
SELECT relname, pg_size_pretty(pg_total_relation_size(relid)) AS total
FROM pg_statio_user_tables
ORDER BY pg_total_relation_size(relid) DESC;

SELECT count(*) FROM users;
```

## Sources

- App Store (Spain) listings, in-app purchase prices, seen 2026-12-03:
  - Pocket Casts: https://apps.apple.com/es/app/pocket-casts-podcast-player/id414834813
  - Overcast: https://apps.apple.com/es/app/overcast-podcast-app/id888422857
  - Castro: https://apps.apple.com/es/app/castro-podcast-app-player/id1080840241
- Castro website: https://castro.fm/
- Snipd pricing: https://www.snipd.com/pricing
- Transcript size per hour of audio: D35 in `docs/product-spec.md`.
- Transcript quota defaults: `docs/architecture.md`, Generated transcripts.
- Microsoft Store individual accounts: `docs/research/desktop-windows-linux.md`, section 4.1.
