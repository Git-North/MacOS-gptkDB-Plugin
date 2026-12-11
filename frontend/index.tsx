/**
 * Library side (Steam's own UI): watches the main window for a game's page, adds a stat tile to the play bar,
 * and draws the plugin's settings page. Selectors are in selectors.ts. [Claude Sonnet 5.5, 2026-12-03]
 */
import { Field, TextField, callable, definePlugin, findClassModule, usePluginConfig } from 'millennium';
import { show } from './badges';
import type { Call } from './badges';
import { TONE_COLOR, TONE_GRADIENT, TONE_SYMBOL, gradientCss, panelCss, tile } from './view';
import type { View } from './view';
import { LIBRARY_APP_ROUTE, LIBRARY_PLAYBAR_MODULE_KEYS, LIBRARY_STATS_SECTION_KEY, LIBRARY_WINDOW_NAME, TILE_ID } from './selectors';

const log = (...a: unknown[]) => console.log('[gptkdb]', ...a);

const viewCall = callable<[{ payload: string }], string>('gptkdb_view');
const refreshCall = callable<[{ payload: string }], string>('gptkdb_refresh');
const defaultsCall = callable<[], string>('gptkdb_defaults');

/** Both backend steps take and return one JSON string (see backend/main.lua). [Claude Sonnet 5.5, 2026-12-03] */
const call: Call = async (step, appId, name) => {
	const fn = step === 'gptkdb_view' ? viewCall : refreshCall;
	return JSON.parse(await fn({ payload: JSON.stringify({ appId, name }) })) as View;
};

function currentAppId(): number | null {
	const path: string | undefined = (window as any).MainWindowBrowserManager?.m_lastLocation?.pathname;
	const m = path?.match(LIBRARY_APP_ROUTE);
	return m ? Number(m[1]) : null;
}

/**
 * The play bar's class module (hash per key name), looked up once it exists. Why cached: Steam's class modules are
 * read once at load, and this runs on every checked frame. [Claude Sonnet 5.5, 2026-12-03]
 */
let playBar: Record<string, string> | null = null;
function playBarClasses(): Record<string, string> | null {
	if (!playBar) playBar = (findClassModule((m: any) => LIBRARY_PLAYBAR_MODULE_KEYS.every((k) => !!m?.[k])) as Record<string, string>) ?? null;
	return playBar;
}

/** The last stats row on the page (a sticky-header copy may come first). [Claude Sonnet 5.5, 2026-12-03] */
function anchorIn(doc: Document): Element | null {
	const hash = playBarClasses()?.[LIBRARY_STATS_SECTION_KEY];
	if (!hash) return null;
	const all = doc.querySelectorAll(`.${hash.split(' ')[0]}`);
	return all[all.length - 1] ?? null;
}

/** Makes an element with inline styles; inline like the ProtonDB store badge, so no stylesheet is needed. [Claude Sonnet 5.5, 2026-12-03] */
function el(doc: Document, tag: string, css: string, text?: string): HTMLElement {
	const e = doc.createElement(tag);
	e.style.cssText = css;
	if (text !== undefined) e.textContent = text;
	return e;
}

const SVG_NS = 'http://www.w3.org/2000/svg';

/**
 * A small score ring with the percentage inside, like the ProtonDB store badge's score ring, cut to 36 px to fit the
 * play bar. Drawn in the verdict's tier gradient, so it matches the circle it replaces. [Claude Sonnet 5.5, 2026-12-03]
 */
