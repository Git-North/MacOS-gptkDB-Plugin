-- AppleGamingWiki adapter: one api.php request searches by name and returns the found pages' wikitext; the
-- Compatibility/macOS template gives a rating per method (Native, Rosetta 2, CrossOver, Wine, Parallels...).
-- Why not Cargo: anonymous cargoquery is refused (checked 2026-12-02). [Claude Sonnet 5.5, 2026-12-03]
local util = require("util")
local match = require("match")

local M = { id = "agw", name = "AppleGamingWiki" }

local API = "https://www.applegamingwiki.com/w/api.php"
local PAGE = "https://www.applegamingwiki.com/wiki/"

-- Template parameter -> shown method name. Order is the tie-break when two methods share the best rating:
-- running natively beats translation, which beats a VM. [Claude Sonnet 5.5, 2026-12-03]
local METHODS = {
    { "native", "Native" }, { "rosetta 2", "Rosetta 2" }, { "ios-ipados app", "iOS app" },
    { "crossover", "CrossOver" }, { "wine", "Wine / Whisky" }, { "parallels", "Parallels" },
    { "windows 10 arm", "Windows on ARM" }, { "linux arm", "Linux ARM" },
}
local RATING = { perfect = 5, playable = 4, runs = 3, menu = 2, unplayable = 1 }
local RATING_NAME = { [5] = "Perfect", [4] = "Playable", [3] = "Runs", [2] = "Menu", [1] = "Unplayable" }

function M.request(game)
    return API .. "?action=query&generator=search&gsrnamespace=0&gsrlimit=5&prop=revisions&rvprop=content"
        .. "&rvslots=main&format=json&formatversion=2&gsrsearch=" .. util.urlencode(game.name)
end

-- Steam app ids a page names: the infobox's `steam appid` and Steam rows of the Availability table.
-- [Claude Sonnet 5.5, 2026-12-03]
local function steam_ids(content)
    local ids = {}
    for id in content:gmatch("|%s*steam appid%s*=%s*(%d+)") do ids[tonumber(id)] = true end
    for id in content:gmatch("{{Availability/row|%s*Steam%s*|%s*(%d+)") do ids[tonumber(id)] = true end
    return ids
end

-- The ratings inside {{Compatibility/macOS ...}}: { {method, tier} } in METHODS order. Lines that are notes or
-- continuation text are skipped. [Claude Sonnet 5.5, 2026-12-03]
local function ratings(content)
    local start = content:find("{{Compatibility/macOS", 1, true)
    if not start then return nil end
    local values = {}
    -- [ \t] and not %s around "=": %s would eat the newline after an empty value and hide the next line.
    -- [Claude Sonnet 5.5, 2026-12-03]
    for key, value in content:sub(start):gmatch("\n|[ \t]*([%w%- ]-)[ \t]*=[ \t]*([^\n|<]*)") do
        values[key:lower()] = value:lower():match("^%s*(%a+)")
    end
    local out = {}
    for _, m in ipairs(METHODS) do
        local tier = RATING[values[m[1]] or ""]
        if tier then out[#out + 1] = { method = m[2], tier = tier } end
    end
    return out
end

-- Pick the page: one naming this Steam app id wins; otherwise the best fuzzy title among pages that name no
-- other Steam id. [Claude Sonnet 5.5, 2026-12-03]
local function pick(pages, game)
    local fuzzy = {}
    for _, p in ipairs(pages) do
        local ids = steam_ids(p.content)
        if game.appId and ids[game.appId] then return p, true end
        if next(ids) == nil then fuzzy[#fuzzy + 1] = p end
    end
    return match.best(game.name, fuzzy), false
end

-- Answer -> result. `json` decodes. Returns a result table, or nil and an error for a failed request.
-- [Claude Sonnet 5.5, 2026-12-03]
function M.parse(response, game, json)
    if response.status ~= 200 then return nil, "http " .. tostring(response.status) end
    local ok, doc = pcall(json.decode, response.body)
    if not ok or type(doc) ~= "table" then return nil, "bad json" end
    if doc.error then return nil, "api: " .. tostring(doc.error.code or doc.error.info) end
    local page, exact = pick(util.wiki_pages(doc), game)
    if not page then return { state = "none" } end
    local link = util.wiki_link(PAGE, page.title)
    local rows = ratings(page.content) or {}
    if #rows == 0 then return { state = "none", title = page.title, url = link, exact = exact } end
    local best = rows[1]
    for _, r in ipairs(rows) do if r.tier > best.tier then best = r end end
    local details = {}
    for _, r in ipairs(rows) do details[#details + 1] = r.method .. ": " .. RATING_NAME[r.tier] end
    return {
        state = "ok", title = page.title, url = link, exact = exact, tier = best.tier,
        label = best.method .. ": " .. RATING_NAME[best.tier], details = details,
    }
end

return M
