/**
 * Every place the plugin touches Steam's pages, in one file, because Steam changes its pages and these break first
 * (plan note, Risks). The library keys and the store selectors below were checked in a real Steam on macOS
 * (Millennium 3.6.3) on 2026-12-03, by logs only: no screenshot of Steam's windows was possible. [Claude Sonnet 5.5, 2026-12-03]
 */

/** Library: the app page route in the main window, e.g. /library/app/1145360. [Claude Sonnet 5.5, 2026-12-03] */
export const LIBRARY_APP_ROUTE = /\/library\/app\/(\d+)/;

/**
 * Library: the play bar's class module, found at run time by these keys so Steam's changing hashes don't matter
 * (the same test protondb-status uses). The tile goes last in its `GameStatsSection`, next to play time and
 * achievements, where the user asked for it (screenshot, 2026-12-03). The last section is taken because a
 * sticky-header copy of the play bar may come first.
 * [Claude Sonnet 5.5, 2026-12-03]
 */
export const LIBRARY_PLAYBAR_MODULE_KEYS = ['GameStat', 'PlayBarLabel'];
export const LIBRARY_STATS_SECTION_KEY = 'GameStatsSection';
export const TILE_ID = 'gptkdb-tile';

/** Library: the main window's name among Steam's popups. [Claude Sonnet 5.5, 2026-12-03] */
export const LIBRARY_WINDOW_NAME = /^SP Desktop_/;

/** Store: the app page URL, e.g. https://store.steampowered.com/app/1145360/Hades/. [Claude Sonnet 5.5, 2026-12-03] */
export const STORE_APP_URL = /^https:\/\/store\.steampowered\.com\/app\/(\d+)/;

/** Store: the game's name on its page. [Claude Sonnet 5.5, 2026-12-03] */
export const STORE_NAME = ['#appHubAppName', '.apphub_AppName'];

/**
 * Store: where the row goes, tried in order; it is put right before the first found. Why the purchase area and not
 * the review summary used first: the summary sits in a narrow floated column, while the ProtonDB plugin's tested
 * spot is the plain left column above the purchase box (Opus review, 2026-12-03). [Claude Sonnet 5.5, 2026-12-03]
 */
export const STORE_ANCHORS = ['#game_area_purchase', '.game_area_purchase', '.game_area_already_owned'];

/** Store: how long to wait for an anchor to appear before giving up, in ms. [Claude Sonnet 5.5, 2026-12-03] */
export const STORE_WAIT_MS = 3000;

/** The row's own id, so a second render replaces the first. [Claude Sonnet 5.5, 2026-12-03] */
export const ROW_ID = 'gptkdb-badges';
