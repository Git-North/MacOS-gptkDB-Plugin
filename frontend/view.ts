/**
 * What the badge row shows, from the backend's answer, without any DOM, so it runs under `node --test`.
 * "No data" stays "No data", never a bad rating (plan note). [Claude Sonnet 5.5, 2026-12-03]
 */

export type Badge = {
	source: string;
	name: string;
	state: 'ok' | 'none' | 'error' | 'pending';
	tier?: number;
	tier_name?: string;
	label?: string;
	title?: string;
	url?: string;
	exact?: boolean;
	details?: string[];
	fetched_at?: number;
	due?: string;
	wait?: number;
};

export type View = {
	ok: boolean;
	appId?: number;
	name?: string;
	badges?: Badge[] | Record<string, never>;
	overall?: { source: string; name: string; tier: number; tier_name: string; label: string; score?: number; via?: string };
	due?: boolean;
	error?: string;
};

export type Pill = { key: string; head: string; text: string; tone: string; tooltip: string; url?: string };

/** Tone per tier, 5 best; "none" for no data. [Claude Sonnet 5.5, 2026-12-03] */
export function tone(tier?: number): string {
	return tier && tier >= 1 && tier <= 5 ? `t${tier}` : 'none';
}

/**
 * Tone for a rating with its label: "native" for a top rating reached natively (AGW "Native: Perfect", ProtonDB
 * "Native"), else the tier. Why only at the top: a "Native: Playable" in gradient would look better than it is.
 * [Claude Sonnet 5.5, 2026-12-03]
 */
export function toneOf(tier?: number, label?: string): string {
	return tier === 5 && /^Native\b/.test(label ?? '') ? 'native' : tone(tier);
}

/**
 * The rating's text as shown: a native top rating is just "Native", since native is already the best tier and
 * "Native: Perfect" says it twice (user, 2026-12-03). [Claude Sonnet 5.5, 2026-12-03]
 */
export function shownLabel(tier: number | undefined, label: string | undefined): string | undefined {
	return toneOf(tier, label) === 'native' ? 'Native' : label;
}

function when(seconds?: number): string {
	if (!seconds) return '';
	return new Date(seconds * 1000).toISOString().slice(0, 10);
}

/**
 * Badges as a list; Lua's JSON turns an empty list into `{}`, which counts as none.
 * [Claude Sonnet 5.5, 2026-12-03]
 */
export function badgesOf(view: View): Badge[] {
	return Array.isArray(view.badges) ? view.badges : [];
}

/** One pill per source, the overall verdict first when there is one. [Claude Sonnet 5.5, 2026-12-03] */
export function pills(view: View, gameName?: string): Pill[] {
	const out: Pill[] = [];
	if (!view.ok) return out;
	if (view.overall) {
		out.push({
			key: 'overall',
			head: 'Verdict',
			text: view.overall.tier_name,
			tone: tone(view.overall.tier),
			tooltip: `From ${view.overall.name}, the highest-priority source with data: ${view.overall.label}`,
		});
	}
	for (const b of badgesOf(view)) {
		const lines: string[] = [];
		let text: string;
		if (b.state === 'ok') text = shownLabel(b.tier, b.label) ?? b.tier_name ?? '?';
		else if (b.state === 'pending') text = b.wait ? 'Waiting' : 'Checking…';
		else text = 'No data';
		if (b.state === 'error') lines.push(`${b.name} could not be reached; will try again.`);
		if (b.state === 'pending' && b.wait) lines.push(`Asked again in ${Math.ceil(b.wait)} s (CrossOver request delay).`);
		if (b.title) {
			lines.push(b.exact ? `Matched by Steam app id: ${b.title}` : `Matched by name: ${b.title}`);
			if (!b.exact && gameName && b.title !== gameName) lines.push(`(this page: ${gameName})`);
		}
		for (const d of b.details ?? []) lines.push(d);
		if (b.fetched_at) lines.push(`Checked ${when(b.fetched_at)}`);
		out.push({
			key: b.source,
			head: b.name,
			text,
			tone: b.state === 'ok' ? toneOf(b.tier, b.label) : b.state === 'pending' ? 'pending' : 'none',
			tooltip: lines.join('\n') || (b.state === 'none' ? `${b.name} has no entry for this game.` : b.name),
			url: b.url,
		});
	}
	return out;
}

/**
 * Milliseconds until the row should ask the backend again (a source waiting out the CrossOver delay), or null.
 * [Claude Sonnet 5.5, 2026-12-03]
 */
export function retryDelay(view: View): number | null {
	let wait: number | null = null;
	for (const b of badgesOf(view)) if (b.wait && b.wait > 0) wait = Math.max(wait ?? 0, b.wait);
	return wait === null ? null : Math.ceil(wait) * 1000 + 1000;
}

/**
 * Colour per tone, after ProtonDB's tier colours as the user showed them (2026-12-03): 5 platinum blue, 4 gold,
 * 3 silver, 2 bronze, 1 red; "pending" is drawn as a hollow ring and "none" as a dark dot, so these two are
 * their outline and mark colours. Used by the play-bar badge and the store pills. [Claude Sonnet 5.5, 2026-12-03]
 */
