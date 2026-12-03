-- Small helpers the source adapters share. [Claude Sonnet 5.5, 2026-12-03]
local M = {}

-- Percent-encode for a query value or a path part (RFC 3986 unreserved kept). [Claude Sonnet 5.5, 2026-12-03]
function M.urlencode(s)
    return (tostring(s):gsub("[^%w%-%._~]", function(c) return string.format("%%%02X", c:byte()) end))
end

-- A wiki page link from its title: spaces become underscores, the rest is encoded except "/" and ":", which
-- MediaWiki keeps readable. [Claude Sonnet 5.5, 2026-12-03]
function M.wiki_link(base, title)
    local t = M.urlencode(title:gsub(" ", "_")):gsub("%%2F", "/"):gsub("%%3A", ":")
    return base .. t
end

-- The pages of a MediaWiki `generator=search` + `prop=revisions` answer (formatversion 2), as
-- { title, index, content } sorted by the wiki's own rank. Empty when the search found nothing.
-- [Claude Sonnet 5.5, 2026-12-03]
function M.wiki_pages(doc)
    local out = {}
    local pages = type(doc) == "table" and type(doc.query) == "table" and doc.query.pages or {}
    for _, p in ipairs(pages) do
        local rev = type(p.revisions) == "table" and p.revisions[1] or nil
        local content = rev and rev.slots and rev.slots.main and rev.slots.main.content or ""
        out[#out + 1] = { title = p.title, index = tonumber(p.index) or 1e9, content = content }
    end
    table.sort(out, function(a, b) return a.index < b.index end)
    return out
end

-- Tier names shared by every source, so badges and the overall verdict compare across sources.
-- [Claude Sonnet 5.5, 2026-12-03]
M.TIER_NAMES = { [5] = "Great", [4] = "Good", [3] = "Limited", [2] = "Poor", [1] = "Broken" }

return M
