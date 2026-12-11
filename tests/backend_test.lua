-- Backend tests on plain LuaJIT with recorded answers in tests/fixtures: no network, no real Steam folder (a fake
-- one in a temp folder). Run from the repo: luajit tests/backend_test.lua. [Claude Sonnet 5.5, 2026-12-03]
local HERE = (arg[0]:match("^(.*)/") or ".")
package.path = HERE .. "/../backend/?.lua;" .. HERE .. "/?.lua;" .. package.path
local json = require("json")
local match, vdf, steamapp = require("match"), require("vdf"), require("steamapp")
local agw, cx, fex, pdb = require("src_agw"), require("src_crossover"), require("src_fex"), require("src_protondb")
local store, settings, compat = require("store"), require("settings"), require("compat")

local passed, failed = 0, 0
local function test(name, fn)
    local ok, e = pcall(fn)
    if ok then passed = passed + 1 else failed = failed + 1 print("FAIL " .. name .. ": " .. tostring(e)) end
end
local function eq(a, b, what)
    if a ~= b then error((what or "") .. " expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end
local function fixture(name)
    local f = assert(io.open(HERE .. "/fixtures/" .. name, "rb"))
    local d = f:read("*a")
    f:close()
    return d
end
local function write(path, data) local f = assert(io.open(path, "wb")) f:write(data) f:close() end
local function sh(cmd) assert(os.execute(cmd) == 0, cmd) end
local WORK = os.tmpname() .. ".d"
sh("mkdir -p '" .. WORK .. "'")

-- Matching: a wrong match shows a wrong game, so sequels and other games must stay apart. [Claude Sonnet 5.5, 2026-12-03]
test("normalize drops marks and maps roman numerals", function()
    eq(match.normalize("DOOM™ II: Hell & Back®"), "doom 2 hell and back")
    eq(match.normalize("Tom Clancy's Rainbow Six® Siege"), "tom clancys rainbow six siege")
end)
test("sequels never match", function()
    eq(match.score("Hades", "Hades II"), 0)
    eq(match.score("Halo 2", "Halo: Combat Evolved"), 0)
    eq(match.score("Hades II", "Hades 2"), 1)
end)
test("small spelling differences match, other games don't", function()
    assert(match.score("Baldur's Gate 3", "Baldurs Gate 3") >= match.THRESHOLD)
    assert(match.score("Cyberpunk 2077", "Cyberpunk 2077: Phantom Liberty") < match.THRESHOLD)
    assert(match.score("Warframe", "Warhammer") < match.THRESHOLD)
end)

-- Source adapters on recorded answers. [Claude Sonnet 5.5, 2026-12-03]
local function ok200(name) return { status = 200, body = fixture(name) } end

test("AGW: Hades by title, best method, not Hades II", function()
    local r = assert(agw.parse(ok200("agw_search_hades.json"), { appId = 1145360, name = "Hades" }, json))
    eq(r.state, "ok") eq(r.title, "Hades") eq(r.tier, 5) eq(r.exact, false)
    eq(r.label, "Rosetta 2: Perfect")
    eq(r.url, "https://www.applegamingwiki.com/wiki/Hades")
end)
test("AGW: Hades II by title", function()
    local r = assert(agw.parse(ok200("agw_search_hades.json"), { appId = 1145350, name = "Hades II" }, json))
    eq(r.title, "Hades II")
end)
test("AGW: Cyberpunk by Steam app id, native first", function()
    local r = assert(agw.parse(ok200("agw_search_cyberpunk.json"), { appId = 1091500, name = "Cyberpunk 2077" }, json))
    eq(r.exact, true) eq(r.label, "Native: Perfect") eq(r.tier, 5)
end)
test("AGW: a page for another Steam id is never picked", function()
    local r = assert(agw.parse(ok200("agw_search_cyberpunk.json"), { appId = 999, name = "Cyberpunk 2077" }, json))
    eq(r.state, "none")
end)
-- If this fails, an unplayable native row is shown although CrossOver works. [Claude Sonnet 5.5, 2026-12-11]
test("AGW: the best method wins over an unplayable native one", function()
    local page = "{{Compatibility/macOS\n|native = unplayable\n|crossover = perfect\n}}"
    local body = json.encode({ query = { pages = { { title = "Hades", index = 1,
        revisions = { { slots = { main = { content = page } } } } } } } })
    local r = require("src_agw").parse({ status = 200, body = body }, { appId = 1145360, name = "Hades" }, json)
    eq(r.label, "CrossOver: Perfect") eq(r.details[1], "Native: Unplayable")
end)
test("AGW: no results, errors", function()
    eq(agw.parse({ status = 200, body = '{"batchcomplete":true}' }, { appId = 1, name = "x" }, json).state, "none")
    eq(agw.parse({ status = 503, body = "" }, { appId = 1, name = "x" }, json), nil)
    eq(agw.parse({ status = 200, body = "<html>" }, { appId = 1, name = "x" }, json), nil)
end)
test("AGW: request URL encodes the name", function()
    local u = agw.request({ name = "Baldur's Gate 3 & co" })
    assert(u:find("gsrsearch=Baldur%27s%20Gate%203%20%26%20co", 1, true), u)
end)

test("CrossOver: rows and stars", function()
    local rows = cx.rows(fixture("cx_search_halo.html"))
    eq(#rows, 13)
    eq(rows[2].title, "Halo 2") eq(rows[2].stars, 3)
    eq(rows[4].stars, 0)
end)
test("CrossOver: exact game, not its sequel", function()
    local r = cx.parse(ok200("cx_search_hades.html"), { name = "Hades" })
    eq(r.state, "ok") eq(r.title, "Hades") eq(r.tier, 5)
    eq(r.url, "https://www.codeweavers.com/compatibility/crossover/hades")
    eq(cx.parse(ok200("cx_search_warframe.html"), { name = "Warframe" }).label, "5 stars")
end)
test("CrossOver: unrated is no data; a far title is no match", function()
    local r = cx.parse(ok200("cx_search_halo.html"), { name = "Halo Fly Cam" })
    eq(r.state, "none") eq(r.title, "Halo Fly Cam")
    eq(cx.parse(ok200("cx_search_halo.html"), { name = "Halo 5" }).state, "none")
    eq(cx.parse(ok200("cx_search_halo.html"), { name = "Halo Infinite" }).tier, 2)
end)

test("FEX: by Steam id, playable", function()
    local r = assert(fex.parse(ok200("fex_search_hades.json"), { appId = 1145350, name = "Something else" }, json))
    eq(r.title, "Hades II") eq(r.exact, true) eq(r.tier, 4) eq(r.label, "Playable")
    eq(r.url, "https://wiki.fex-emu.com/index.php/Hades_II")
end)
test("FEX: by title only when the page has no Steam id", function()
    -- both recorded pages have ids, so a name alone must not pick them
    eq(fex.parse(ok200("fex_search_hades.json"), { appId = 5, name = "Hades" }, json).state, "none")
end)

test("ProtonDB: tier, 404 is none", function()
    local r = pdb.parse(ok200("pdb_1145360.json"), { appId = 1145360, name = "Hades" }, json)
    eq(r.state, "ok") eq(r.label, "Platinum") eq(r.tier, 5) eq(r.score, 91)
    eq(pdb.parse({ status = 404, body = "" }, { appId = 1, name = "x" }, json).state, "none")
    eq(pdb.parse({ status = 500, body = "" }, { appId = 1, name = "x" }, json), nil)
end)

-- If these fail, a Mac port is missed or invented, or a rate limit is cached as "no Mac version".
-- [Claude Sonnet 5.5, 2026-12-11]
test("Steam: macOS flag true, false, unknown app; failures are failures", function()
    local steam = require("src_steam")
    local yes = steam.parse(ok200("steam_appdetails_1145360.json"), { appId = 1145360, name = "Hades" }, json)
    eq(yes.state, "ok") eq(yes.tier, 5) eq(yes.label, "Native") eq(yes.url, "https://store.steampowered.com/app/1145360")
    local no = steam.parse(ok200("steam_appdetails_553850.json"), { appId = 553850 }, json)
    eq(no.state, "none") eq(no.details[1], "No macOS version on Steam")
    eq(steam.parse({ status = 200, body = '{"7":{"success":false}}' }, { appId = 7 }, json).state, "none")
    eq(steam.parse({ status = 429, body = "" }, { appId = 7 }, json), nil)
    eq(steam.parse({ status = 200, body = "null" }, { appId = 7 }, json), nil)
    eq(steam.parse({ status = 200, body = "<html>" }, { appId = 7 }, json), nil)
    eq(steam.request({ appId = 7 }), "https://store.steampowered.com/api/appdetails?appids=7&filters=platforms")
end)

-- A fake curl that writes its arguments down and answers like the real one. If these fail, the fallback runs on
-- the wrong errors, mangles a URL into a shell command, or takes a broken transfer for an answer.
-- [Claude Sonnet 5.5, 2026-12-11]
local curl = require("curl")
local function fake_curl(script)
    write(WORK .. "/curl", "#!/bin/sh\nprintf '%s\\n' \"$@\" > '" .. WORK .. "/curl-args'\n" .. script .. "\n")
    sh("chmod +x '" .. WORK .. "/curl'")
    curl.PATH = WORK .. "/curl"
end
test("curl fallback only for certificate errors", function()
    eq(curl.is_cert_error("SSL peer certificate or SSH remote key was not OK"), true)
    eq(curl.is_cert_error("Problem with the SSL CA cert (path? access rights?)"), true)
    eq(curl.is_cert_error("Timeout was reached"), false)
    eq(curl.is_cert_error("Couldn't resolve host name"), false)
    eq(curl.is_cert_error(nil), false)
end)
test("curl fallback: body and status; the URL stays one argument; certificates stay checked", function()
    fake_curl("printf 'line one\\nline two\\n200'")
    local url = "https://example.invalid/a?q=it's+$(touch " .. WORK .. "/pwned)&x=`id`"
    local r = curl.fetch(url, "Agent/1 (x; y)", 15)
    eq(r.status, 200) eq(r.body, "line one\nline two")
    local f = assert(io.open(WORK .. "/curl-args", "rb"))
    local args = f:read("*a") f:close()
    eq(args:sub(1, 3), "-q\n", "-q first:")
    eq(args:find("\n" .. url .. "\n", 1, true) ~= nil, true, "url unchanged:")
    eq(args:find("\n-k\n") == nil and args:find("insecure") == nil, true)
    eq(io.open(WORK .. "/pwned", "rb"), nil)
end)
test("curl fallback: failures are failures", function()
    fake_curl("printf '\\n000'; exit 60")
    local r, err = curl.fetch("https://example.invalid/", "a", 15)
    eq(r, nil) eq(err, "curl: failed (exit 60)")
    fake_curl("printf 'half a bo\\n200'; exit 28")
    eq(curl.fetch("https://example.invalid/", "a", 15), nil)
    eq(curl.fetch("http://example.invalid/", "a", 15), nil)
    eq(curl.fetch("file:///etc/passwd", "a", 15), nil)
end)

test("Steam news: newest patch notes date", function()
    eq(steamapp.news_signal(fixture("steamnews_1145360.json"), json), "news:1644962746")
    eq(steamapp.news_signal('{"appnews":{"newsitems":[]}}', json), nil)
end)

-- Steam files: a fake Steam folder with a second library and a synthetic appinfo.vdf. [Claude Sonnet 5.5, 2026-12-03]
local function appinfo_v29(apps)
    local function u32(n) return string.char(n % 256, math.floor(n / 256) % 256, math.floor(n / 65536) % 256,
        math.floor(n / 16777216) % 256) end
    local strings, index = {}, {}
    local function key(k)
        if not index[k] then strings[#strings + 1] = k index[k] = #strings - 1 end
        return u32(index[k])
    end
    local function node(t)
        local out = {}
        for _, kv in ipairs(t) do
            local k, v = kv[1], kv[2]
            if type(v) == "table" then out[#out + 1] = "\0" .. key(k) .. node(v)
            elseif type(v) == "number" then out[#out + 1] = "\2" .. key(k) .. u32(v)
            else out[#out + 1] = "\1" .. key(k) .. v .. "\0" end
        end
        return table.concat(out) .. "\8"
    end
    local body = {}
    for _, app in ipairs(apps) do
        local kv = node({ { "appinfo", app.tree } })
        local entry = string.rep("\0", 60) .. kv
        body[#body + 1] = u32(app.id) .. u32(#entry) .. entry
    end
    local head = u32(0x07564429) .. u32(1)
    local entries = table.concat(body) .. u32(0)
    local offset = 16 + #entries
    local tbl = u32(#strings) .. table.concat(strings, "\0") .. "\0"
    return head .. u32(offset) .. u32(0) .. entries .. tbl
end

local STEAM = WORK .. "/steam"
sh("mkdir -p '" .. STEAM .. "/steamapps' '" .. STEAM .. "/appcache' '" .. WORK .. "/lib2/steamapps'")
write(STEAM .. "/steamapps/libraryfolders.vdf", '"libraryfolders"\n{\n\t"0"\n\t{\n\t\t"path"\t\t"' .. STEAM ..
    '"\n\t}\n\t"1"\n\t{\n\t\t"path"\t\t"' .. WORK .. '/lib2"\n\t}\n}\n')
write(WORK .. "/lib2/steamapps/appmanifest_10.acf", '"AppState"\n{\n\t"appid"\t\t"10"\n\t"name"\t\t"Installed \\"Game\\""\n' ..
    '\t"buildid"\t\t"777"\n}\n')
write(STEAM .. "/appcache/appinfo.vdf", appinfo_v29({
    { id = 7, tree = { { "common", { { "name", "Other" } } } } },
    { id = 20, tree = { { "common", { { "name", "Owned Game" }, { "type", "Game" } } },
        { "depots", { { "branches", { { "public", { { "buildid", "4242" }, { "timeupdated", 1700000000 } } } } } } } } },
}))

test("VDF text: keys lowercased, escapes", function()
    local t = assert(vdf.parse_text('"AppState"\n{\n "Name" "a \\"b\\"" // c\n "x" { }\n}\n'))
    eq(t.appstate.name, 'a "b"')
    eq(vdf.parse_text('"a" {'), nil)
end)
test("appinfo.vdf v29: one app's buildid", function()
    local data = fixture and io.open(STEAM .. "/appcache/appinfo.vdf", "rb"):read("*a")
    local t = assert(vdf.appinfo(data, 20))
    eq(t.appinfo.depots.branches.public.buildid, "4242")
    eq(t.appinfo.depots.branches.public.timeupdated, 1700000000)
    eq(select(2, vdf.appinfo(data, 99)), "not found")
    eq(select(2, vdf.appinfo("\1\2\3\4" .. string.rep("\0", 20), 1)):sub(1, 7), "unknown")
end)
test("Steam lookup: manifest in a second library, then appinfo", function()
    local a = steamapp.lookup(STEAM, 10)
    eq(a.signal, "build:777") eq(a.name, 'Installed "Game"') eq(a.from, "appmanifest")
    local b = steamapp.lookup(STEAM, 20)
    eq(b.signal, "build:4242") eq(b.name, "Owned Game")
    eq(steamapp.lookup(STEAM, 30).signal, nil)
    eq(steamapp.lookup(nil, 30).signal, nil)
end)

-- Settings: defaults per system and clamping, since a bad value must never stop the plugin. [Claude Sonnet 5.5, 2026-12-03]
test("settings: defaults, clamping, 0 kept", function()
    local s = settings.resolve(nil, "OSX", "arm64")
    eq(s.refetch_days, 7) eq(s.keep_months, 6) eq(s.crossover_delay_s, 100)
    eq(s.priority.agw, 40) eq(s.priority.protondb, 10)
    local a = settings.resolve({ refetch_days = "0", crossover_delay_s = -5, priority_fex = 0, keep_months = "x" }, "Linux", "arm64")
    eq(a.refetch_days, 1) eq(a.crossover_delay_s, 0) eq(a.priority.fex, 0) eq(a.keep_months, 6)
    eq(a.priority.protondb, 30)
end)

-- Both cache kinds behave the same. [Claude Sonnet 5.5, 2026-12-03]
for _, kind in ipairs({ "sqlite", "json" }) do
    test(kind .. " store: round trip, failure keeps data, prune", function()
        local path = WORK .. "/cache-" .. kind
        local s = assert(kind == "sqlite" and store.open_sqlite(path, json) or store.open_json(path, json))
        eq(s.kind, kind)
        s.touch(1, "One", 100)
        s.touch(1, nil, 150)
        eq(s.app(1).name, "One") eq(s.app(1).last_viewed, 150)
        s.put_result(1, "agw", { state = "ok", tier = 4, details = { "a" } }, "build:1", 160)
        s.put_failure(1, "agw", 170)
        local r = s.results(1).agw
        eq(r.data.tier, 4) eq(r.data.details[1], "a") eq(r.fetched_at, 160) eq(r.failed_at, 170) eq(r.signal, "build:1")
        s.put_result(1, "agw", { state = "none" }, nil, 180)
        eq(s.results(1).agw.failed_at, nil)
        s.set_signal(1, "news:5", 190)
        eq(s.app(1).signal, "news:5")
        s.meta_set("k", 12) eq(s.meta_get("k"), "12")
        s.touch(2, "Two", 500)
        eq(s.prune(200) > 0, true)
        eq(s.app(1), nil) eq(next(s.results(1)), nil) eq(s.app(2).name, "Two")
        s.close()
        if kind == "json" then
            local again = store.open_json(path, json)
            eq(again.app(2).name, "Two")
        end
    end)
end
test("store.open falls back to JSON when SQLite can't open", function()
    local s, why = store.open(WORK .. "/no/such/dir", json)
    eq(s.kind, "json")
    assert(why)
end)

-- The engine with a fake clock and fake web. `web[url-pattern] = response`; every request is recorded.
-- [Claude Sonnet 5.5, 2026-12-03]
local function engine(opts)
    opts = opts or {}
    local w = { now = opts.now or 1000000, asked = {}, raw = opts.raw or {} }
    w.store = store.open_json(WORK .. "/engine-" .. tostring(math.random(1e9)) .. ".json", json)
    w.web = opts.web or {
        ["applegamingwiki"] = ok200("agw_search_hades.json"),
        ["codeweavers"] = ok200("cx_search_hades.html"),
        ["fex%-emu"] = ok200("fex_search_hades.json"),
        ["protondb"] = ok200("pdb_1145360.json"),
        ["ISteamNews"] = ok200("steamnews_1145360.json"),
    }
    -- Steam says "no Mac version" unless a test says otherwise, so the other tests see the plain priority order.
    -- [Claude Sonnet 5.5, 2026-12-11]
    if w.web["appdetails"] == nil then
        w.web["appdetails"] = function(url)
            local id = url:match("appids=(%d+)")
            return { status = 200, body = '{"' .. id .. '":{"success":true,"data":{"platforms":{"mac":false}}}}' }
        end
    end
    w.e = compat.new({
        now = function() return w.now end, json = json, store = w.store, steam_root = opts.steam_root,
        settings = function() return settings.resolve(w.raw, opts.os or "OSX", "arm64") end,
        http_get = function(url)
            w.asked[#w.asked + 1] = url
            for pat, res in pairs(w.web) do
                if url:find(pat) then
                    if res == false then return nil, "offline" end
                    if type(res) == "function" then return res(url) end
                    return res
                end
            end
            return nil, "no fixture for " .. url
        end,
    })
    function w.count(pat)
        local n = 0
        for _, u in ipairs(w.asked) do if u:find(pat) then n = n + 1 end end
        return n
    end
    return w
end
local function badge(view, source)
    for _, b in ipairs(view.badges) do if b.source == source then return b end end
end

test("engine: first view is pending and asks nothing", function()
    local w = engine()
    local v = w.e.view(1145360, "Hades")
    eq(#w.asked, 0) eq(v.due, true) eq(badge(v, "agw").state, "pending") eq(v.overall, nil)
    eq(v.badges[1].source, "steam") eq(v.badges[2].source, "agw") eq(v.badges[5].source, "protondb")
end)
test("engine: refresh fills every source, overall from the top priority", function()
    local w = engine()
    local v = w.e.refresh(1145360, "Hades")
    eq(badge(v, "agw").label, "Rosetta 2: Perfect") eq(badge(v, "crossover").tier, 5)
    eq(badge(v, "fex").title, "Hades") eq(badge(v, "protondb").label, "Platinum")
    eq(v.overall.source, "agw") eq(v.overall.tier_name, "Great") eq(v.due, false)
    eq(w.count("ISteamNews"), 1)
end)
-- If this fails, a Mac verdict of "CrossOver" shows AGW's wiki rating instead of CodeWeavers' own, or a rating
-- gets a made-up percentage. [Claude Sonnet 5.5, 2026-12-03]
test("engine: AGW saying CrossOver defers to CrossOver's rating; ratings get no score", function()
    local w = engine()
    w.e.refresh(1145360, "Hades")
    w.store.put_result(1145360, "agw", { state = "ok", tier = 5, label = "CrossOver: Perfect" }, nil, w.now)
    w.store.put_result(1145360, "crossover", { state = "ok", tier = 4, label = "4 stars" }, nil, w.now)
    local v = w.e.view(1145360, "Hades")
    eq(v.overall.source, "crossover") eq(v.overall.label, "CrossOver: 4 stars") eq(v.overall.score, nil)
    eq(v.overall.via, "AppleGamingWiki says CrossOver")
    w.store.put_result(1145360, "crossover", { state = "none" }, nil, w.now)
    v = w.e.view(1145360, "Hades")
    eq(v.overall.source, "agw") eq(v.overall.score, nil) eq(v.overall.via, nil)
end)
-- A refreshed engine for a game with a Mac version, then AGW's and CrossOver's answers replaced by hand.
-- [Claude Sonnet 5.5, 2026-12-11]
local function mac_engine(agw, cx)
    local w = engine()
    w.web["appdetails"] = ok200("steam_appdetails_1145360.json")
    w.e.refresh(1145360, "Hades")
    if agw then w.store.put_result(1145360, "agw", agw, nil, w.now) end
    if cx then w.store.put_result(1145360, "crossover", cx, nil, w.now) end
    return w.e.view(1145360, "Hades")
end

-- The user's bug (2026-12-11): a Mac port showed ProtonDB's tier. [Claude Sonnet 5.5, 2026-12-11]
test("engine: Mac port with no AGW page is Native, not ProtonDB's platinum", function()
    local v = mac_engine({ state = "none" }, { state = "none" })
    eq(badge(v, "protondb").label, "Platinum")
    eq(v.overall.source, "steam") eq(v.overall.label, "Native") eq(v.overall.tier, 5)
end)
-- If this fails, a broken or weak native build shows as a perfect "Native". [Claude Sonnet 5.5, 2026-12-11]
test("engine: AGW's rating of the native build wins over Steam's flag", function()
    local v = mac_engine({ state = "ok", tier = 5, label = "CrossOver: Perfect",
        details = { "Native: Playable", "CrossOver: Perfect" } }, { state = "ok", tier = 5, label = "5 stars" })
    eq(v.overall.source, "agw") eq(v.overall.label, "Native: Playable") eq(v.overall.tier, 4)
    eq(v.overall.tier_name, "Good") eq(v.overall.via, nil)
    -- no native row (Rosetta only): Steam's Native
    v = mac_engine({ state = "ok", tier = 5, label = "Rosetta 2: Perfect", details = { "Rosetta 2: Perfect" } })
    eq(v.overall.source, "steam") eq(v.overall.label, "Native")
end)
test("engine: an unplayable native build does not beat a method that works", function()
    local v = mac_engine({ state = "ok", tier = 5, label = "CrossOver: Perfect",
        details = { "Native: Unplayable", "CrossOver: Perfect" } }, { state = "ok", tier = 4, label = "4 stars" })
    eq(v.overall.source, "crossover") eq(v.overall.label, "CrossOver: 4 stars")
    -- nothing better: say it is unplayable
    v = mac_engine({ state = "ok", tier = 1, label = "Native: Unplayable", details = { "Native: Unplayable" } })
    eq(v.overall.source, "agw") eq(v.overall.label, "Native: Unplayable") eq(v.overall.tier, 1)
end)
test("engine: a failed Steam request leaves the priority order", function()
    local w = engine()
    w.web["appdetails"] = { status = 429, body = "" }
    local v = w.e.refresh(1145360, "Hades")
    eq(badge(v, "steam").state, "error") eq(v.overall.source, "agw")
end)
test("engine: off macOS the Steam source is hidden and never asked", function()
    local w = engine({ os = "Linux" })
    local v = w.e.refresh(1145360, "Hades")
    eq(badge(v, "steam"), nil) eq(w.count("appdetails"), 0)
end)

test("engine: cached answers are not fetched again within the refetch days", function()
    local w = engine()
    w.e.refresh(1145360, "Hades")
    local before = #w.asked
    w.now = w.now + 6 * 86400
    local v = w.e.refresh(1145360, "Hades")
    eq(#w.asked, before) eq(v.due, false)
    w.now = w.now + 2 * 86400
    eq(w.e.view(1145360, "Hades").due, true)
end)
test("engine: a Steam update refetches before the refetch days", function()
    local w = engine({ steam_root = STEAM })
    w.e.refresh(20, "Hades")
    local before = w.count("applegamingwiki")
    eq(w.count("ISteamNews"), 0) -- local buildid, no news call
    write(STEAM .. "/appcache/appinfo.vdf", appinfo_v29({
        { id = 20, tree = { { "depots", { { "branches", { { "public", { { "buildid", "4243" } } } } } } } } } }))
    w.now = w.now + 60
    local v = w.e.view(20, "Hades")
    eq(badge(v, "agw").due, "updated")
    w.e.refresh(20, "Hades")
    eq(w.count("applegamingwiki"), before + 1)
end)
test("engine: a failure keeps the old answer and waits an hour", function()
    local w = engine()
    w.e.refresh(1145360, "Hades")
    w.now = w.now + 8 * 86400
    w.web["applegamingwiki"] = false
    w.web["ISteamNews"] = false
    local v = w.e.refresh(1145360, "Hades")
    eq(badge(v, "agw").label, "Rosetta 2: Perfect")
    local n = w.count("applegamingwiki")
    w.now = w.now + 1800
    w.e.refresh(1145360, "Hades")
    eq(w.count("applegamingwiki"), n)
    w.now = w.now + 1801
    w.e.refresh(1145360, "Hades")
    eq(w.count("applegamingwiki"), n + 1)
end)
test("engine: a source never reached shows as error, not as a rating", function()
    local w = engine()
    w.web["protondb"] = false
    local v = w.e.refresh(1145360, "Hades")
    eq(badge(v, "protondb").state, "error") eq(badge(v, "protondb").tier, nil)
end)
test("engine: CrossOver keeps the gap between requests", function()
    local w = engine()
    w.e.refresh(1145360, "Hades")
    eq(w.count("codeweavers"), 1)
    w.now = w.now + 30
    local v = w.e.refresh(1145350, "Hades II")
    eq(w.count("codeweavers"), 1)
    eq(badge(v, "crossover").wait, 70) eq(badge(v, "crossover").state, "pending")
    w.now = w.now + 70
    w.e.refresh(1145350, "Hades II")
    eq(w.count("codeweavers"), 2)
end)
test("engine: delay 0 turns the gap off; priority 0 hides and never fetches", function()
    local w = engine({ raw = { crossover_delay_s = 0, priority_fex = 0, priority_protondb = 99 } })
    w.e.refresh(1145360, "Hades")
    local v = w.e.refresh(1145350, "Hades II")
    eq(w.count("codeweavers"), 2) eq(w.count("fex%-emu"), 0) eq(badge(v, "fex"), nil)
    eq(v.badges[1].source, "protondb") eq(v.overall.source, "protondb")
    eq(w.e.view(1145360, "Hades").overall.score, 91) -- ProtonDB's own score reaches the verdict
end)
test("engine: no name anywhere asks only ProtonDB", function()
    local w = engine()
    local v = w.e.refresh(1145360, nil)
    eq(w.count("applegamingwiki"), 0) eq(w.count("protondb"), 1)
    eq(badge(v, "agw").state, "none") eq(v.due, false)
end)
test("engine: news is asked at most once a day", function()
    local w = engine()
    w.e.refresh(1145360, "Hades")
    w.now = w.now + 8 * 86400
    w.e.refresh(1145360, "Hades")
    w.now = w.now + 3600
    w.e.view(1145360, "Hades")
    eq(w.count("ISteamNews"), 2)
end)
test("engine: games not viewed for the kept months are deleted", function()
    local w = engine()
    w.e.refresh(1145360, "Hades")
    w.now = w.now + 7 * 30 * 86400
    w.e.view(1, "Other")
    eq(w.store.app(1145360), nil)
end)
test("socket command", function()
    local w = engine()
    eq(w.e.handle({ cmd = "compat", appId = "x" }).code, "bad_request")
    eq(w.e.handle({ cmd = "nope" }).code, "bad_request")
    eq(w.e.handle(nil).code, "bad_request")
    local v = w.e.handle({ cmd = "compat", appId = 1145360, name = "Hades", cached = true })
    eq(#w.asked, 0) eq(v.ok, true)
    v = w.e.handle({ cmd = "compat", appId = 1145360, name = "Hades" })
    eq(v.overall.source, "agw")
    v = w.e.handle({ cmd = "compat", appId = 1145360 })
    eq(v.name, "Hades")
    eq(w.e.handle({ cmd = "status" }).ok, true)
end)

sh("rm -rf '" .. WORK .. "'")
print(passed .. " passed, " .. failed .. " failed")
os.exit(failed == 0 and 0 or 1)
