/**
 * The badge row in the page, shared by the library (frontend) and store (webkit) scripts: draws the pills and runs
 * the two backend steps, cache first, then refresh. [Claude Sonnet 5.5, 2026-12-03]
 */
import { TONE_COLOR, gradientCss, pills, retryDelay } from './view';
import type { View } from './view';
import { ROW_ID } from './selectors';

export type Call = (step: 'gptkdb_view' | 'gptkdb_refresh', appId: number, name: string | undefined) => Promise<View>;

/**
 * Pill styles. Tier gradients come from TONE_GRADIENT in view.ts, so the store pills and the play-bar badge match
 * (ProtonDB's colours, user, 2026-12-03); "pending" is outlined, "none" dark. [Claude Sonnet 5.5, 2026-12-03]
 */
const CSS = `
#${ROW_ID}{display:flex;flex-wrap:wrap;gap:6px;margin:8px 0;font:12px/1.4 "Motiva Sans",Arial,sans-serif}
#${ROW_ID} .gk-pill{display:inline-flex;border-radius:3px;overflow:hidden;cursor:default;text-decoration:none;white-space:nowrap}
#${ROW_ID} a.gk-pill{cursor:pointer}
#${ROW_ID} .gk-head{background:#2a3f5a;color:#c7d5e0;padding:2px 6px}
#${ROW_ID} .gk-text{padding:2px 6px;color:#0e1c25;font-weight:600}
${['native', 't5', 't4', 't3', 't2', 't1'].map((t) => `#${ROW_ID} .${t} .gk-text{background:${gradientCss(t)}}`).join('\n')}
#${ROW_ID} .pending .gk-text{background:transparent;color:${TONE_COLOR.pending};box-shadow:inset 0 0 0 1px ${TONE_COLOR.pending};font-weight:400}
#${ROW_ID} .none .gk-text{background:#1b2229;color:#8f98a0;font-weight:400}
`;

function ensureStyle(doc: Document) {
	if (doc.getElementById(`${ROW_ID}-style`)) return;
	const style = doc.createElement('style');
	style.id = `${ROW_ID}-style`;
	style.textContent = CSS;
	(doc.head ?? doc.documentElement).appendChild(style);
}

/**
 * Replace the row next to `anchor` with the pills for `view`; `where` is after it (library) or before it (store).
 * `open` opens a source's page (the library has to go through Steam to leave the client window).
 * [Claude Sonnet 5.5, 2026-12-03]
 */
export function render(
	doc: Document,
	anchor: Element,
	view: View,
	gameName: string | undefined,
	open?: (url: string) => void,
	where: 'afterend' | 'beforebegin' = 'afterend',
) {
	ensureStyle(doc);
	doc.getElementById(ROW_ID)?.remove();
	const list = pills(view, gameName);
	if (list.length === 0) return;
	const row = doc.createElement('div');
	row.id = ROW_ID;
	for (const p of list) {
		const pill = doc.createElement(p.url ? 'a' : 'span');
		pill.className = `gk-pill ${p.tone}`;
		pill.title = p.tooltip;
		if (p.url) {
			const a = pill as HTMLAnchorElement;
			a.href = p.url;
			a.target = '_blank';
			a.rel = 'noopener noreferrer';
			if (open) {
				const url = p.url;
				a.addEventListener('click', (e) => {
					e.preventDefault();
					open(url);
				});
			}
		}
		const head = doc.createElement('span');
		head.className = 'gk-head';
		head.textContent = p.head;
		const text = doc.createElement('span');
		text.className = 'gk-text';
		text.textContent = p.text;
		pill.append(head, text);
		row.appendChild(pill);
	}
	anchor.insertAdjacentElement(where, row);
}

/**
 * Show the row for one game: cached answer at once, then the refresh, then one more ask after a CrossOver wait.
 * `stillHere` stops drawing once the user has left the page. [Claude Sonnet 5.5, 2026-12-03]
 */
export async function show(opts: {
	doc: Document;
	anchor: () => Element | null;
	call: Call;
	appId: number;
	name?: string;
	stillHere: () => boolean;
	open?: (url: string) => void;
	where?: 'afterend' | 'beforebegin';
	paint?: (anchor: Element, view: View) => void;
	log?: (...a: unknown[]) => void;
}) {
	// `paint` draws something else than the pill row (the library's play-bar tile). [Claude Sonnet 5.5, 2026-12-03]
	const draw = (view: View) => {
		const anchor = opts.anchor();
		if (!anchor || !opts.stillHere()) return;
		if (opts.paint) opts.paint(anchor, view);
		else render(opts.doc, anchor, view, opts.name, opts.open, opts.where);
	};
	try {
		const cached = await opts.call('gptkdb_view', opts.appId, opts.name);
		draw(cached);
		if (!cached.ok || !cached.due || !opts.stillHere()) return;
		const fresh = await opts.call('gptkdb_refresh', opts.appId, opts.name);
		draw(fresh);
		const delay = retryDelay(fresh);
		if (delay !== null) {
			setTimeout(async () => {
				if (!opts.stillHere()) return;
				draw(await opts.call('gptkdb_refresh', opts.appId, opts.name));
			}, delay);
		}
	} catch (e) {
		opts.log?.('badges failed', e);
	}
}
