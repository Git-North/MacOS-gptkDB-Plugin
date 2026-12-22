-- The plugin's logic, with everything outside injected (clock, HTTP, store, settings, Steam folder) so tests run on
-- plain LuaJIT with recorded answers. Two steps per page open: `view` answers from the cache at once and says
-- whether anything is due; `refresh` then fetches what is due. Why two calls: Millennium's Lua HTTP blocks the whole
-- backend while a request runs (checked 2026-12-03), so the cached badges must not wait for it.
-- [Claude Sonnet 5.5, 2026-12-03]
local util = require("util")
local steamapp = require("steamapp")

local M = {}

M.ADAPTERS = {
    steam = require("src_steam"), agw = require("src_agw"), crossover = require("src_crossover"),
    fex = require("src_fex"), protondb = require("src_protondb"),
}
M.ORDER = { "steam", "agw", "crossover", "fex", "protondb" }
M.BY_NAME = { agw = true, crossover = true, fex = true } -- sources that need the game's name

local DAY, HOUR = 86400, 3600
local RETRY_FAILED = HOUR          -- plan: failures retried after 1 hour
local NEWS_EVERY = DAY             -- the news fallback is asked at most once a day per game
local PRUNE_EVERY = DAY

-- The rating AGW gives the native Mac build, read from its detail lines ("Native: Perfect") so answers cached
-- before this rule work too. Returns the tier and the label, or nil. [Claude Sonnet 5.5, 2026-12-11]
local AGW_TIER = { Perfect = 5, Playable = 4, Runs = 3, Menu = 2, Unplayable = 1 }
local function native_rating(agw)
    for _, line in ipairs(type(agw.details) == "table" and agw.details or {}) do
        local word = tostring(line):match("^Native: (%a+)$")
        if AGW_TIER[word] then return AGW_TIER[word], line end
    end
end

-- The badge the verdict starts from. When Steam lists a macOS version: AGW's rating of that native build if it has
-- one (AGW knows about broken ones, for example 32-bit only), else Steam's "Native". Except an unplayable native
-- build next to a method that does better: then AGW's best method leads, not the broken row. Without a Mac version
-- (or with Steam hidden): the highest-priority source with data. `badges` is sorted by priority.
-- [Claude Sonnet 5.5, 2026-12-11]
local function lead_badge(badges, by_source)
    local steam, agw = by_source.steam, by_source.agw
    if steam and steam.state == "ok" and steam.tier then
        if not (agw and agw.state == "ok" and agw.tier) then return steam end
        local tier, label = native_rating(agw)
        if not tier then return steam end
        if tier == 1 and agw.tier > 1 then return agw end
        return { source = agw.source, name = agw.name, state = "ok", tier = tier, tier_name = util.TIER_NAMES[tier],
            label = label }
    end
    for _, b in ipairs(badges) do
        if b.state == "ok" and b.tier then return b end
    end
end

