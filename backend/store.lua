-- The cache, keyed by Steam app id: one row per game (name, last viewed, update signal) and one per game and source
-- (the parsed answer, when fetched, the signal it was fetched under, last failure). SQLite through the LuaJIT FFI to
-- the system libsqlite3; a JSON file when that library can't be loaded. Why both: the user chose SQLite with a JSON
-- fallback (2026-12-03), and some Linux systems ship only libsqlite3.so.0 or none. Both give the same functions.
-- [Claude Sonnet 5.5, 2026-12-03]
local ffi = require("ffi")

local M = {}

local SCHEMA = [[
CREATE TABLE IF NOT EXISTS apps (
    app_id INTEGER PRIMARY KEY,
    name TEXT,
    last_viewed INTEGER NOT NULL,
    signal TEXT,
    signal_checked INTEGER
);
CREATE TABLE IF NOT EXISTS results (
    app_id INTEGER NOT NULL REFERENCES apps(app_id) ON DELETE CASCADE,
    source TEXT NOT NULL,
    data TEXT,
    fetched_at INTEGER,
    signal TEXT,
    failed_at INTEGER,
    PRIMARY KEY (app_id, source)
);
CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT);
PRAGMA journal_mode = WAL;
PRAGMA foreign_keys = ON;
]]

local cdef_done = false
local function define()
    if cdef_done then return end
    cdef_done = true
    ffi.cdef [[
        typedef struct gkdb_sqlite3 gkdb_sqlite3;
        typedef struct gkdb_stmt gkdb_stmt;
        int sqlite3_open_v2(const char *filename, gkdb_sqlite3 **db, int flags, const char *vfs);
        int sqlite3_close_v2(gkdb_sqlite3 *db);
        int sqlite3_exec(gkdb_sqlite3 *db, const char *sql, void *cb, void *arg, char **err);
        const char *sqlite3_errmsg(gkdb_sqlite3 *db);
        int sqlite3_busy_timeout(gkdb_sqlite3 *db, int ms);
        int sqlite3_prepare_v2(gkdb_sqlite3 *db, const char *sql, int n, gkdb_stmt **stmt, const char **tail);
        int sqlite3_bind_int64(gkdb_stmt *stmt, int i, int64_t v);
        int sqlite3_bind_text(gkdb_stmt *stmt, int i, const char *v, int n, intptr_t destructor);
        int sqlite3_bind_null(gkdb_stmt *stmt, int i);
        int sqlite3_step(gkdb_stmt *stmt);
        int sqlite3_column_type(gkdb_stmt *stmt, int i);
        int64_t sqlite3_column_int64(gkdb_stmt *stmt, int i);
        const unsigned char *sqlite3_column_text(gkdb_stmt *stmt, int i);
        int sqlite3_column_bytes(gkdb_stmt *stmt, int i);
        int sqlite3_finalize(gkdb_stmt *stmt);
        int sqlite3_changes(gkdb_sqlite3 *db);
    ]]
end

local SQLITE_OK, SQLITE_ROW, SQLITE_DONE, SQLITE_NULL = 0, 100, 101, 5
local OPEN_FLAGS = 0x2 + 0x4 + 0x10000 -- READWRITE | CREATE | FULLMUTEX
local TRANSIENT = -1

-- Load the system SQLite. Names tried in order; Linux often has only the versioned .so.0 without a -dev package.
-- [Claude Sonnet 5.5, 2026-12-03]
function M.load_sqlite(names)
    define()
    for _, n in ipairs(names or { "sqlite3", "libsqlite3.so.0", "/usr/lib/libsqlite3.dylib" }) do
        local ok, lib = pcall(ffi.load, n)
        if ok then return lib end
    end
    return nil
end