export const TONE_COLOR: Record<string, string> = {
	t5: '#6cc4f0',
	t4: '#cfb53b',
	t3: '#a8a9ad',
	t2: '#cd7f32',
	t1: '#e74c3c',
	native: '#61bb46',
	pending: '#8f98a0',
	none: '#566069',
};

/**
 * Gradient stops per tone, light to dark in the tier's own colour, for the circles, ring arcs and store pills. Why
 * gradients: the user asked for every logo in its colour's gradient (2026-12-03). Native is the old Macintosh
 * rainbow instead (green, yellow, orange, red, purple, blue; user, 2026-12-03), drawn as stripes. Only the
 * colours, not the logo. Pending and none have none (outline and dark dot). [Claude Sonnet 5.5, 2026-12-03]
 */
export const TONE_GRADIENT: Record<string, string[]> = {
	native: ['#61bb46', '#fdb827', '#f5821f', '#e03a3e', '#963d97', '#009ddc'],
	t5: ['#b3e5ff', '#3a9fd6'],
	t4: ['#f4df72', '#a88c1c'],
	t3: ['#e6e7ea', '#7c7d82'],
	t2: ['#eba566', '#9a571c'],
	t1: ['#ff8576', '#b02e26'],
};

/** Tones drawn as hard stripes, top to bottom, rather than a smooth blend. [Claude Sonnet 5.5, 2026-12-03] */
const STRIPED = new Set(['native']);

/** CSS for a tone's gradient, or its flat colour when it has none. [Claude Sonnet 5.5, 2026-12-03] */
export function gradientCss(tone: string, angle = 135): string {
	const g = TONE_GRADIENT[tone];
	if (!g) return TONE_COLOR[tone] ?? TONE_COLOR.none;
	if (STRIPED.has(tone)) {
		const w = 100 / g.length;
		const stops = g.map((c, i) => `${c} ${+(i * w).toFixed(2)}% ${+((i + 1) * w).toFixed(2)}%`);
		return `linear-gradient(180deg,${stops.join(',')})`;
	}
	return `linear-gradient(${angle}deg,${g.join(',')})`;
}

/**
 * The badge rectangle's background: the tone's colours as a soft tint over Steam's dark panel, strongest on the
 * left by the circle and fading out to the right, so the text stays readable. Native's rainbow runs across the
 * whole rectangle. [Claude Sonnet 5.5, 2026-12-03]
 */
export function panelCss(tone: string): string {
	const g = TONE_GRADIENT[tone];
	if (!g) return 'rgba(0,0,0,0.2)';
	if (STRIPED.has(tone)) return `linear-gradient(90deg,${g.map((c) => `${c}4d`).join(',')}),rgba(0,0,0,0.25)`;
	return `linear-gradient(90deg,${g[0]}55,${g[g.length - 1]}26 60%,${g[g.length - 1]}0d),rgba(0,0,0,0.25)`;
}

/**
 * Icon in the circle for every state: ProtonDB's tier symbols for 5..1, plus an ellipsis while sources are still
 * being asked and a dash when none has data (the user asked for icons on all circles). [Claude Sonnet 5.5, 2026-12-03]
 */
export const TONE_SYMBOL: Record<string, string> = { native: '✦', t5: '✦', t4: '★', t3: '●', t2: '◆', t1: '✕', pending: '…', none: '–' };

export type Tile = { text: string; tone: string; subline: string; tooltip: string; url?: string; score?: number };

/**
 * The library's play-bar badge: the overall verdict, a small line with the verdict's source and the other sources
 * that answered, its 0-100 score for the ring (ProtonDB's own only), every source in the tooltip, and a click to the verdict's source. Why this shape: the user wants
 * the ProtonDB store badge's look in the play bar's stats row (2026-12-03), where two short lines fit. Sources with
 * no data stay out of the small line (tooltip only) to keep it short. Null when there is nothing to show.
 * [Claude Sonnet 5.5, 2026-12-03]
 */
export function tile(view: View, gameName?: string): Tile | null {
	const list = pills(view, gameName);
	if (list.length === 0) return null;
	const sources = list.filter((p) => p.key !== 'overall');
	const tooltip = sources.map((p) => `${p.head}: ${p.text}`).join('\n');
	const others = (skip?: string) =>
		sources.filter((p) => p.key !== skip && p.text !== 'No data').map((p) => `${p.head}: ${p.text}`);
	if (view.overall) {
		const o = view.overall;
		const best = sources.find((p) => p.key === o.source);
		// When AGW pointed at CrossOver, its line is replaced by that note, so CrossOver isn't listed twice.
		// [Claude Sonnet 5.5, 2026-12-03]
		const line = o.via
			? [o.via, ...others(o.source).filter((x) => !x.startsWith('AppleGamingWiki:'))]
			: [`via ${o.name}`, ...others(o.source)];
		return {
			text: shownLabel(o.tier, o.label) ?? o.label,
			tone: toneOf(o.tier, o.label),
			subline: line.join(' · '),
			tooltip: `${tooltip}\n\nVerdict from ${o.name}${o.via ? ` (${o.via})` : ''}`,
			url: best?.url,
			score: o.score,
		};
	}
	const waiting = badgesOf(view).some((b) => b.state === 'pending');
	return { text: waiting ? 'Checking…' : 'No data', tone: waiting ? 'pending' : 'none', subline: others().join(' · ') || 'No source knows this game', tooltip };
}
