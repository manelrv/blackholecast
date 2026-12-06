// iVoox subscriptions -> OPML, entirely in the browser (no network, no storage).
// The user copies their own "subscriptions" page from ivoox.com and pastes it
// here; we read the programme ids and names from the pasted content only.
// Clean-room: written from the public URL shapes of iVoox's pages and feeds.

const FEED_BASE = 'https://feeds.ivoox.com/feed_fg_f1';

// Programme id in the URL shapes we accept: the row's share link, a programme
// page link and a feed address. Account-specific links (suscripciones_jb_*,
// ajx-suscription_*) are deliberately not matched.
const ID_PATTERNS = [
  /ajx-enviar-podcast_p0_(\d+)_1/,
  /_sq_f1(\d+)_1\.html/,
  /feed_fg_f1(\d+)/,
];

const ENTITIES = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ' };

function decodeEntities(s) {
  return s.replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/gi, (m, e) => {
    if (e[0] === '#') {
      const cp = e[1].toLowerCase() === 'x' ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10);
      try { return String.fromCodePoint(cp); } catch { return m; }
    }
    const v = ENTITIES[e.toLowerCase()];
    return v === undefined ? m : v;
  });
}

function clean(s) {
  return decodeEntities(s).replace(/\s+/g, ' ').trim();
}

function textOf(html) {
  return clean(html.replace(/<[^>]*>/g, ' '));
}

function idOf(url) {
  for (const re of ID_PATTERNS) {
    const m = re.exec(url);
    if (m) return m[1];
  }
  return null;
}

function altOf(html) {
  const re = /<img\b[^>]*?\balt\s*=\s*(?:"([^"]*)"|'([^']*)')/gi;
  let m;
  while ((m = re.exec(html))) {
    const alt = clean(m[1] ?? m[2] ?? '');
    if (alt) return alt;
  }
  return '';
}

export function feedUrl(id) {
  return `${FEED_BASE}${id}_filtro_1.xml`;
}

/**
 * Programmes found in pasted content (HTML of a page, or plain text with feed
 * or programme URLs). Returns { programmes: [{ id, name }], duplicates }:
 * deduplicated by id, in order of appearance; `duplicates` counts the repeats
 * dropped. A name falls back to "iVoox <id>" when none is found.
 */
export function parseIvoox(content) {
  const src = typeof content === 'string' ? content : '';
  const found = new Map(); // id -> name ('' while unknown)
  let duplicates = 0;
  const add = (id, name) => {
    if (!found.has(id)) {
      found.set(id, name || '');
    } else {
      duplicates += 1;
      if (name && !found.get(id)) found.set(id, name);
    }
  };

  // Anchors in markup: the name is the link text, an image alt inside it, or
  // (for icon-only links such as a share button) the alt or title link of the
  // same table row / list item.
  const anchor = /<a\b([^>]*)>([\s\S]*?)<\/a>/gi;
  let m;
  while ((m = anchor.exec(src))) {
    const href = /\bhref\s*=\s*(?:"([^"]*)"|'([^']*)')/i.exec(m[1]);
    const id = href ? idOf(decodeEntities(href[1] ?? href[2] ?? '')) : null;
    if (!id) continue;
    let name = textOf(m[2]) || altOf(m[2]);
    if (!name) {
      const before = src.slice(0, m.index);
      const rows = [...before.matchAll(/<(?:tr|li)[\s>]/gi)];
      // Only a row or item still open at the link counts: a closed one
      // belongs to something else.
      const row = rows.length > 0 ? before.slice(rows[rows.length - 1].index) : '';
      if (row && !/<\/(?:tr|li)\s*>/i.test(row)) {
        name = altOf(row);
        if (!name) {
          const links = [...row.matchAll(/<a\b[^>]*>([\s\S]*?)<\/a>/gi)];
          for (let i = links.length - 1; i >= 0 && !name; i--) name = textOf(links[i][1]);
        }
      }
    }
    add(id, name);
  }

  // Bare URLs (plain text, or anything the anchor scan did not reach). Ids
  // already seen through an anchor are not counted twice.
  const seenInAnchors = new Set(found.keys());
  const bare = new RegExp(ID_PATTERNS.map((r) => r.source).join('|'), 'g');
  const bareSeen = new Set();
  // Text only: attribute values (alt, title, data-*) are not URLs to follow.
  const text = src.replace(/<[^>]*>/g, ' ');
  while ((m = bare.exec(text))) {
    const id = m[1] ?? m[2] ?? m[3];
    if (seenInAnchors.has(id)) continue;
    if (bareSeen.has(id)) duplicates += 1;
    else { bareSeen.add(id); add(id, ''); }
  }

  const programmes = [...found].map(([id, name]) => ({ id, name: name || `iVoox ${id}` }));
  return { programmes, duplicates };
}

