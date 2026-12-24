# Google Play Data safety

The answers for Play Console > App content > Data safety, in the order the console asks them. **The maintainer enters them in Play Console**; nothing here is submitted automatically.

Source of truth: the published privacy policy (`site/privacy/`, last updated 2026-12-23) and the code. If the policy, the code or the App Store answers (`store/README.md`, `app/*/Runner/PrivacyInfo.xcprivacy`) change, change this file in the same commit and update the console. All must say the same thing.

Privacy policy URL (Play Console > App content > Privacy policy; one URL per store listing language, the same pages the App Store uses in `store/app-store/<locale>/privacy_url.txt`):

- en-US (default): https://blackholecast.com/privacy/
- es-ES: https://blackholecast.com/es/privacidad/
- ca: https://blackholecast.com/ca/privadesa/

The app also links the policy from Settings > About (in the user's language), which Play requires.

## 1. Data collection and security (overview)

| Console question | Answer | Why |
|---|---|---|
| Does your app collect or share any of the required user data types? | **Yes** | The optional sync account stores the email, synced activity and content on our server, and podcast searches reach our server (section 2). |
| Is all of the user data collected by your app encrypted in transit? | **Yes** | Every call to our API (`https://api.blackholecast.com`) is HTTPS only: the account API base URL is https-only in code (`docs/architecture.md`, account API). Only data collected by us counts here; user-initiated requests to podcast hosts are not collected data. |
| Which methods of account creation does your app support? | **Username and other authentication** (not "Username and password"); if the console offers "Other", it fits too | Sign-in is an email address and a one-time code, no password (policy: "With an account (sync)"). Re-check the options the console shows. |
| Do you provide a way for users to request that their data be deleted? | **Yes** | In the app (Settings > Account > Delete account) and by email to hola@blackholecast.com (deleted within 30 days). |
| Delete account URL (shown when the above is Yes and the app has accounts) | https://blackholecast.com/privacy/#delete-account | The policy section "Deleting your BlackholeCast account" has that anchor, covers the in-app and without-the-app routes, and says what is deleted and what stays. |
| Can users request that some of their data is deleted without deleting their account? | **No** | The policy offers deleting the whole account (and a general rights channel by email), but the app has no way to delete only some synced data on the server short of deleting the account. Answer Yes only if that is added. |
| Independent security review (optional) | **No** | None done. |
| Committed to follow the Play Families Policy | Not applicable | The app is not aimed at children under 14 (policy, "Children"). |

## 2. Data types

Play lists each type with: **collected**, **shared**, **processed ephemerally**, **required or optional**, and **purposes**. Anything not listed below: select **not collected**.

Sharing is **No** for every type except **In-app search history**, which is **shared with Apple** (iTunes Search, below). Reasons:

- Our service providers (Oracle Cloud Infrastructure, Cloudflare, Lettermint) process data for us only to run the service. Play excludes transfer to a service provider that processes it on our behalf from "sharing".
- Direct requests the user starts, from their device, to podcast hosts (feeds, episodes, covers), iVoox, the radio broadcasters' streams and logos, Hugging Face (model download) and GitHub (block status file) are the user-initiated exemption: the user asked the app to fetch from that site, and we receive none of it. They also send no account data.
- **iTunes Search is declared as sharing** (maintainer, 2026-12-24, T22): every podcast search goes from the device to Apple's iTunes Search at the same time as to our server, and Apple receives the search text and the IP address (policy: "Podcast search"). Apple is not our service provider, and the search screen does not name Apple, so we do not rely on the user-initiated exemption for it.
- Nothing is sold, no ads, no data brokers (policy, "What we never do").

### Personal info

| Type | Collected | Shared | Ephemeral | Required / optional | Purposes | Why |
|---|---|---|---|---|---|---|
| Email address | **Yes** | **No** | No | **Optional** (only if the user signs in) | App functionality; Account management | Sign-in code and account (policy: "We store: your email address"). Linked to the account by definition. |
| Name, user IDs, address, phone number, race and ethnicity, political or religious beliefs, sexual orientation, other info | Not collected | | | | | Never asked. |

### App activity

| Type | Collected | Shared | Ephemeral | Required / optional | Purposes | Why |
|---|---|---|---|---|---|---|
| App interactions | **Yes** | **No** | No | **Optional** (synced only with an account) | App functionality | Subscriptions, playback progress and played status, queue, history, listening statistics, archived episodes, playback settings, favourite radio stations and the last station played, synced to the account (policy: "The data you sync"). Without an account none of it leaves the device. |
| In-app search history | **Yes** | **Yes** (Apple, iTunes Search) | **No** | **Required** to use podcast search and live radio search (the user can use the app without searching, or add a podcast by pasting its address) | App functionality | Podcast searches also go from the device to Apple's iTunes Search, which receives the search text and the IP address; we do not control how long Apple keeps them, so the type is not declared ephemeral. The search text goes to our server, which keeps recent searches and their results only in memory for a few minutes to answer repeated searches faster; never written to disk or logs, not tied to an account or a device (policy: "Podcast search"). S14. |
| Other user-generated content | **Yes** | **No** | No | **Optional** (synced only with an account) | App functionality | Bookmark notes, folder and smart-list names and the text of transcripts the user generates (audio never leaves the device), synced to the account. |
| Web browsing history, installed apps, other actions | Not collected | | | | | |

### Device or other IDs

| Type | Collected | Shared | Ephemeral | Required / optional | Purposes | Why |
|---|---|---|---|---|---|---|
| Device or other IDs | **Yes** | **No** | No | **Optional** (created for sync; sent only with an account) | App functionality | A random identifier each installation creates for itself (not the hardware id, not the advertising id), stored with each synced item so devices can tell which change is newest (policy: "A random identifier"). |

### Types not collected

Location, financial info, health and fitness, messages, photos and videos, audio files (on-device transcription never uploads audio; "My files" stay on the device), files and docs, calendar, contacts, web browsing, and app info and performance (crash logs, diagnostics, performance): **not collected**. The app has no ads, no analytics and no crash-reporting SDK (S21).

## 3. Things that are not declared, and why

- **IP addresses.** Our server uses IP addresses only in memory to limit request rates; they are never written to disk or logs (policy: "Logs and security"). Play's definition of collection covers data sent off the device that we keep or use for the app; a transient in-memory rate limit that is never stored or linked is not declared. Cloudflare and Oracle Cloud, as providers carrying the traffic, see IPs on our behalf. Revisit if IPs ever get logged. (Flagged below.)
- **"Report a problem"** opens a draft in the user's own mail app with a diagnostic block (app version, platform, language, sync state) the user can read and edit; the app sends nothing by itself, so it is a user-composed email, not data collected by the app.
- **App platform and build number** sent on each API request: the server keeps only the highest build per platform, nothing about the user or device, so it is not personal data.
- **Share links and Podcast Index submission** carry only public information about a podcast, episode or station (no account, no device); no user data.
- **Sign-in email the user typed** is kept as typed, with a hash of the code, for up to about 25 hours (even with no account) to check the code and limit requests; it is the email address, already declared above.
- **Backups** (Cloudflare, EU, 14 days) hold the same data already declared; they do not add types.

## 4. Check before you submit

1. Re-read `site/privacy/index.html` (all three languages) and compare each row above.
2. App Store answers (`store/README.md`) say the same: same types, same linking, same "search history is not tied to the user".
3. Each answer in Play Console matches this file; keep the console's data safety preview and the policy URL in sync.

## 5. Answers the maintainer should confirm

- **Purposes of the email.** It is also used to check sign-in codes and limit how many codes one address can receive. Declared as App functionality and Account management only; add "Fraud prevention, security, and compliance" if you read that limit as a security purpose.
- **Search history "required".** Marked required because server search needs the text; the user can avoid it by not searching. Mark optional if you prefer.
- **Search history "ephemeral".** In-memory cache of a few minutes, never persisted. Play's definition (processed in memory, kept no longer than needed to serve the request) fits a short cache only loosely.
- **Deleting some data without deleting the account: No.** Change if the app or a documented process offers it.
- **IP addresses not declared** (section 3). Transient, in-memory, never stored.
- **Account creation method** wording depends on the console's current options.
