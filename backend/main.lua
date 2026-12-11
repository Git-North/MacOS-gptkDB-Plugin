-- Plugin entry: wires Millennium's HTTP, config and Steam path to compat.lua, exposes the two calls the library and
-- store scripts make, and starts the socket. Layout follows steam-overlay-screenshot's main.lua.
-- [Claude Sonnet 5.5, 2026-12-03]
local logger     = require("logger")
local millennium = require("millennium")
local json       = require("json")
local http       = require("http")
local ffi        = require("ffi")
local compat     = require("compat")
local settings   = require("settings")
local store      = require("store")
local cli_socket = require("cli_socket")
local curl       = require("curl")

local VERSION = "0.1.0"
-- Names the plugin, nothing about the user. Why not a browser string: the sites can see who asks and how often.
-- [Claude Sonnet 5.5, 2026-12-03]
local USER_AGENT = "Mozilla/5.0 (compatible; MacOS-gptkDB-Plugin/" .. VERSION .. ")"

local function log(msg) logger:info("gptkdb: " .. msg) end

if ffi.os ~= "Windows" then ffi.cdef [[ int mkdir(const char *path, unsigned int mode); ]] end

-- Make each missing folder of path (mode 0700). [Claude Sonnet 5.5, 2026-12-03]
local function mkdir_p(path)
    local so_far = ""
    for part in path:gmatch("[^/]+") do
        so_far = so_far .. "/" .. part
        ffi.C.mkdir(so_far, 448)
    end
end

-- Where the cache lives: $GPTKDB_DIR, else next to Millennium's own data. [Claude Sonnet 5.5, 2026-12-03]
local function data_dir()
    local override = os.getenv("GPTKDB_DIR")
    if override and override ~= "" then return override end
    local home = os.getenv("HOME") or ""
    if ffi.os == "OSX" then return home .. "/Library/Application Support/Millennium/gptkdb" end
    local xdg = os.getenv("XDG_DATA_HOME")
    if xdg and xdg ~= "" then return xdg .. "/millennium/gptkdb" end
    return home .. "/.local/share/millennium/gptkdb"
end

-- Steam's data folder: where Millennium says, then the usual places; the first with an appcache or steamapps
-- folder. Why a search: on macOS Millennium may name the app bundle, not the data folder (unverified).
-- [Claude Sonnet 5.5, 2026-12-03]
local function steam_root()
    local home = os.getenv("HOME") or ""
    local ok, said = pcall(millennium.steam_path)
    local candidates = { ok and said or nil, home .. "/Library/Application Support/Steam", home .. "/.local/share/Steam",
        home .. "/.steam/steam" }
    for _, c in ipairs(candidates) do
        if c and c ~= "" then
            local f = io.open(c .. "/steamapps/libraryfolders.vdf", "rb") or io.open(c .. "/appcache/appinfo.vdf", "rb")
            if f then f:close() return c end
        end
    end
end

local cache, engine

local said_curl = false

-- One GET with a timeout; nil and the error when the request itself failed. A rejected certificate is retried
-- with the system's curl (see curl.lua), logged once per load. Not on Windows: curl.lua quotes for a Unix shell,
-- and cmd.exe would read the URL differently. [Claude Sonnet 5.5, 2026-12-11]
local function http_get(url)
    local res, err = http.get(url, { timeout = 15, user_agent = USER_AGENT, follow_redirects = true })
    if res then return { status = res.status, body = res.body or "" } end
    if ffi.os == "Windows" or not curl.is_cert_error(err) then return nil, err end
    if not said_curl then
        said_curl = true
        log("certificate rejected (" .. tostring(err) .. "); using the system curl")
    end
    return curl.fetch(url, USER_AGENT, 15)
end

local function current_settings()
    local ok, raw = pcall(millennium.config.get_all)
    return settings.resolve(ok and raw or nil, ffi.os, ffi.arch)
end

-- Calls from the scripts: one JSON string in ({"appId":N,"name":"..."}), one JSON string out. Why strings:
-- Millennium passes an object argument as its values in key order, which is easy to get wrong.
-- [Claude Sonnet 5.5, 2026-12-03]
local function call(step, payload)
    local ok, out = pcall(function()
        local req = json.decode(payload)
        local app_id = tonumber(req.appId)
        if not app_id or app_id < 1 then return { ok = false, error = "bad appId" } end
        local name = type(req.name) == "string" and req.name or nil
        return engine[step](app_id, name)
    end)
    if not ok then
        logger:warn("gptkdb: " .. step .. " failed: " .. tostring(out))
        return json.encode({ ok = false, error = tostring(out) })
    end
    return json.encode(out)
end

-- `---@ffi` lines tell starlight these globals are called from the scripts; it refuses to pack without them.
-- [Claude Sonnet 5.5, 2026-12-03]
---@ffi
---@param payload string
---@return string
function gptkdb_view(payload) return call("view", payload) end

---@ffi
---@param payload string
---@return string
function gptkdb_refresh(payload) return call("refresh", payload) end

-- The plugin settings page asks which default priorities apply here. [Claude Sonnet 5.5, 2026-12-03]
---@ffi
---@return string
function gptkdb_defaults()
    return json.encode({ priorities = settings.default_priorities(ffi.os, ffi.arch), os = ffi.os, arch = ffi.arch })
end

local function on_load()
    local dir = data_dir()
    mkdir_p(dir)
    local why
    cache, why = store.open(dir, json)
    if why then logger:warn("gptkdb: SQLite unavailable (" .. tostring(why) .. "), using a JSON file") end
    engine = compat.new({
        now = os.time, http_get = http_get, json = json, store = cache, settings = current_settings,
        steam_root = steam_root(), log = log, version = VERSION,
    })
    log("backend loaded (" .. cache.kind .. " cache, Millennium " .. millennium.version() .. ")")
    millennium.ready()
    cli_socket.start(millennium, logger, function(line)
        local ok, request = pcall(json.decode, line)
        return json.encode(engine.handle(ok and request or nil))
    end)
end

local function on_unload()
    cli_socket.stop()
    if cache then cache.close() end
    log("backend unloaded")
end

return { on_load = on_load, on_unload = on_unload }
