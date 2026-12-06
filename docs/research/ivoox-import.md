# Importing from iVoox (research, 2026-12-06)

Question: can a BlackholeCast user bring their iVoox subscriptions and per-episode state (played, position, likes, lists, history) into the app? Research from public sources only, no account access, no reverse engineering (see the clean-room rule in AGENTS.md). Written in our own words; sources at the end.

## Summary

- iVoox offers no official export of subscriptions (no OPML export) and no "download my data" button that we could find in its help centre.
- Every iVoox programme with public content has a public RSS feed, so subscriptions can always be rebuilt feed by feed. Example checked on 2026-12-06: Carne de Videoclub, `https://feeds.ivoox.com/feed_fg_f142809_filtro_1.xml` (older `http://` and `www.ivoox.com` forms redirect there with 301).
- Episode state (played, position, history, likes, lists) exists in the user's iVoox account ("Continuar escuchando", library history, lists), but no public source says it can be exported. The only legitimate route to it is the user's GDPR right of access and portability (articles 15 and 20): the user asks iVoox for a copy and imports the file. What that copy contains is unknown until someone requests it.
- Unofficial clients exist that read subscriptions, lists and progress through the session of a logged-in user. iVoox's terms forbid scripts, robots and handing the password to third parties, so a feature built on the user's credentials or on scraping logged-in pages is not acceptable for this project.

## Options

| Option | What it brings | Legality / risk | UX |
| --- | --- | --- | --- |
| A. Follow programmes by their RSS (paste an iVoox programme link or feed) | Subscriptions only | Fine: public feeds, no credentials. iVoox's terms ask anyone offering its RSS to users to inform them of iVoox's own terms | Manual, one by one |
| B. Import the file of a GDPR copy (art. 15/20) | Whatever iVoox includes; possibly subscriptions, history, positions, likes, lists | Fine: the user exercises their own right and gives us the file | One request by email, wait up to a month, then one import |
| C. A script the user runs in their own browser on "Mis suscripciones" to produce an OPML (public gist from 2020) | Subscriptions only | Conflicts with the terms (scripts); fragile; not something we ship | Technical users only |
| D. Log in to iVoox from our app / scrape logged-in pages | Everything the account shows | Conflicts with the terms (password not transferable, no scripts or robots) and with our privacy promise | Best UX, not acceptable |

## Matching episode state to feeds (for option B)

iVoox audio URLs in feeds carry an episode id (`…_mf_<id>_feed_1.mp3`); episode pages use `…_rf_<id>_1.html`. If a GDPR copy lists episodes by id, page URL or title, the importer can match them to feed items by that id in the enclosure URL, falling back to title and date. Not verified against a real export.

## Content without a public feed

Paid "exclusive for fans" episodes are delivered through a personal private feed the supporter generates in "Mis apoyos" (only when the creator enables it); that feed can be added to any podcast app, BlackholeCast included. Whether iVoox Originals or other content lack public RSS was not verified.

## Recommendation

1. Ask iVoox for a GDPR copy from a real account (draft below) and design the importer from the actual file.
2. Make following an iVoox programme from its page link work smoothly (option A) while we wait.
3. Do not build C or D.

GDPR request draft (to legal@ivoox.com, from the account's email):

> Asunto: Solicitud de acceso y portabilidad de datos (arts. 15 y 20 RGPD)
>
> Hola. Soy titular de la cuenta de iVoox asociada a esta dirección de correo. En virtud de los artículos 15 y 20 del RGPD, solicito una copia de todos mis datos personales, en un formato estructurado, de uso común y lectura mecánica (por ejemplo JSON o CSV), incluyendo en particular: mis suscripciones a programas, mi historial de escucha, las posiciones de reproducción guardadas, los episodios marcados como escuchados, mis "me gusta", mis listas y "Escuchar más tarde". Quedo a la espera de su respuesta en el plazo de un mes previsto en el artículo 12.3. Gracias.

## Sources (accessed 2026-12-06)

- iVoox legal terms and privacy policy: https://legal.ivoox.com (sections 2 and 3: RSS notice obligation; no scripts, robots or crawlers; password personal and non-transferable). Summary of the 2023 terms update: quieroserpodcaster.com, 2023-07-24.
- iVoox help: adding a podcast by URL, https://ivoox.zendesk.com/hc/es-es/articles/115004202605 (updated 2026-10-01); private feeds for supporters, https://ivoox.zendesk.com/hc/es-es/articles/34468204470545 (2025-04-25); "Continuar escuchando" (2026-06-16).
- iVoox creators help: finding a programme's RSS feed (ivooxpodcasters.zendesk.com, article 34434649330833).
- iVoox blog: library with history, lists and podmarks (2023-04-14); private feeds (2025-05-13).
- Public unofficial tools (not used, not copied): a 2020 browser-console gist that turns "Mis suscripciones" into OPML; ivoox-cli (reads lists, favourites, subscriptions and progress with the user's session cookies); node-ivoox; ivoox_client.
- GDPR articles 12.3, 15 and 20.
