-- Read-only parsers for Steam's VDF files: text KeyValues (appmanifest_<id>.acf, libraryfolders.vdf) and the
-- binary appcache/appinfo.vdf. The text tokenizer comes from steam-overlay-screenshot's vdf.lua (same author);
-- that one only spliced one file, this one returns tables. Nothing here writes a Steam file.
-- [Claude Sonnet 5.5, 2026-12-03]
local M = {}

-- Text VDF -> nested tables with keys lowercased (Steam's own casing varies: "AppState", "buildid").
-- Returns nil and a reason on anything unexpected. [Claude Sonnet 5.5, 2026-12-03]
function M.parse_text(text)
    local pos = 1
    local function token()
        while true do
            local _, e = text:find("^[ \t\r\n]+", pos)
            if e then pos = e + 1 end
            local _, c = text:find("^//[^\n]*", pos)
            if not c then break end
            pos = c + 1
        end
        if pos > #text or text:find("^%z+$", pos) then return nil end
        local ch = text:sub(pos, pos)
        if ch == "{" or ch == "}" then
            pos = pos + 1
            return ch
        end
        assert(ch == '"', "unexpected character at byte " .. pos)
        local i = pos + 1
        while true do
            local j = text:find('[\\"]', i)
            assert(j, "unterminated string")
            if text:sub(j, j) == '"' then
                local s = text:sub(pos + 1, j - 1):gsub("\\(.)", { n = "\n", t = "\t", ["\\"] = "\\", ['"'] = '"' })
                pos = j + 1
                return "s", s
            end
            i = j + 2
        end
    end
    local function block(depth, top)
        assert(depth < 32, "nested too deeply")
        local node = {}
        while true do
            local kind, key = token()
            if kind == nil and top then return node end
            if kind == "}" then assert(not top, "unbalanced }") return node end
            assert(kind == "s", "expected a key")
            local k2, value = token()
            if k2 == "{" then
                node[key:lower()] = block(depth + 1, false)
            else
                assert(k2 == "s", "expected a value")
                node[key:lower()] = value
            end
        end
    end
    local ok, result = pcall(block, 0, true)
    if not ok then return nil, tostring(result) end
    return result
end

-- Little-endian integers from a byte string. Why by hand: plain Lua 5.1 / LuaJIT has no string.unpack.
-- [Claude Sonnet 5.5, 2026-12-03]
local function u32(s, i)
    local a, b, c, d = s:byte(i, i + 3)
    return a + b * 256 + c * 65536 + d * 16777216
end
local function i32(s, i)
    local v = u32(s, i)
    return v >= 2147483648 and v - 4294967296 or v
end

-- One app's keys from binary appinfo.vdf (format 0x07564428 or 0x07564429, the latter with a string table at the
-- end). Returns a nested table (keys lowercased) or nil and a reason. Only the app asked for is decoded; the others
-- are skipped by their size field. 64-bit values are kept as raw 8-byte strings (none are needed here).
-- [Claude Sonnet 5.5, 2026-12-03]
function M.appinfo(data, appid)
    if #data < 16 then return nil, "too short" end
    local magic = u32(data, 1)
    local v29 = magic == 0x07564429
    if not v29 and magic ~= 0x07564428 then return nil, string.format("unknown appinfo format %08x", magic) end
    local strings
    local pos = 9
    if v29 then
        local lo, hi = u32(data, 9), u32(data, 13)
        local at = hi * 4294967296 + lo + 1
        if at + 4 > #data + 1 then return nil, "bad string table offset" end
        local count = u32(data, at)
        strings = {}
        local p = at + 4
        for n = 0, count - 1 do
            local z = data:find("\0", p, true)
            if not z then return nil, "bad string table" end
            strings[n] = data:sub(p, z - 1)
            p = z + 1
        end
        pos = 17
    end
    while pos + 8 <= #data do
        local id, size = u32(data, pos), u32(data, pos + 4)
        if id == 0 then return nil, "not found" end
        if id == appid then
            -- header after size: infostate 4, last_updated 4, pics token 8, sha1 20, change number 4, binary sha1 20
            local p = pos + 8 + 60
            local stop = pos + 8 + size
            local function key()
                if v29 then
                    local k = strings[i32(data, p)]
                    p = p + 4
                    return k or "?"
                end
                local z = data:find("\0", p, true)
                local k = data:sub(p, z - 1)
                p = z + 1
                return k
            end
            local function node(depth)
                assert(depth < 32, "nested too deeply")
                local out = {}
                while p < stop do
                    local t = data:byte(p)
                    p = p + 1
                    if t == 8 then return out end
                    local k = key():lower()
                    if t == 0 then
                        out[k] = node(depth + 1)
                    elseif t == 1 then
                        local z = data:find("\0", p, true)
                        out[k] = data:sub(p, z - 1)
                        p = z + 1
                    elseif t == 2 then
                        out[k] = i32(data, p)
                        p = p + 4
                    elseif t == 7 or t == 10 then
                        out[k] = data:sub(p, p + 7)
                        p = p + 8
                    elseif t == 3 then
                        out[k] = data:sub(p, p + 3)
                        p = p + 4
                    else
                        error("unknown value type " .. t)
                    end
                end
                return out
            end
            local ok, tree = pcall(node, 0)
            if not ok then return nil, tostring(tree) end
            return tree
        end
        pos = pos + 8 + size
    end
    return nil, "not found"
end

return M