// Characters XML 1.0 does not allow, even escaped.
const XML_INVALID = /[\u0000-\u0008\u000B\u000C\u000E-\u001F\uFFFE\uFFFF]/g;

function esc(s) {
  return s
    .replace(XML_INVALID, '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

/** OPML 2.0 with one rss outline per programme: [{ id, name }]. */
export function buildOpml(programmes) {
  const lines = programmes.map(
    (p) => `    <outline type="rss" text="${esc(p.name)}" title="${esc(p.name)}" xmlUrl="${esc(feedUrl(p.id))}"/>`,
  );
  return [
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<opml version="2.0">',
    '  <head>',
    '    <title>iVoox subscriptions</title>',
    '  </head>',
    '  <body>',
    ...lines,
    '  </body>',
    '</opml>',
    '',
  ].join('\n');
}

// ---- Page glue (only runs on a page with [data-ivoox]; not in Node). ----

function initPage(root) {
  const $ = (sel) => root.querySelector(sel);
  const box = $('[data-ivoox-paste]');
  const msg = $('[data-ivoox-msg]');
  const result = $('[data-ivoox-result]');
  const list = $('[data-ivoox-list]');
  const count = $('[data-ivoox-count]');
  const all = $('[data-ivoox-all]');
  const none = $('[data-ivoox-none]');
  const download = $('[data-ivoox-download]');
  const d = root.dataset;
  let programmes = [];

  const fill = (tpl, n) => tpl.replace('{n}', String(n));
  const plural = (n, one, other) => fill(n === 1 ? one : other, n);
  const boxes = () => [...list.querySelectorAll('input[type=checkbox]')];

  function refresh() {
    const n = boxes().filter((b) => b.checked).length;
    count.textContent = plural(n, d.selectedOne, d.selectedMany);
    download.textContent = plural(n, d.downloadOne, d.downloadMany);
    download.disabled = n === 0;
  }

  function show(parsed, usedHtml) {
    programmes = parsed.programmes;
    list.textContent = '';
    if (programmes.length === 0) {
      result.hidden = true;
      msg.textContent = usedHtml ? d.errNone : d.errPlain;
      msg.dataset.kind = 'error';
      return;
    }
    for (const p of programmes) {
      const li = document.createElement('li');
      const label = document.createElement('label');
      const input = document.createElement('input');
      input.type = 'checkbox';
      input.checked = true;
      input.value = p.id;
      input.addEventListener('change', refresh);
      label.append(input, ' ', p.name);
      li.append(label);
      list.append(li);
    }
    let text = plural(programmes.length, d.foundOne, d.foundMany);
    if (parsed.duplicates > 0) text += ' ' + plural(parsed.duplicates, d.dupsOne, d.dupsMany);
    msg.textContent = text;
    msg.dataset.kind = 'ok';
    result.hidden = false;
    refresh();
  }

  box.addEventListener('paste', (e) => {
    e.preventDefault();
    const cd = e.clipboardData;
    if (!cd) return;
    const html = cd.getData('text/html');
    const plain = cd.getData('text/plain');
    let parsed = html ? parseIvoox(html) : { programmes: [], duplicates: 0 };
    if (parsed.programmes.length === 0 && plain) parsed = parseIvoox(plain);
    show(parsed, Boolean(html));
    if (parsed.programmes.length > 0) result.scrollIntoView?.({ block: 'nearest' });
  });

  all.addEventListener('click', () => { boxes().forEach((b) => { b.checked = true; }); refresh(); });
  none.addEventListener('click', () => { boxes().forEach((b) => { b.checked = false; }); refresh(); });

  download.addEventListener('click', () => {
    const chosen = new Set(boxes().filter((b) => b.checked).map((b) => b.value));
    const xml = buildOpml(programmes.filter((p) => chosen.has(p.id)));
    const url = URL.createObjectURL(new Blob([xml], { type: 'text/x-opml;charset=utf-8' }));
    const a = document.createElement('a');
    a.href = url;
    a.download = 'blackholecast-ivoox.opml';
    document.body.append(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  });
}

if (typeof document !== 'undefined') {
  const root = document.querySelector('[data-ivoox]');
  if (root) initPage(root);
}
