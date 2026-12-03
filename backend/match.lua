-- Fuzzy title matching for sources that only know games by name. Normalizes both titles, refuses pairs whose
-- numbers differ, then scores with a Levenshtein ratio. Why: the user chose fuzzy matching with a threshold
-- (2026-12-03), and a sequel ("Hades" vs "Hades II") is the commonest wrong match, which a plain score lets
-- through. [Claude Sonnet 5.5, 2026-12-03]
local M = {}

M.THRESHOLD = 0.85

local ROMAN = { ii = "2", iii = "3", iv = "4", v = "5", vi = "6", vii = "7", viii = "8", ix = "9", x = "10",
    xi = "11", xii = "12", xiii = "13" }

-- HTML entities seen in the sources' titles. Why only these: titles are short and the sources escape little.
-- [Claude Sonnet 5.5, 2026-12-03]
local ENTITIES = { amp = "&", quot = '"', apos = "'", lt = "<", gt = ">", nbsp = " ", ["#39"] = "'",
    ["#039"] = "'", ["#x27"] = "'" }

function M.unescape(s)
    return (s:gsub("&(#?%w+);", function(e) return ENTITIES[e:lower()] end))
end

-- Lowercase words with the marks Steam and the wikis disagree on taken out: trademark signs, punctuation,
-- "&" vs "and", roman numerals vs digits. [Claude Sonnet 5.5, 2026-12-03]
function M.normalize(title)
    local s = M.unescape(title or ""):lower()
    s = s:gsub("\226\132\162", " "):gsub("\194\174", " "):gsub("\194\169", " ") -- ™ ® ©
    s = s:gsub("&", " and ")
    s = s:gsub("[%p]", function(c) return c == "'" and "" or " " end)
    local words = {}
    for w in s:gmatch("%S+") do words[#words + 1] = ROMAN[w] or w end
    return table.concat(words, " ")
end

local function numbers(s)
    local out = {}
    for n in s:gmatch("%d+") do out[#out + 1] = tostring(tonumber(n)) end
    return table.concat(out, ",")
end

-- Levenshtein distance on bytes, two rows. Why bytes: titles are mostly ASCII after normalize, and an
-- accented letter only costs one more edit. [Claude Sonnet 5.5, 2026-12-03]
local function distance(a, b)
    if a == b then return 0 end
    local prev, cur = {}, {}
    for j = 0, #b do prev[j] = j end
    for i = 1, #a do
        cur[0] = i
        local ca = a:byte(i)
        for j = 1, #b do
            local cost = (ca == b:byte(j)) and 0 or 1
            cur[j] = math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
        end
        prev, cur = cur, prev
    end
    return prev[#b]
end

-- Similarity from 0 to 1 of two titles; 0 when their numbers differ (sequels, years, "2077").
-- [Claude Sonnet 5.5, 2026-12-03]
function M.score(a, b)
    local na, nb = M.normalize(a), M.normalize(b)
    if na == "" or nb == "" then return 0 end
    if numbers(na) ~= numbers(nb) then return 0 end
    local longest = math.max(#na, #nb)
    return 1 - distance(na, nb) / longest
end

-- Best candidate at or above the threshold, or nil. `candidates` is a list of tables with a `title`; ties keep the
-- first, which is the source's own ranking. [Claude Sonnet 5.5, 2026-12-03]
function M.best(name, candidates, threshold)
    threshold = threshold or M.THRESHOLD
    local best, best_score
    for _, c in ipairs(candidates) do
        local s = M.score(name, c.title)
        if s >= threshold and (not best_score or s > best_score) then best, best_score = c, s end
    end
    return best, best_score
end

return M
