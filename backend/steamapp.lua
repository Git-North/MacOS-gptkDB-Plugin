-- What Steam itself knows about a game, read from local files only: its name and an update signal (the public
-- branch's buildid). Order: appmanifest of an installed copy, then Steam's appinfo.vdf cache. Why local first: no
-- network and no third party; SteamDB is ruled out by its FAQ (plan note, 2026-12-03). Games found in neither get
-- a signal from Steam's news API in compat.lua. [Claude Sonnet 5.5, 2026-12-03]
local vdf = require("vdf")

local M = {}

local function read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
end

-- Steam library folders: the main one plus every "path" in libraryfolders.vdf. [Claude Sonnet 5.5, 2026-12-03]
function M.libraries(steam_root)
    local out, seen = {}, {}
    local function add(p)
        if p and p ~= "" and not seen[p] then seen[p] = true out[#out + 1] = p end
    end
    add(steam_root)
    local text = read(steam_root .. "/steamapps/libraryfolders.vdf")
    local tree = text and vdf.parse_text(text)
    local folders = tree and tree.libraryfolders
    if type(folders) == "table" then
        for _, f in pairs(folders) do
            if type(f) == "table" then add(f.path) end
        end
    end
    return out
end

-- { name, buildid, from } for an installed copy, or nil. [Claude Sonnet 5.5, 2026-12-03]
function M.from_manifest(steam_root, appid)
    for _, lib in ipairs(M.libraries(steam_root)) do
        local text = read(lib .. "/steamapps/appmanifest_" .. appid .. ".acf")
        local tree = text and vdf.parse_text(text)
        local st = tree and tree.appstate
        if type(st) == "table" and st.buildid then
            return { name = st.name, buildid = tostring(st.buildid), from = "appmanifest" }
        end
    end
end

-- { name, buildid, from } from appcache/appinfo.vdf, or nil. Which apps Steam keeps there (owned only, or also
-- store pages you opened) is not known yet: a real-Steam test. [Claude Sonnet 5.5, 2026-12-03]
function M.from_appinfo(steam_root, appid)
    local data = read(steam_root .. "/appcache/appinfo.vdf")
    if not data then return nil end
    local tree = vdf.appinfo(data, appid)
    local info = tree and tree.appinfo
    if type(info) ~= "table" then return nil end
    local common = type(info.common) == "table" and info.common or {}
    local depots = type(info.depots) == "table" and info.depots or {}
    local public = type(depots.branches) == "table" and depots.branches.public or nil
    local buildid = type(public) == "table" and public.buildid or nil
    return { name = common.name, buildid = buildid and tostring(buildid) or nil, from = "appinfo" }
end

-- Name and signal from whichever local file has them. `signal` is "build:<id>" or nil. [Claude Sonnet 5.5, 2026-12-03]
function M.lookup(steam_root, appid)
    if not steam_root then return {} end
    local found = M.from_manifest(steam_root, appid) or M.from_appinfo(steam_root, appid) or {}
    return { name = found.name, signal = found.buildid and ("build:" .. found.buildid) or nil, from = found.from }
end

-- Steam news API request for the news fallback. Keyless, within Steam Web API terms. [Claude Sonnet 5.5, 2026-12-03]
function M.news_request(appid)
    return "https://api.steampowered.com/ISteamNews/GetNewsForApp/v2/?appid=" .. math.floor(appid)
        .. "&count=20&maxlength=1&feeds=steam_community_announcements"
end

-- Newest patch-notes date from a news answer as "news:<unix time>", or nil. Why patch notes only: other news
-- (merchandise, events) is not an update of the game. [Claude Sonnet 5.5, 2026-12-03]
function M.news_signal(body, json)
    local ok, doc = pcall(json.decode, body)
    local items = ok and type(doc) == "table" and type(doc.appnews) == "table" and doc.appnews.newsitems or nil
    if type(items) ~= "table" then return nil end
    local newest
    for _, item in ipairs(items) do
        local tagged = false
        for _, t in ipairs(type(item.tags) == "table" and item.tags or {}) do
            if t == "patchnotes" then tagged = true end
        end
        if tagged and type(item.date) == "number" and (not newest or item.date > newest) then newest = item.date end
    end
    return newest and ("news:" .. math.floor(newest)) or nil
end

return M
