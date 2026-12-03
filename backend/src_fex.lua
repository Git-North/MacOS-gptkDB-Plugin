-- FEX-Emu wiki adapter: one api.php search returns the pages' wikitext; each game page's infobox has
-- `steamappid` and `compat` (Playable, In-Game, Crashes, Unplayable, Unknown). Why the infobox and not only the
-- Playable category's titles: it also says "unplayable" and gives the Steam id for an exact match (checked
-- 2026-12-03). [Claude Sonnet 5.5, 2026-12-03]
local util = require("util")
local match = require("match")

local M = { id = "fex", name = "FEX-Emu" }

local API = "https://wiki.fex-emu.com/api.php"
local PAGE = "https://wiki.fex-emu.com/index.php/"

-- Wiki value -> tier and the word shown. "Plyable" and "Unlayable" are typos that exist on the wiki.
-- [Claude Sonnet 5.5, 2026-12-03]
local COMPAT = {
    playable = { 4, "Playable" }, plyable = { 4, "Playable" }, ["in-game"] = { 3, "In-game" },
    ingame = { 3, "In-game" }, crashes = { 2, "Crashes" }, unplayable = { 1, "Unplayable" },
    unlayable = { 1, "Unplayable" },
}

function M.request(game)
    return API .. "?action=query&generator=search&gsrnamespace=0&gsrlimit=5&prop=revisions&rvprop=content"
        .. "&rvslots=main&format=json&formatversion=2&gsrsearch=" .. util.urlencode(game.name)
end

local function field(content, name)
    -- [ \t] for the same reason as in src_agw.lua: %s would run into the next line. [Claude Sonnet 5.5, 2026-12-03]
    local v = content:match("\n|[ \t]*" .. name .. "[ \t]*=[ \t]*([^\n]*)")
    return v and v:match("^%s*(.-)%s*$") or nil
end

-- A page naming this Steam id wins; otherwise the best fuzzy title among pages without a different id.
-- [Claude Sonnet 5.5, 2026-12-03]
local function pick(pages, game)
    local fuzzy = {}
    for _, p in ipairs(pages) do
        local id = tonumber(field(p.content, "steamappid") or "")
        if game.appId and id == game.appId then return p, true end
        if not id then fuzzy[#fuzzy + 1] = p end
    end
    return match.best(game.name, fuzzy), false
end

function M.parse(response, game, json)
    if response.status ~= 200 then return nil, "http " .. tostring(response.status) end
    local ok, doc = pcall(json.decode, response.body)
    if not ok or type(doc) ~= "table" then return nil, "bad json" end
    if doc.error then return nil, "api: " .. tostring(doc.error.code or doc.error.info) end
    local page, exact = pick(util.wiki_pages(doc), game)
    if not page then return { state = "none" } end
    local link = util.wiki_link(PAGE, page.title)
    local compat = (field(page.content, "compat") or ""):lower():gsub("%s", "")
    local known = COMPAT[compat]
    if not known then return { state = "none", title = page.title, url = link, exact = exact } end
    local details = { "FEX: " .. known[2] }
    local tested = field(page.content, "testedos")
    if tested and tested ~= "" then details[#details + 1] = "Tested on: " .. tested end
    return { state = "ok", title = page.title, url = link, exact = exact, tier = known[1], label = known[2],
        details = details }
end

return M