-- SQLite-backed store at `path`. Returns nil and a reason if the library or the file can't be opened.
-- [Claude Sonnet 5.5, 2026-12-03]
function M.open_sqlite(path, json, lib)
    lib = lib or M.load_sqlite()
    if not lib then return nil, "libsqlite3 not found" end
    local pdb = ffi.new("gkdb_sqlite3*[1]")
    if lib.sqlite3_open_v2(path, pdb, OPEN_FLAGS, nil) ~= SQLITE_OK then
        local msg = pdb[0] ~= nil and ffi.string(lib.sqlite3_errmsg(pdb[0])) or "open failed"
        if pdb[0] ~= nil then lib.sqlite3_close_v2(pdb[0]) end
        return nil, msg
    end
    local db = pdb[0]
    lib.sqlite3_busy_timeout(db, 2000)
    if lib.sqlite3_exec(db, SCHEMA, nil, nil, nil) ~= SQLITE_OK then
        local msg = ffi.string(lib.sqlite3_errmsg(db))
        lib.sqlite3_close_v2(db)
        return nil, msg
    end

    -- Run one statement with positional values (number, string or nil); returns the rows as lists.
    -- [Claude Sonnet 5.5, 2026-12-03]
    local function run(sql, ...)
        local ps = ffi.new("gkdb_stmt*[1]")
        if lib.sqlite3_prepare_v2(db, sql, #sql, ps, nil) ~= SQLITE_OK then
            error("sqlite: " .. ffi.string(lib.sqlite3_errmsg(db)), 2)
        end
        local st = ps[0]
        local args = { n = select("#", ...), ... }
        for i = 1, args.n do
            local v = args[i]
            if v == nil then lib.sqlite3_bind_null(st, i)
            elseif type(v) == "number" then lib.sqlite3_bind_int64(st, i, v)
            else local s = tostring(v) lib.sqlite3_bind_text(st, i, s, #s, TRANSIENT) end
        end
        local rows = {}
        while true do
            local rc = lib.sqlite3_step(st)
            if rc == SQLITE_ROW then
                local row = {}
                for c = 0, 5 do
                    local t = lib.sqlite3_column_type(st, c)
                    if t == 1 then row[c + 1] = tonumber(lib.sqlite3_column_int64(st, c))
                    elseif t ~= SQLITE_NULL then
                        local p = lib.sqlite3_column_text(st, c)
                        if p ~= nil then row[c + 1] = ffi.string(p, lib.sqlite3_column_bytes(st, c)) end
                    end
                end
                rows[#rows + 1] = row
            elseif rc == SQLITE_DONE then
                break
            else
                local msg = ffi.string(lib.sqlite3_errmsg(db))
                lib.sqlite3_finalize(st)
                error("sqlite: " .. msg, 2)
            end
        end
        lib.sqlite3_finalize(st)
        return rows
    end

    local S = { kind = "sqlite" }
    function S.app(id)
        local r = run("SELECT name, last_viewed, signal, signal_checked FROM apps WHERE app_id = ?", id)[1]
        if not r then return nil end
        return { name = r[1], last_viewed = r[2], signal = r[3], signal_checked = r[4] }
    end
    function S.touch(id, name, now)
        run([[INSERT INTO apps (app_id, name, last_viewed) VALUES (?, ?, ?)
              ON CONFLICT(app_id) DO UPDATE SET last_viewed = excluded.last_viewed,
              name = COALESCE(excluded.name, apps.name)]], id, name, now)
    end
    function S.set_signal(id, signal, now)
        run("UPDATE apps SET signal = ?, signal_checked = ? WHERE app_id = ?", signal, now, id)
    end
    function S.results(id)
        local out = {}
        for _, r in ipairs(run("SELECT source, data, fetched_at, signal, failed_at FROM results WHERE app_id = ?", id)) do
            local ok, data = pcall(json.decode, r[2] or "null")
            out[r[1]] = { data = ok and data or nil, fetched_at = r[3], signal = r[4], failed_at = r[5] }
        end
        return out
    end
    function S.put_result(id, source, data, signal, now)
        run([[INSERT INTO results (app_id, source, data, fetched_at, signal, failed_at) VALUES (?, ?, ?, ?, ?, NULL)
              ON CONFLICT(app_id, source) DO UPDATE SET data = excluded.data, fetched_at = excluded.fetched_at,
              signal = excluded.signal, failed_at = NULL]], id, source, json.encode(data), now, signal)
    end
    function S.put_failure(id, source, now)
        run([[INSERT INTO results (app_id, source, failed_at) VALUES (?, ?, ?)
              ON CONFLICT(app_id, source) DO UPDATE SET failed_at = excluded.failed_at]], id, source, now)
    end
    function S.prune(before)
        run("DELETE FROM results WHERE app_id IN (SELECT app_id FROM apps WHERE last_viewed < ?)", before)
        run("DELETE FROM apps WHERE last_viewed < ?", before)
        return lib.sqlite3_changes(db)
    end
    function S.meta_get(key)
        local r = run("SELECT value FROM meta WHERE key = ?", key)[1]
        return r and r[1] or nil
    end
    function S.meta_set(key, value)
        run("INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            key, value ~= nil and tostring(value) or nil)
    end
    function S.close()
        if db ~= nil then lib.sqlite3_close_v2(db) db = nil end
    end
    return S
end

-- JSON-file store with the same functions. The whole file is read once and rewritten (temp file, then rename)
-- after each change. Why that is enough: a few hundred games at most, one write per page open.
-- [Claude Sonnet 5.5, 2026-12-03]
function M.open_json(path, json)
    local state = { apps = {}, results = {}, meta = {} }
    local f = io.open(path, "rb")
    if f then
        local ok, doc = pcall(json.decode, f:read("*a") or "")
        f:close()
        if ok and type(doc) == "table" then
            state.apps = type(doc.apps) == "table" and doc.apps or {}
            state.results = type(doc.results) == "table" and doc.results or {}
            state.meta = type(doc.meta) == "table" and doc.meta or {}
        end
    end
    local function save()
        local tmp = path .. ".tmp"
        local out = io.open(tmp, "wb")
        if not out then return end
        out:write(json.encode(state))
        out:close()
        os.rename(tmp, path)
    end
    -- JSON objects need string keys, so app ids are stored as text. [Claude Sonnet 5.5, 2026-12-03]
    local function k(id) return tostring(math.floor(id)) end

    local S = { kind = "json" }
    function S.app(id)
        local a = state.apps[k(id)]
        if not a then return nil end
        return { name = a.name, last_viewed = a.last_viewed, signal = a.signal, signal_checked = a.signal_checked }
    end
    function S.touch(id, name, now)
        local a = state.apps[k(id)] or {}
        a.last_viewed = now
        if name ~= nil then a.name = name end
        state.apps[k(id)] = a
        save()
    end
    function S.set_signal(id, signal, now)
        local a = state.apps[k(id)]
        if not a then return end
        a.signal, a.signal_checked = signal, now
        save()
    end
    function S.results(id)
        local out = {}
        for source, r in pairs(state.results[k(id)] or {}) do
            out[source] = { data = r.data, fetched_at = r.fetched_at, signal = r.signal, failed_at = r.failed_at }
        end
        return out
    end
    function S.put_result(id, source, data, signal, now)
        local all = state.results[k(id)] or {}
        all[source] = { data = data, fetched_at = now, signal = signal }
        state.results[k(id)] = all
        save()
    end
    function S.put_failure(id, source, now)
        local all = state.results[k(id)] or {}
        local r = all[source] or {}
        r.failed_at = now
        all[source] = r
        state.results[k(id)] = all
        save()
    end
    function S.prune(before)
        local n = 0
        for id, a in pairs(state.apps) do
            if (a.last_viewed or 0) < before then
                state.apps[id], state.results[id] = nil, nil
                n = n + 1
            end
        end
        if n > 0 then save() end
        return n
    end
    function S.meta_get(key) return state.meta[key] end
    function S.meta_set(key, value)
        state.meta[key] = value ~= nil and tostring(value) or nil
        save()
    end
    function S.close() end
    return S
end

-- SQLite at <dir>/cache.sqlite3, else JSON at <dir>/cache.json. Returns the store and, when it fell back, why.
-- [Claude Sonnet 5.5, 2026-12-03]
function M.open(dir, json)
    local s, why = M.open_sqlite(dir .. "/cache.sqlite3", json)
    if s then return s end
    return M.open_json(dir .. "/cache.json", json), why
end

return M
