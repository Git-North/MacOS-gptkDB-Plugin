// The badge row's content from backend answers, no browser. Run: node --test tests/view.test.ts
// If these fail, the row shows a wrong rating or calls missing data bad. [Claude Sonnet 5.5, 2026-12-03]
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { pills, retryDelay, tone, toneOf, badgesOf, tile, gradientCss, panelCss } from '../frontend/view.ts';

const answer: any = {
	ok: true,
	appId: 1145360,
	name: 'Hades',
	overall: { source: 'agw', name: 'AppleGamingWiki', tier: 5, tier_name: 'Great', label: 'Rosetta 2: Perfect' },
	badges: [
		{ source: 'agw', name: 'AppleGamingWiki', state: 'ok', tier: 5, label: 'Rosetta 2: Perfect', title: 'Hades', exact: false, url: 'https://a', details: ['Rosetta 2: Perfect'], fetched_at: 1796313600 },
		{ source: 'crossover', name: 'CrossOver', state: 'pending', wait: 42.5 },
		{ source: 'fex', name: 'FEX-Emu', state: 'none' },
		{ source: 'protondb', name: 'ProtonDB', state: 'error' },
	],
};

test('verdict first, then each source in the order given', () => {
	const p = pills(answer, 'Hades');
	assert.deepEqual(p.map((x) => x.key), ['overall', 'agw', 'crossover', 'fex', 'protondb']);
	assert.equal(p[0].text, 'Great');
	assert.equal(p[0].tone, 't5');
});

test('no data is "No data" in grey, never a low rating', () => {
	const p = pills(answer, 'Hades');
	assert.equal(p[3].text, 'No data');
	assert.equal(p[3].tone, 'none');
	assert.equal(p[4].text, 'No data');
	assert.match(p[4].tooltip, /could not be reached/);
});

test('tooltip names the matched title and how it matched', () => {
	const p = pills(answer, 'Hades');
	assert.match(p[1].tooltip, /Matched by name: Hades/);
	assert.match(p[1].tooltip, /Checked 2026-12-/);
	assert.equal(p[1].url, 'https://a');
	const other = pills({ ...answer, badges: [{ ...answer.badges[0], title: 'Hades II' }] }, 'Hades');
	assert.match(other[1].tooltip, /this page: Hades/);
});

test('a CrossOver wait asks again after it', () => {
	assert.equal(retryDelay(answer), 44000);
	assert.equal(retryDelay({ ok: true, badges: [] }), null);
	assert.equal(pills(answer)[2].text, 'Waiting');
});

test("Lua's empty list arrives as {} and counts as no badges; failed answers draw nothing", () => {
	assert.deepEqual(badgesOf({ ok: true, badges: {} }), []);
	assert.deepEqual(pills({ ok: false, error: 'x' }), []);
	assert.equal(tone(0), 'none');
	assert.equal(tone(3), 't3');
});

// If this fails, the play-bar tile shows the wrong verdict or lists the sources wrongly. [Claude Sonnet 5.5, 2026-12-03]
test('play-bar badge: verdict, short source line without no-data sources, full tooltip, link', () => {
	const t = tile(answer, 'Hades')!;
	assert.equal(t.text, 'Rosetta 2: Perfect');
	assert.equal(t.tone, 't5');
	assert.equal(t.url, 'https://a');
	assert.equal(t.subline, 'via AppleGamingWiki · CrossOver: Waiting');
	assert.match(t.tooltip, /^AppleGamingWiki: Rosetta 2: Perfect\nCrossOver: Waiting\nFEX-Emu: No data\nProtonDB: No data/);
	assert.equal(tile({ ...answer, overall: undefined }, 'Hades')!.text, 'Checking…');
	assert.equal(tile({ ...answer, overall: undefined }, 'Hades')!.tone, 'pending');
	assert.equal(pills(answer, 'Hades')[2].tone, 'pending');
	const cx = tile({
		...answer,
		overall: { source: 'crossover', name: 'CrossOver', tier: 4, tier_name: 'Good', label: 'CrossOver: 4 stars', via: 'AppleGamingWiki says CrossOver' },
		badges: [answer.badges[0], { source: 'crossover', name: 'CrossOver', state: 'ok', tier: 4, label: '4 stars', url: 'https://c' }, answer.badges[3]],
	})!;
	assert.equal(cx.subline, 'AppleGamingWiki says CrossOver');
	assert.equal(cx.score, undefined);
	assert.equal(cx.url, 'https://c');
	assert.equal(tile({ ok: true, badges: {} }), null);
	assert.equal(tile({ ok: false }), null);
});

// If this fails, a native top rating loses its gradient, or a weaker native rating looks like a top one.
// [Claude Sonnet 5.5, 2026-12-03]
test('native tone only for a top rating reached natively', () => {
	assert.equal(toneOf(5, 'Native: Perfect'), 'native');
	assert.equal(toneOf(5, 'Native'), 'native');
	assert.equal(toneOf(4, 'Native: Playable'), 't4');
	assert.equal(toneOf(5, 'Rosetta 2: Perfect'), 't5');
	assert.equal(pills({ ok: true, badges: [{ source: 'protondb', name: 'ProtonDB', state: 'ok', tier: 5, label: 'Native' }] })[0].tone, 'native');
	// shown as just "Native"; a weaker native rating keeps its full label
	const nat: any = { ok: true, overall: { source: 'agw', name: 'AppleGamingWiki', tier: 5, tier_name: 'Great', label: 'Native: Perfect' },
		badges: [{ source: 'agw', name: 'AppleGamingWiki', state: 'ok', tier: 5, label: 'Native: Perfect' }] };
	assert.equal(tile(nat)!.text, 'Native');
	assert.equal(pills(nat)[1].text, 'Native');
	assert.equal(pills({ ok: true, badges: [{ source: 'agw', name: 'AppleGamingWiki', state: 'ok', tier: 4, label: 'Native: Playable' }] })[0].text, 'Native: Playable');
});

// If this fails, a tier loses its gradient, or pending/no data get a tier's colour. [Claude Sonnet 5.5, 2026-12-03]
test('every tier and native has a gradient; pending and none do not', () => {
	for (const t of ['t5', 't4', 't3', 't2', 't1']) {
		assert.match(gradientCss(t), /^linear-gradient\(135deg,#[0-9a-f]{6},#[0-9a-f]{6}\)$/);
		assert.match(panelCss(t), /^linear-gradient\(90deg,/);
	}
	// native: six hard stripes, the old Macintosh rainbow, green on top and blue at the bottom
	assert.equal(gradientCss('native').match(/#[0-9a-f]{6} [\d.]+% [\d.]+%/g)?.length, 6);
	assert.match(gradientCss('native'), /^linear-gradient\(180deg,#61bb46 0% 16.67%,/);
	assert.match(gradientCss('native'), /#009ddc 83.33% 100%\)$/);
	assert.match(panelCss('native'), /^linear-gradient\(90deg,#61bb464d,/);
	assert.equal(gradientCss('none'), '#566069');
	assert.equal(panelCss('pending'), 'rgba(0,0,0,0.2)');
});
