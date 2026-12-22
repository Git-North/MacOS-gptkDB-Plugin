# MacOS gptkDB Plugin

A [Millennium](https://github.com/SteamClientHomebrew/Millennium) plugin, in the spirit of the ProtonDB plugins.
It shows how well a game runs on macOS (Apple silicon) and on Asahi Linux, from several sources:

- **Library page:** one badge at the end of the play bar (next to play time and achievements) with the overall
  verdict, a small line naming the sources that answered, and every source in its tooltip. Click it to open the
  verdict's source.
- **Store page:** a row of badges above the purchase box, one per source, plus the overall verdict.

| Source | What it says | How it finds the game |
| --- | --- | --- |
| [Steam store](https://store.steampowered.com) | whether there is a macOS version ("Native") | Steam app id |
| [AppleGamingWiki](https://www.applegamingwiki.com) | rating per method: Native, Rosetta 2, CrossOver, Wine / Whisky, Parallels, ... | the page's Steam app id if it has one, else the title |
| [CrossOver compatibility database](https://www.codeweavers.com/compatibility) (CodeWeavers) | 1 to 5 stars | title |
| [FEX-Emu wiki](https://wiki.fex-emu.com) | Playable, In-game, Crashes, Unplayable (x86 games on ARM Linux) | the page's Steam app id, else the title |
| [ProtonDB](https://www.protondb.com) | Proton tier | Steam app id |

"No data" means the source has nothing for the game (or could not be reached). It never means "doesn't work".
Hover a badge to see the title it matched, how it matched (Steam id or name), and when it was checked; click it to
open the source's page.

The overall verdict:

- If Steam lists a macOS version, the game is **Native**. When AppleGamingWiki rates that native build, its rating
  is used instead (it knows about broken ones, for example 32-bit only). An unplayable native build does not beat a
  method that works.
- Otherwise it comes from the highest-priority source with data (see Settings).

When the verdict is AppleGamingWiki's and its best method is CrossOver, CodeWeavers' own rating is used instead.
Colours follow ProtonDB's tiers (platinum, gold, silver, bronze, borked); a native top rating is shown as "Native" in the old Macintosh rainbow.
When ProtonDB gives the verdict, its own score is shown as a ring; the other sources only publish ratings, so they
get no percentage.

Written with Claude Code. Tried in a real Steam on macOS (Millennium 3.6.3) on 2026-12-03: the backend, SQLite,
live fetching, settings, and the library and store badges work; see "Not tested yet" for the rest.

## How it fetches

Nothing is crawled. When you open a game's page the plugin shows what it has cached at once, then asks each source
that is due, one request per source, and redraws the row. A source is due when:

- it has never answered for this game, or
- its answer is older than **Refetch after (days)**, or
- the game got a Steam update since (the public branch's buildid, read from Steam's own `appmanifest_<id>.acf` or
  `appcache/appinfo.vdf`; for games found in neither, the newest patch-notes date from Steam's news API, asked at
  most once a day per game).

A failed request keeps the old answer and is retried after an hour. CodeWeavers gets at most one request per
**CrossOver request delay** (default 100 s, what their robots.txt asks for); a page opened inside that gap shows
"Waiting" and asks again when it ends, if the page is still open. Requests name the plugin in their user agent and
carry nothing about you.

If Millennium's HTTP client rejects a site's certificate, which an ad blocker's HTTPS filtering can cause, the same
request is made with the system's `/usr/bin/curl`, which follows your system's certificate settings. Certificates
are still checked. This is not done on Windows.

Games whose page you have not opened for **Keep cached games (months)** are deleted from the cache.

The sources' terms, as far as I could find (not legal advice): AppleGamingWiki's content is CC BY-NC-SA 3.0 and its
robots.txt allows this kind of use; the FEX-Emu wiki is CC0; ProtonDB's summary JSON is what the other ProtonDB
plugins use; CodeWeavers' robots.txt allows `/compatibility` and asks for the 100 s delay; the macOS flag comes
from the Steam store's `appdetails` answer, which Steam does not document.

**CrossOver data:** while a question to CodeWeavers about this use is still open, the plugin fetches their search
page once when you open a game's page (only when the cached answer is due, and at most one request per CrossOver
request delay). It never crawls their database. Set CrossOver's priority to 0 to turn this off.

## Settings

In Steam → Millennium → Plugins → MacOS gptkDB:

- **Refetch after (days)**, default 7
- **Keep cached games (months)**, default 6, counted from the last time you opened the game's page
- **CrossOver request delay (seconds)**, default 100; 0 turns the gap off
- **A priority per source.** Higher goes first. When there is no macOS version on Steam, the highest source with
  data gives the overall verdict. 0 hides the source and stops its requests. Defaults: macOS Steam 50,
  AppleGamingWiki 40, CrossOver 30, FEX 20, ProtonDB 10; Linux on ARM (Asahi) FEX 40, ProtonDB 30,
  AppleGamingWiki 20, CrossOver 10; elsewhere ProtonDB first. Steam is 0 off macOS: only its macOS flag is read.
  Its Linux flag is not used yet (an x86 Linux build on Asahi still needs FEX).

## Cache

SQLite through LuaJIT's FFI and the system `libsqlite3`, at
`~/Library/Application Support/Millennium/gptkdb/cache.sqlite3` on macOS and
`${XDG_DATA_HOME:-~/.local/share}/millennium/gptkdb/` on Linux (`GPTKDB_DIR` overrides). If SQLite can't be loaded
the same data goes to `cache.json` in that folder. Deleting the folder resets the plugin.

## Socket

One JSON line in, one JSON line out, on a Unix socket only your user can open (mode 0600):
`~/Library/Application Support/Millennium/gptkdb.sock` on macOS, `$XDG_RUNTIME_DIR/gptkdb.sock` on Linux, or what
`GPTKDB_SOCKET` names.

- `{"cmd":"status"}` → `ok`, `version`, `store` (`sqlite` or `json`)
- `{"cmd":"compat","appId":N}` → `ok`, `appId`, `name`, `badges` (one per shown source, highest priority first:
  `source`, `name`, `state` = `ok` / `none` / `pending` / `error`, `tier` 1 to 5, `tier_name`, `label`, `title`,
  `url`, `exact`, `details`, `fetched_at`, `due`, `wait`), `overall`. It fetches what is due first (this blocks the
  plugin's backend until done). Add `"name":"..."` if the game is not in your Steam files, or `"cached":true` to get
  only what is cached.
- failure → `ok: false`, `error`, `code: "bad_request"`

```bash
printf '{"cmd":"compat","appId":1145360}\n' | nc -U "$HOME/Library/Application Support/Millennium/gptkdb.sock"
```

## Install (macOS)

1. `mkdir -p dist && starlight pack -o dist`
2. Copy `dist/dev.local.macos-gptkdb.star` into `~/Library/Application Support/Millennium/plugins/`.
3. In Steam → Millennium → Plugins, enable **MacOS gptkDB** and accept the reload prompt. The build is unsigned, so
   Millennium marks it as not trusted.

## Develop

LuaJIT and Node 23.6 or later; no npm packages. The tests make no network requests: the sources' answers are recorded
in `tests/fixtures`. Run them on macOS (the socket test uses `stat -f` and `nc`).

```bash
luajit tests/backend_test.lua
```

```bash
luajit tests/socket_test.lua
```

```bash
node --test tests/view.test.ts
```

All the places the plugin touches Steam's pages are in [frontend/selectors.ts](frontend/selectors.ts).

## Not tested yet

- The settings page has not been looked at in Steam (Lua reading the settings was checked).
- Opening a source's page from the library.
- Whether Steam's `appinfo.vdf` holds games you don't own, and when Steam writes it.
- Store pages that change without a full page load.
- Asahi Linux, other Linux, Windows.
- The fuzzy-match threshold (0.85) is tuned on a handful of recorded titles only.

## Licence

The code is under the [MIT licence](LICENSE). The recorded test answers in `tests/fixtures` are other sites'
content under their own terms (AppleGamingWiki's are CC BY-NC-SA 3.0); see
[tests/fixtures/README.md](tests/fixtures/README.md).
