-- ProtonDB adapter: the public summary JSON per Steam app id, the same one the existing ProtonDB plugins use.
-- Keyed by app id, so no title matching. [Claude Sonnet 5.5, 2026-12-03]
local M = { id = "protondb", name = "ProtonDB" }

local TIERS = {
    native = { 5, "Native" }, platinum = { 5, "Platinum" }, gold = { 4, "Gold" }, silver = { 3, "Silver" },
    bronze = { 2, "Bronze" }, borked = { 1, "Borked" },
}

function M.request(game)
    return "https://www.protondb.com/api/v1/reports/summaries/" .. math.floor(game.appId) .. ".json"
end

-- 404 means ProtonDB has no reports for the app: "none", not an error. "pending" (too few reports) is also
-- shown as no data. [Claude Sonnet 5.5, 2026-12-03]
function M.parse(response, game, json)
    local link = "https://www.protondb.com/app/" .. math.floor(game.appId)
    if response.status == 404 then return { state = "none", url = link, exact = true } end
    if response.status ~= 200 then return nil, "http " .. tostring(response.status) end
    local ok, doc = pcall(json.decode, response.body)
    if not ok or type(doc) ~= "table" then return nil, "bad json" end
    local tier = TIERS[tostring(doc.tier or ""):lower()]
    if not tier then return { state = "none", url = link, exact = true } end
    local details = { "Tier: " .. tier[2] }
    if type(doc.total) == "number" then details[#details + 1] = math.floor(doc.total) .. " reports" end
    if type(doc.confidence) == "string" then details[#details + 1] = "Confidence: " .. doc.confidence end
    local trend = TIERS[tostring(doc.trendingTier or ""):lower()]
    if trend and trend ~= tier then details[#details + 1] = "Trending: " .. trend[2] end
    -- score: ProtonDB's own 0-1 score as a percentage, for the badge's ring. [Claude Sonnet 5.5, 2026-12-03]
    local score = type(doc.score) == "number" and math.floor(doc.score * 100 + 0.5) or nil
    return { state = "ok", title = game.name, url = link, exact = true, tier = tier[1], label = tier[2],
        details = details, score = score }
end

return M
