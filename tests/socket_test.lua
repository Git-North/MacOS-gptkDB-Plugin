-- The real cli_socket.lua and main.lua under LuaJIT with nc as the client; Millennium's event loop is imitated with
-- poll(). Copied from steam-overlay-screenshot's socket test; the end checks this plugin's wiring and the compat
-- command with Millennium's http faked from fixtures. Run from the repo: luajit tests/socket_test.lua.
-- [Claude Sonnet 5.5, 2026-12-03]
local HERE = (arg[0]:match("^(.*)/") or ".")
package.path = HERE .. "/../backend/?.lua;" .. HERE .. "/?.lua;" .. package.path
local ffi = require("ffi")
ffi.cdef [[
    typedef struct { int fd; short events; short revents; } t_pollfd;
    int poll(t_pollfd *fds, unsigned long n, int timeout);
]]
local sock = require("cli_socket")
local json = require("json")

local parked, ready = {}, {}
local millennium = {
    start_coroutine = function(co) ready[#ready + 1] = co end,
    yield_readable = function(fd) parked[#parked + 1] = { fd = fd, co = coroutine.running() } coroutine.yield() end,
}
local logger = { info = function() end, warn = function(_, m) print("warn: " .. m) end }

local function pump()
    while #ready > 0 do assert(coroutine.resume(table.remove(ready, 1))) end
    for i = #parked, 1, -1 do
        local p = ffi.new("t_pollfd[1]")
        p[0].fd, p[0].events = parked[i].fd, 1
        if ffi.C.poll(p, 1, 0) > 0 then ready[#ready + 1] = table.remove(parked, i).co end
    end
end

local passed, failed = 0, 0
local function check(what, ok) if ok then passed = passed + 1 else failed = failed + 1 print("FAIL " .. what) end end

local dir = "/tmp/gkdb-sock-" .. os.time() .. "-" .. math.floor(os.clock() * 1e6)
os.execute("mkdir -m 700 '" .. dir .. "'")
local path = dir .. "/s.sock"
local getenv = os.getenv
os.getenv = function(k)
    if k == "GPTKDB_SOCKET" then return path end
    if k == "GPTKDB_DIR" then return dir .. "/data" end
    return getenv(k)
end

local function sh(c) local p = io.popen(c) local s = p:read("*a") p:close() return (s:gsub("%s+$", "")) end

local home = { HOME = "/h" }
check("own socket name", sock.socket_path(function(k) return home[k] end):match("/gptkdb%.sock$") ~= nil)

check("starts", sock.start(millennium, logger, function(line)
    if line == "boom" then error("handler broke") end
    return "answer:" .. line
end))
check("mode is 0600", sh("stat -f %Lp '" .. path .. "'") == "600")

local function request(line)
    local out = dir .. "/out"
    os.remove(out)
    os.execute("(printf '%s\\n' '" .. line .. "' | /usr/bin/nc -U '" .. path .. "' > '" .. out .. ".tmp'; mv '"
        .. out .. ".tmp' '" .. out .. "') >/dev/null 2>&1 &")
    local stop = os.time() + 5
    while os.time() < stop do
        pump()
        local f = io.open(out, "rb")
        if f then local s = f:read("*a") f:close() return s end
    end
end

check("one line in, one line out", request('{"cmd":"status"}') == 'answer:{"cmd":"status"}\n')
check("a failing handler still answers", (request("boom") or ""):find("handler broke", 1, true) ~= nil)
sock.stop()

-- The real entry point with Millennium's own modules faked: catches ffi declarations that clash between the
-- plugin's files and a broken wiring of socket, store and engine. [Claude Sonnet 5.5, 2026-12-03]
local function fixture(name)
    local f = assert(io.open(HERE .. "/fixtures/" .. name, "rb"))
    local d = f:read("*a")
    f:close()
    return d
end
local web = {
    applegamingwiki = "agw_search_hades.json", codeweavers = "cx_search_hades.html", ["fex%-emu"] = "fex_search_hades.json",
    protondb = "pdb_1145360.json", ISteamNews = "steamnews_1145360.json", appdetails = "steam_appdetails_1145360.json",
}
local asked = {}
millennium.version, millennium.ready = function() return "test" end, function() end
millennium.steam_path = function() return dir end
millennium.config = { get_all = function() return { crossover_delay_s = 0 } end }
package.preload["millennium"] = function() return millennium end
package.preload["logger"] = function() return logger end
package.preload["http"] = function()
    return { get = function(url, opts)
        asked[#asked + 1] = { url = url, ua = opts.user_agent }
        for pat, name in pairs(web) do
            if url:find(pat) then return { status = 200, body = fixture(name), headers = {} } end
        end
        return nil, "no fixture"
    end }
end
package.loaded["cli_socket"] = nil
sock = require("cli_socket")
require("main").on_load()
local status = json.decode(request('{"cmd":"status"}') or "null") or {}
check("main.lua answers status", status.ok == true and status.version == "0.1.0")
check("SQLite cache in use", status.store == "sqlite")
local answer = json.decode(request('{"cmd":"compat","appId":1145360,"name":"Hades"}') or "null") or {}
check("compat answers all five sources", answer.ok == true and #(answer.badges or {}) == 5)
-- Hades has a Mac version and AGW rates only its Rosetta 2 path, so Steam's "Native" leads. [Claude Sonnet 5.5, 2026-12-11]
check("overall verdict is Steam's Native", answer.overall and answer.overall.source == "steam" and answer.overall.label == "Native")
check("requests carry the plugin's user agent", asked[1] and asked[1].ua:find("MacOS%-gptkDB%-Plugin") ~= nil)
local view = json.decode(_G.gptkdb_view('{"appId":1145360,"name":"Hades"}'))
check("the scripts' view call answers from the cache", view.ok == true and view.due == false)
check("a bad call answers with an error, not a crash", json.decode(_G.gptkdb_view("{")).ok == false)
sock.stop()

os.execute("rm -rf '" .. dir .. "'")
print(passed .. " passed, " .. failed .. " failed")
os.exit(failed == 0 and 0 or 1)
