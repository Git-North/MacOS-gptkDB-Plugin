-- Steam adapter: the store's appdetails JSON says whether a game has a macOS version. Keyed by app id, so no title
-- matching. Why a source of its own: no other source reliably says "there is a Mac port", so games AppleGamingWiki
-- misses showed ProtonDB's Linux/Proton tier instead of Native (user's bug report, 2026-12-11). The endpoint is
-- Steam's own but undocumented. [Claude Sonnet 5.5, 2026-12-11]
local M = { id = "steam", name = "Steam" }

function M.request(game)
    return "https://store.steampowered.com/api/appdetails?appids=" .. math.floor(game.appId) .. "&filters=platforms"
end

-- A Mac version is the top rating, "Native". No Mac version, or an app the store won't describe (success false:
-- delisted, region-locked), is "none", not an error. Anything else (rate limit, bad body) is a failure, so the old
-- answer stays and it is retried. [Claude Sonnet 5.5, 2026-12-11]
function M.parse(response, game, json)
    if response.status ~= 200 then return nil, "http " .. tostring(response.status) end
    local ok, doc = pcall(json.decode, response.body)
    local app = ok and type(doc) == "table" and doc[tostring(math.floor(game.appId))] or nil
    if type(app) ~= "table" then return nil, "bad json" end
    local link = "https://store.steampowered.com/app/" .. math.floor(game.appId)
    if app.success ~= true then return { state = "none", url = link, exact = true } end
    local platforms = type(app.data) == "table" and app.data.platforms or nil
    if type(platforms) ~= "table" then return nil, "no platforms" end
    if platforms.mac ~= true then
        return { state = "none", url = link, exact = true, details = { "No macOS version on Steam" } }
    end
    return { state = "ok", title = game.name, url = link, exact = true, tier = 5, label = "Native",
        details = { "Steam lists a macOS version" } }
end

return M