function scoreRing(doc: Document, pct: number, color: string, tone: string): HTMLElement {
	const p = Math.max(0, Math.min(100, Math.round(pct)));
	const r = 15;
	const len = 2 * Math.PI * r;
	const wrap = el(doc, 'div', 'position:relative;width:36px;height:36px;flex-shrink:0;');
	wrap.title = `Score ${p}%`;
	const svg = doc.createElementNS(SVG_NS, 'svg');
	svg.setAttribute('width', '36');
	svg.setAttribute('height', '36');
	svg.setAttribute('viewBox', '0 0 36 36');
	const circle = (stroke: string, dash?: string) => {
		const c = doc.createElementNS(SVG_NS, 'circle');
		for (const [k, v] of Object.entries({ cx: '18', cy: '18', r: String(r), fill: 'none', stroke, 'stroke-width': '3' })) c.setAttribute(k, v);
		if (dash) {
			c.setAttribute('stroke-dasharray', `${len}`);
			c.setAttribute('stroke-dashoffset', dash);
			c.setAttribute('stroke-linecap', 'round');
			c.setAttribute('transform', 'rotate(-90 18 18)');
		}
		return c;
	};
	// The arc is the tone's gradient, as on the circle it replaces. [Claude Sonnet 5.5, 2026-12-03]
	let stroke = color;
	const g = TONE_GRADIENT[tone];
	if (g) {
		const id = `gkdb-grad-${tone}`;
		const defs = doc.createElementNS(SVG_NS, 'defs');
		const grad = doc.createElementNS(SVG_NS, 'linearGradient');
		grad.setAttribute('id', id);
		for (const [k, v] of Object.entries({ x1: '0', y1: '0', x2: '1', y2: '1' })) grad.setAttribute(k, v);
		g.forEach((c, i) => {
			const stop = doc.createElementNS(SVG_NS, 'stop');
			stop.setAttribute('offset', String(g.length > 1 ? i / (g.length - 1) : 0));
			stop.setAttribute('stop-color', c);
			grad.appendChild(stop);
		});
		defs.appendChild(grad);
		svg.appendChild(defs);
		stroke = `url(#${id})`;
	}
	svg.append(circle('rgba(255,255,255,0.1)'), circle(stroke, String(len * (1 - p / 100))));
	wrap.append(
		svg,
		el(doc, 'div', `position:absolute;inset:0;display:flex;align-items:center;justify-content:center;font-size:10px;font-weight:bold;color:${color};`, `${p}%`),
	);
	return wrap;
}

/**
 * Draws or replaces the badge at the end of the play bar's stats row, styled after the ProtonDB plugin's store-page
 * badge (dark panel, tier circle with a symbol, bold verdict, small grey line), cut to two lines so it fits the
 * play bar's height. A real score shows as a ring in the circle's place. Hover lists every source; a click opens the verdict's source. [Claude Sonnet 5.5, 2026-12-03]
 */
function paintTile(doc: Document, section: Element, view: View, name: string | undefined) {
	doc.getElementById(TILE_ID)?.remove();
	const t = tile(view, name);
	if (!t) return;
	const color = TONE_COLOR[t.tone] ?? TONE_COLOR.none;
	// An outer slot that takes the row's free space (basis 0, so the row never wraps for it), and the panel inside,
	// as wide as its content up to the slot. Why: at full width the panel pushed itself onto a second line on Halo's
	// page (seen in Steam, 2026-12-03); now the grey line is cut with "…" instead. [Claude Sonnet 5.5, 2026-12-03]
	// Top-aligned at the row's own height, not centred: on some pages (Cyberpunk 2077) Steam's tiles are 96 px tall
	// although the play bar shows only the row's top 46 px, so a centred badge sat low and was cut off (user's
	// screenshot and a layout log, 2026-12-03). [Claude Sonnet 5.5, 2026-12-03]
	const slot = el(doc, 'div', 'flex:1 1 0;min-width:180px;height:100%;max-height:48px;display:flex;align-items:center;align-self:flex-start;margin:0 12px;');
	slot.id = TILE_ID;
	const box = el(
		doc,
		'div',
		'display:flex;align-items:center;gap:10px;min-width:0;max-width:min(100%,420px);padding:3px 12px;box-sizing:border-box;' +
			`background:${panelCss(t.tone)};border-radius:3px;font-family:"Motiva Sans",Arial,sans-serif;` +
			(t.url ? 'cursor:pointer;' : 'cursor:default;'),
	);
	slot.appendChild(box);
	box.title = t.tooltip;
	if (t.url) {
		const url = t.url;
		box.addEventListener('click', () => openExternal(url));
	}
	// Tier gradient in the circle (whole rectangle tinted too, see panelCss), hollow ring while checking, dark dot for no data, as in ProtonDB's legend.
	// [Claude Sonnet 5.5, 2026-12-03]
	const look =
		t.tone === 'pending'
			? `background:transparent;box-shadow:inset 0 0 0 2px ${color};color:${color};`
			: t.tone === 'none'
				? 'background:#0e141b;box-shadow:inset 0 0 0 1px rgba(255,255,255,0.12);color:#8f98a0;'
				: `background:${gradientCss(t.tone)};color:rgba(0,0,0,0.7);`;
	const circle = el(
		doc,
		'div',
		'width:24px;height:24px;border-radius:50%;flex-shrink:0;display:flex;align-items:center;justify-content:center;' +
			'font-size:12px;font-weight:bold;' +
			look,
		TONE_SYMBOL[t.tone] ?? '?',
	);
	const text = el(doc, 'div', 'min-width:0;flex:1 1 auto;overflow:hidden;');
	// Verdict only, no "gptkDB" label in front of it (user, 2026-12-03). [Claude Sonnet 5.5, 2026-12-03]
	const head = el(doc, 'div', 'font-size:14px;font-weight:bold;color:#c6d4df;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;', t.text);
	const sub = el(doc, 'div', 'font-size:11px;color:#8f98a0;margin-top:1px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;', t.subline);
	text.append(head, sub);
	// The ring takes the tier circle's place when the verdict has a real score; never both (user, 2026-12-03).
	// [Claude Sonnet 5.5, 2026-12-03]
	box.append(typeof t.score === 'number' ? scoreRing(doc, t.score, color, t.tone) : circle, text);
	section.appendChild(slot);
}

