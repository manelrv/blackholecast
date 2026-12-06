import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parseIvoox, buildOpml, feedUrl } from './ivoox-import.js';

const fixture = readFileSync(new URL('./test-fixtures/ivoox-subscriptions.html', import.meta.url), 'utf8');

test('share links in a subscriptions page give id and name', () => {
  const { programmes, duplicates } = parseIvoox(fixture);
  assert.deepEqual(programmes, [
    { id: '42809', name: 'CARNE DE VIDEOCLUB' },
    { id: '153358', name: 'TDC - Tiempo de Culto' },
    { id: '20398', name: 'Fallo de sistema' },
  ]);
  assert.equal(duplicates, 0);
});

test('account-specific links are never kept', () => {
  const opml = buildOpml(parseIvoox(fixture).programmes);
  assert.ok(!opml.includes('suscripciones_jb'));
  assert.ok(!opml.includes('ajx-suscription'));
  assert.equal(opml.match(/<outline /g).length, 3);
});

test('programme page links with link text or image alt', () => {
  const html = `<ul>
    <li><a href="https://www.ivoox.com/podcast-carne-videoclub_sq_f142809_1.html">Carne &amp; Videoclub</a></li>
    <li><a href="/podcast-fallo-sistema_sq_f120398_1.html"><img src="x.jpg" alt="Fallo de sistema"></a></li>
  </ul>`;
  assert.deepEqual(parseIvoox(html).programmes, [
    { id: '42809', name: 'Carne & Videoclub' },
    { id: '20398', name: 'Fallo de sistema' },
  ]);
});

test('plain text with feed and programme URLs falls back to the id as name', () => {
  const text = [
    'https://feeds.ivoox.com/feed_fg_f142809_filtro_1.xml',
    'https://www.ivoox.com/podcast-tdc_sq_f1153358_1.html',
  ].join('\n');
  assert.deepEqual(parseIvoox(text).programmes, [
    { id: '42809', name: 'iVoox 42809' },
    { id: '153358', name: 'iVoox 153358' },
  ]);
});

test('duplicates are removed and counted, keeping the first position', () => {
  const html = fixture + fixture;
  const { programmes, duplicates } = parseIvoox(html);
  assert.equal(programmes.length, 3);
  assert.equal(programmes[0].id, '42809');
  assert.equal(duplicates, 3);
  const text = 'feed_fg_f11 feed_fg_f12 feed_fg_f11';
  const t = parseIvoox(text);
  assert.deepEqual(t.programmes.map((p) => p.id), ['1', '2']);
  assert.equal(t.duplicates, 1);
});

test('a name found later replaces the id fallback of a duplicate', () => {
  const html = '<a href="x_sq_f17_1.html"></a> <a href="y_sq_f17_1.html">Seven</a>';
  assert.deepEqual(parseIvoox(html).programmes, [{ id: '7', name: 'Seven' }]);
});

test('nothing recognised gives an empty list', () => {
  for (const input of ['', 'hello world', '<a href="https://example.com/">x</a>', '<a href="https://www.ivoox.com/suscripciones_jb_5_1.html">A</a>', undefined]) {
    assert.deepEqual(parseIvoox(input), { programmes: [], duplicates: 0 });
  }
});

test('feed rule', () => {
  assert.equal(feedUrl('42809'), 'https://feeds.ivoox.com/feed_fg_f142809_filtro_1.xml');
});

test('OPML is OPML 2.0 with escaped names', () => {
  const opml = buildOpml([{ id: '9', name: `Tom & "Jerry" <live> it's` }]);
  assert.ok(opml.startsWith('<?xml version="1.0" encoding="UTF-8"?>\n<opml version="2.0">'));
  assert.ok(opml.includes(
    '<outline type="rss" text="Tom &amp; &quot;Jerry&quot; &lt;live&gt; it&apos;s" title="Tom &amp; &quot;Jerry&quot; &lt;live&gt; it&apos;s" xmlUrl="https://feeds.ivoox.com/feed_fg_f19_filtro_1.xml"/>',
  ));
  assert.ok(opml.endsWith('</opml>\n'));
});

test('OPML drops characters XML cannot hold', () => {
  const opml = buildOpml([{ id: '1', name: 'a\u0000b\u0008c' }]);
  assert.ok(opml.includes('text="abc"'));
});

test('entities in names are decoded once', () => {
  const html = '<a href="ajx-enviar-podcast_p0_5_1.html">A &amp;amp; B &#233; &#x41;</a>';
  assert.equal(parseIvoox(html).programmes[0].name, 'A &amp; B é A');
});

test('a nameless share link does not borrow a title from a closed item', () => {
  const html = '<ul><li><img alt="Unrelated"></li></ul>' +
    '<p><a href="/ajx-enviar-podcast_p0_20_1.html"></a></p>';
  assert.deepEqual(parseIvoox(html), {
    programmes: [{ id: '20', name: 'iVoox 20' }],
    duplicates: 0,
  });
});

test('feed-like text in image metadata is not a feed URL', () => {
  const html = '<img alt="Note: feed_fg_f1773">';
  assert.deepEqual(parseIvoox(html), { programmes: [], duplicates: 0 });
});
