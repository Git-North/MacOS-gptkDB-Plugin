/**
 * Store side: Millennium injects this into Steam's own web pages (store pages are webviews, not part of the library
 * UI; checked 2026-12-03). On a game's store page it adds the same badge row. Selectors are in
 * frontend/selectors.ts. [Claude Sonnet 5.5, 2026-12-03]
 */
import { callable } from 'millennium';
import { show } from '../frontend/badges';
import type { Call } from '../frontend/badges';
import type { View } from '../frontend/view';
import { STORE_ANCHORS, STORE_APP_URL, STORE_NAME, STORE_WAIT_MS } from '../frontend/selectors';

const viewCall = callable<[{ payload: string }], string>('gptkdb_view');
const refreshCall = callable<[{ payload: string }], string>('gptkdb_refresh');

const call: Call = async (step, appId, name) => {
	const fn = step === 'gptkdb_view' ? viewCall : refreshCall;
	return JSON.parse(await fn({ payload: JSON.stringify({ appId, name }) })) as View;
};

function first(selectors: string[]): Element | null {
	for (const s of selectors) {
		const el = document.querySelector(s);
		if (el) return el;
	}
	return null;
}

/**
 * Resolves with the first anchor, waiting up to STORE_WAIT_MS for it. Why wait: parts of a store page can arrive
 * after DOMContentLoaded; the ProtonDB plugin waits the same way. [Claude Sonnet 5.5, 2026-12-03]
 */
function waitForAnchor(): Promise<Element | null> {
	const now = first(STORE_ANCHORS);
	if (now) return Promise.resolve(now);
	return new Promise((resolve) => {
		const observer = new MutationObserver(() => {
			const el = first(STORE_ANCHORS);
			if (!el) return;
			observer.disconnect();
			clearTimeout(timer);
			resolve(el);
		});
		const timer = setTimeout(() => {
			observer.disconnect();
			resolve(null);
		}, STORE_WAIT_MS);
		observer.observe(document.documentElement, { childList: true, subtree: true });
	});
}

/** Runs once per page load; a store page is a full page load, so no route watching is needed. [Claude Sonnet 5.5, 2026-12-03] */
async function start() {
	const m = location.href.match(STORE_APP_URL);
	if (!m) return;
	const appId = Number(m[1]);
	if (!(await waitForAnchor())) {
		console.log('[gptkdb] store page', appId, 'has no place for the badges');
		return;
	}
	show({
		doc: document,
		anchor: () => first(STORE_ANCHORS),
		call,
		appId,
		name: first(STORE_NAME)?.textContent?.trim() || undefined,
		stillHere: () => location.href.match(STORE_APP_URL)?.[1] === String(appId),
		where: 'beforebegin',
		log: (...a: unknown[]) => console.log('[gptkdb]', ...a),
	});
}

export default async function WebkitMain() {
	if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', () => void start(), { once: true });
	else void start();
}