/** Steam's own name for the app, as on its library page. [Claude Sonnet 5.5, 2026-12-03] */
function appName(appId: number): string | undefined {
	return (window as any).appStore?.GetAppOverviewByAppID?.(appId)?.display_name ?? undefined;
}

/** Opens a source's page in the system browser, since the library window can't follow a link itself. [Claude Sonnet 5.5, 2026-12-03] */
function openExternal(url: string) {
	const sc = (window as any).SteamClient;
	if (sc?.System?.OpenInSystemBrowser) sc.System.OpenInSystemBrowser(url);
	else window.open(url, '_blank');
}

/**
 * Watch one window's document. Each batch of DOM changes is checked at most once per animation frame: route,
 * anchor, and whether the row for this game is already there. Why a MutationObserver: Steam fires no route event
 * a plugin can subscribe to, and polling would run while nothing changes. [Claude Sonnet 5.5, 2026-12-03]
 */
function watch(doc: Document) {
	let shownFor: number | null = null;
	let missingFor: number | null = null;
	// The app whose backend call is still running. Why: until it answers there is no row, so without this every
	// DOM change started another show() (two "library badges" logs per page, seen 2026-12-03). [Claude Sonnet 5.5, 2026-12-03]
	let pendingFor: number | null = null;
	let queued = false;
	const check = () => {
		queued = false;
		const appId = currentAppId();
		if (appId === null) {
			shownFor = null;
			return;
		}
		const anchor = anchorIn(doc);
		if (!anchor) {
			if (missingFor !== appId) log('app page', appId, 'but no stats row found');
			missingFor = appId;
			return;
		}
		const existing = doc.getElementById(TILE_ID);
		// Not moved back to last place when React reorders, unlike protondb-status: two plugins doing that would swap
		// places on every frame. [Claude Sonnet 5.5, 2026-12-03]
		if (shownFor === appId && existing && existing.parentElement === anchor) return;
		if (pendingFor === appId) return;
		if (existing && shownFor !== appId) existing.remove(); // the last game's tile, until this one's answer comes
		shownFor = appId;
		pendingFor = appId;
		const name = appName(appId);
		log('library badges for', appId, name);
		show({
			doc,
			anchor: () => anchorIn(doc),
			call,
			appId,
			name,
			stillHere: () => currentAppId() === appId,
			paint: (section, view) => paintTile(doc, section, view, name),
			log,
		}).finally(() => {
			if (pendingFor === appId) pendingFor = null;
		});
	};
	const observer = new MutationObserver(() => {
		if (queued) return;
		queued = true;
		(doc.defaultView ?? window).requestAnimationFrame(check);
	});
	observer.observe(doc.body, { childList: true, subtree: true });
	check();
}

