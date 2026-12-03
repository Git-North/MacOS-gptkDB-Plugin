-- CodeWeavers CrossOver compatibility database adapter: the site's own search URL, one request per game; each
-- result row already holds its link and its stars, so no second request. Why a search page and not an API: there
-- is none (checked 2026-12-02); robots.txt allows /compatibility. The polite gap between requests is in
-- compat.lua. [Claude Sonnet 5.5, 2026-12-03]
local util = require("util")
local match = require("match")

local M = { id = "crossover", name = "CrossOver" }

local SITE = "https://www.codeweavers.com"

function M.request(game)
    return SITE .. "/compatibility?search=app&name=" .. util.urlencode(game.name)
end

-- Rows of the results table: { title, href, stars }. Stars are the `<li class="active">` items; an unrated
-- app shows none active (outline stars or question marks). [Claude Sonnet 5.5, 2026-12-03]
function M.rows(html)
    local out = {}
    local body = html:match("<tbody>(.-)</tbody>") or ""
    for row in body:gmatch("<tr[^>]*>(.-)</tr>") do
        local href, title = row:match('<a href="(/compatibility/crossover/[^"]+)">(.-)</a>')
        if href then
            local stars = select(2, row:gsub('<li class="active">', ""))
            out[#out + 1] = { title = match.unescape(title:gsub("<[^>]+>", "")), href = href, stars = stars }
        end
    end
    return out
end

-- Answer -> result; a page without rows is "none". Why no check that it is a results page: a page with no
-- matches has not been seen yet, and marking it an error would retry it every hour. [Claude Sonnet 5.5, 2026-12-03]
function M.parse(response, game)
    if response.status ~= 200 then return nil, "http " .. tostring(response.status) end
    local row = match.best(game.name, M.rows(response.body))
    if not row then return { state = "none" } end
    local link = SITE .. row.href
    if row.stars < 1 or row.stars > 5 then return { state = "none", title = row.title, url = link } end
    return {
        state = "ok", title = row.title, url = link, tier = row.stars,
        label = row.stars .. (row.stars == 1 and " star" or " stars"),
        details = { row.stars .. " of 5 stars in CodeWeavers' database" },
    }
end

return M