-- New engine bound to env: { now, http_get(url) -> {status, body} | nil, err, json, store, settings() ,
-- steam_root, log }. [Claude Sonnet 5.5, 2026-12-03]
function M.new(env)
    local E = {}
    local log = env.log or function() end

    -- Name and update signal for the game: local Steam files first, then what the cache remembers (a news date
    -- or a name seen earlier). [Claude Sonnet 5.5, 2026-12-03]
    local function identity(app_id, given_name)
        local found = steamapp.lookup(env.steam_root, app_id)
        local app = env.store.app(app_id) or {}
        return {
            name = (given_name ~= nil and given_name ~= "") and given_name or found.name or app.name,
            signal = found.signal or app.signal,
            local_signal = found.signal ~= nil,
            signal_checked = app.signal_checked,
        }
    end

    -- Why a source is due, or nil. [Claude Sonnet 5.5, 2026-12-03]
    local function due(r, signal, s, now)
        if not r or not r.fetched_at then
            if r and r.failed_at and now - r.failed_at < RETRY_FAILED then return nil end
            return "missing"
        end
        if r.failed_at and r.failed_at >= r.fetched_at and now - r.failed_at < RETRY_FAILED then return nil end
        if now - r.fetched_at >= s.refetch_days * DAY then return "old" end
        if signal and r.signal ~= signal then return "updated" end
        return nil
    end

    local function crossover_wait(s, now)
        if s.crossover_delay_s <= 0 then return 0 end
        local last = tonumber(env.store.meta_get("crossover_last") or "") or 0
        return math.max(0, last + s.crossover_delay_s - now)
    end

    -- The answer both steps return: badges sorted by priority (hidden ones left out), the overall verdict
    -- (see lead_badge), and what is still due. [Claude Sonnet 5.5, 2026-12-11]
    local function build(app_id, id, s, now)
        local results = env.store.results(app_id)
        local badges, due_any = {}, false
        for i, source in ipairs(M.ORDER) do
            local p = s.priority[source]
            if p > 0 then
                local a = M.ADAPTERS[source]
                local r = results[source]
                local data = r and r.data or nil
                local b = { source = source, name = a.name, priority = p, rank = i }
                if type(data) == "table" then
                    for _, k in ipairs({ "state", "tier", "label", "title", "url", "exact", "details", "score" }) do b[k] = data[k] end
                    b.fetched_at = r.fetched_at
                    if b.tier then b.tier_name = util.TIER_NAMES[b.tier] end
                elseif r and r.failed_at then
                    b.state = "error"
                else
                    b.state = "pending"
                end
                -- A source that searches by name is never due without a name. Why an if: `x and nil or y` is
                -- always y in Lua. [Claude Sonnet 5.5, 2026-12-03]
                local why
                if not (M.BY_NAME[source] and not id.name) then why = due(r, id.signal, s, now) end
                if why then
                    b.due = why
                    due_any = true
                    if source == "crossover" then
                        local wait = crossover_wait(s, now)
                        if wait > 0 then b.wait = wait end
                    end
                end
                if M.BY_NAME[source] and not id.name and b.state == "pending" then b.state = "none" end
                badges[#badges + 1] = b
            end
        end
        table.sort(badges, function(x, y)
            if x.priority ~= y.priority then return x.priority > y.priority end
            return x.rank < y.rank
        end)
        -- The verdict starts from lead_badge. When that is AGW and its best method is CrossOver, CodeWeavers' own
        -- rating wins, because CrossOver's database is the first-hand source for CrossOver (the user's rule,
        -- 2026-12-03). Read from AGW's label so answers cached before this rule work too. `score` is 0-100 for the
        -- badge's ring, only where the source publishes a number of its own (ProtonDB); ratings are not turned into
        -- percentages (user, 2026-12-03). [Claude Sonnet 5.5, 2026-12-11]
        local by_source = {}
        for _, b in ipairs(badges) do by_source[b.source] = b end
        local overall
        local lead = lead_badge(badges, by_source)
        if lead then
            local pick, via = lead, nil
            local cx = by_source.crossover
            if lead.source == "agw" and tostring(lead.label or ""):match("^CrossOver:") and cx and cx.state == "ok" and cx.tier then
                pick, via = cx, lead.name .. " says CrossOver"
            end
            overall = { source = pick.source, name = pick.name, tier = pick.tier, tier_name = pick.tier_name,
                label = pick.source == "crossover" and ("CrossOver: " .. pick.label) or pick.label,
                score = pick.score, via = via }
        end
        return { ok = true, appId = app_id, name = id.name, badges = badges, overall = overall, due = due_any }
    end

    -- Delete games not viewed for keep_months, at most once a day. [Claude Sonnet 5.5, 2026-12-03]
    local function maybe_prune(s, now)
        local last = tonumber(env.store.meta_get("last_prune") or "") or 0
        if now - last < PRUNE_EVERY then return end
        local removed = env.store.prune(now - s.keep_months * 30 * DAY)
        env.store.meta_set("last_prune", now)
        if removed and removed > 0 then log("pruned " .. removed .. " cache rows") end
    end

    -- Step 1: cached answer at once; marks the game as viewed. No network. [Claude Sonnet 5.5, 2026-12-03]
    function E.view(app_id, name)
        local now, s = env.now(), env.settings()
        local id = identity(app_id, name)
        env.store.touch(app_id, id.name, now)
        maybe_prune(s, now)
        return build(app_id, id, s, now)
    end

    -- For a game Steam has no local files for: the newest patch-notes date from Steam's news API, at most once a
    -- day. [Claude Sonnet 5.5, 2026-12-03]
    local function news_signal(app_id, id, now)
        if id.local_signal then return id.signal end
        if id.signal_checked and now - id.signal_checked < NEWS_EVERY then return id.signal end
        local res = env.http_get(steamapp.news_request(app_id))
        if not res or res.status ~= 200 then return id.signal end
        local signal = steamapp.news_signal(res.body, env.json)
        env.store.set_signal(app_id, signal, now)
        return signal
    end

    -- Step 2: fetch every due source, keep a good answer, remember a failure (the old answer stays). CrossOver
    -- waits out the gap set in the settings instead of being asked again. [Claude Sonnet 5.5, 2026-12-03]
    function E.refresh(app_id, name)
        local now, s = env.now(), env.settings()
        local id = identity(app_id, name)
        env.store.touch(app_id, id.name, now)
        if id.local_signal then env.store.set_signal(app_id, id.signal, now) end
        local view = build(app_id, id, s, now)
        if not view.due then return view end
        id.signal = news_signal(app_id, id, now)
        view = build(app_id, id, s, now)
        local game = { appId = app_id, name = id.name }
        for _, b in ipairs(view.badges) do
            if b.due and not b.wait then
                local a = M.ADAPTERS[b.source]
                if b.source == "crossover" then env.store.meta_set("crossover_last", env.now()) end
                local res, err = env.http_get(a.request(game))
                local result
                if res then result, err = a.parse(res, game, env.json) end
                if result then
                    env.store.put_result(app_id, b.source, result, id.signal, env.now())
                else
                    env.store.put_failure(app_id, b.source, env.now())
                    log(b.source .. " failed for " .. app_id .. ": " .. tostring(err))
                end
            end
        end
        return build(app_id, id, s, env.now())
    end

    -- Socket command {"cmd":"compat","appId":N[,"name":"..."][,"cached":true]}: the cached answer, refreshed
    -- first unless "cached" is set. Other tools get the same data the badges show. [Claude Sonnet 5.5, 2026-12-03]
    function E.handle(request)
        if type(request) ~= "table" then return { ok = false, error = "bad request", code = "bad_request" } end
        if request.cmd == "status" then
            return { ok = true, version = env.version, store = env.store.kind }
        end
        if request.cmd ~= "compat" then return { ok = false, error = "unknown cmd", code = "bad_request" } end
        local app_id = tonumber(request.appId)
        if not app_id or app_id < 1 or app_id ~= math.floor(app_id) then
            return { ok = false, error = "appId must be a positive whole number", code = "bad_request" }
        end
        local name = type(request.name) == "string" and request.name or nil
        if request.cached then return E.view(app_id, name) end
        return E.refresh(app_id, name)
    end

    return E
end

return M