/** Called for every Steam window; only the main (library) window is watched. [Claude Sonnet 5.5, 2026-12-03] */
function onWindow(ctx: any) {
	const name: string = ctx?.m_strName ?? '';
	const doc: Document | undefined = ctx?.m_popup?.document;
	if (!LIBRARY_WINDOW_NAME.test(name) || !doc?.body) return;
	if ((doc as any).__gptkdbWatched) return;
	(doc as any).__gptkdbWatched = true;
	log('watching window', name);
	watch(doc);
}

const SETTINGS: { key: string; label: string; description: string; min: number; max: number; fallback?: number }[] = [
	{ key: 'refetch_days', label: 'Refetch after (days)', description: 'Ask the sources again after this many days, even without a game update.', min: 1, max: 365, fallback: 7 },
	{ key: 'keep_months', label: 'Keep cached games (months)', description: 'Games whose page you have not opened for this long are removed from the cache.', min: 1, max: 120, fallback: 6 },
	{ key: 'crossover_delay_s', label: 'CrossOver request delay (seconds)', description: 'Least time between two requests to CodeWeavers (their robots.txt asks for 100). 0 turns it off.', min: 0, max: 3600, fallback: 100 },
];
const SOURCES = [
	{ id: 'steam', name: 'Steam (has a macOS version)' },
	{ id: 'agw', name: 'AppleGamingWiki' },
	{ id: 'crossover', name: 'CrossOver (CodeWeavers)' },
	{ id: 'fex', name: 'FEX-Emu wiki' },
	{ id: 'protondb', name: 'ProtonDB' },
];

/**
 * The plugin's page in Millennium's plugin list: three numbers and a priority per source. Millennium has no
 * declared settings, so this form is the settings UI (checked 2026-12-03). [Claude Sonnet 5.5, 2026-12-03]
 */
function SettingsPage() {
	const React = (window as any).SP_REACT;
	const [config, setConfig] = usePluginConfig<Record<string, number>>();
	const [defaults, setDefaults] = React.useState({} as Record<string, number>);
	React.useEffect(() => {
		defaultsCall()
			.then((s: string) => setDefaults(JSON.parse(s).priorities ?? {}))
			.catch(() => {});
	}, []);
	const field = (key: string, label: string, description: string, min: number, max: number, fallback?: number) => {
		const value = config?.[key] ?? fallback;
		return (
			<TextField
				key={key}
				label={label}
				description={description}
				mustBeNumeric
				rangeMin={min}
				rangeMax={max}
				value={value === undefined ? '' : String(value)}
				onChange={(e: any) => {
					const n = Number(e.target.value);
					if (e.target.value !== '' && Number.isFinite(n) && n >= min && n <= max) setConfig(key, Math.floor(n));
				}}
			/>
		);
	};
	return (
		<>
			{SETTINGS.map((s) => field(s.key, s.label, s.description, s.min, s.max, s.fallback))}
			<Field
				label="Source priorities"
				description="Higher numbers go first, and the highest source with data gives the overall verdict. 0 hides a source. Defaults depend on your system."
			/>
			{SOURCES.map((s) => field(`priority_${s.id}`, s.name, `Default here: ${defaults[s.id] ?? '…'}`, 0, 1000, defaults[s.id]))}
		</>
	);
}

export default definePlugin(() => {
	const millennium = (window as any).Millennium;
	// One line per load and per page, so a real-Steam test can see where it stops (webhelper_js.txt).
	// [Claude Sonnet 5.5, 2026-12-03]
	log('frontend loaded; window hook', typeof millennium?.AddWindowCreateHook);
	millennium?.AddWindowCreateHook?.(onWindow);
	return {
		title: 'MacOS gptkDB',
		icon: <span>Mac</span>,
		content: <SettingsPage />,
	};
});
