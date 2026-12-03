-- Minimal JSON for the tests only, standing in for Millennium's cjson, which plain LuaJIT lacks. Decodes objects,
-- arrays, strings (with \u escapes), numbers, true/false/null; encodes the same. null decodes to nil.
-- [Claude Sonnet 5.5, 2026-12-03]
local M = {}

local function utf8(cp)
    if cp < 0x80 then return string.char(cp) end
    if cp < 0x800 then return string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64) end
    if cp < 0x10000 then
        return string.char(0xE0 + math.floor(cp / 4096), 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
    end
    return string.char(0xF0 + math.floor(cp / 262144), 0x80 + math.floor(cp / 4096) % 64,
        0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
end

function M.decode(s)
    local pos = 1
    local function ws() pos = s:find("[^ \t\r\n]", pos) or #s + 1 end
    local value
    local function str()
        local out = {}
        pos = pos + 1
        while true do
            local c = s:sub(pos, pos)
            if c == "" then error("unterminated string") end
            if c == '"' then pos = pos + 1 return table.concat(out) end
            if c == "\\" then
                local e = s:sub(pos + 1, pos + 1)
                if e == "u" then
                    local cp = tonumber(s:sub(pos + 2, pos + 5), 16)
                    pos = pos + 6
                    if cp >= 0xD800 and cp < 0xDC00 and s:sub(pos, pos + 1) == "\\u" then
                        local lo = tonumber(s:sub(pos + 2, pos + 5), 16)
                        cp = 0x10000 + (cp - 0xD800) * 1024 + (lo - 0xDC00)
                        pos = pos + 6
                    end
                    out[#out + 1] = utf8(cp)
                else
                    local map = { n = "\n", t = "\t", r = "\r", b = "\b", f = "\f" }
                    out[#out + 1] = map[e] or e
                    pos = pos + 2
                end
            else
                local j = s:find('["\\]', pos) or #s + 1
                out[#out + 1] = s:sub(pos, j - 1)
                pos = j
            end
        end
    end
    function value()
        ws()
        local c = s:sub(pos, pos)
        if c == "{" then
            local t = {}
            pos = pos + 1
            ws()
            if s:sub(pos, pos) == "}" then pos = pos + 1 return t end
            while true do
                ws()
                local k = str()
                ws()
                assert(s:sub(pos, pos) == ":", "expected :")
                pos = pos + 1
                t[k] = value()
                ws()
                local d = s:sub(pos, pos)
                pos = pos + 1
                if d == "}" then return t end
                assert(d == ",", "expected , in object")
            end
        elseif c == "[" then
            local t = {}
            pos = pos + 1
            ws()
            if s:sub(pos, pos) == "]" then pos = pos + 1 return t end
            local n = 0
            while true do
                n = n + 1
                t[n] = value()
                ws()
                local d = s:sub(pos, pos)
                pos = pos + 1
                if d == "]" then return t end
                assert(d == ",", "expected , in array")
            end
        elseif c == '"' then
            return str()
        elseif s:find("^true", pos) then pos = pos + 4 return true
        elseif s:find("^false", pos) then pos = pos + 5 return false
        elseif s:find("^null", pos) then pos = pos + 4 return nil
        else
            local num = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
            assert(num and num ~= "", "unexpected character at " .. pos)
            pos = pos + #num
            return tonumber(num)
        end
    end
    local v = value()
    ws()
    assert(pos > #s, "trailing text")
    return v
end

local function enc(v, out)
    local t = type(v)
    if t == "nil" then out[#out + 1] = "null"
    elseif t == "boolean" then out[#out + 1] = tostring(v)
    elseif t == "number" then out[#out + 1] = (v == math.floor(v)) and string.format("%d", v) or tostring(v)
    elseif t == "string" then
        out[#out + 1] = '"' .. v:gsub('[%c"\\]', function(c)
            local map = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\t"] = "\\t", ["\r"] = "\\r" }
            return map[c] or string.format("\\u%04x", c:byte())
        end) .. '"'
    elseif t == "table" then
        if #v > 0 or next(v) == nil then
            out[#out + 1] = "["
            for i, x in ipairs(v) do if i > 1 then out[#out + 1] = "," end enc(x, out) end
            out[#out + 1] = "]"
        else
            out[#out + 1] = "{"
            local first = true
            for k, x in pairs(v) do
                if not first then out[#out + 1] = "," end
                first = false
                enc(tostring(k), out)
                out[#out + 1] = ":"
                enc(x, out)
            end
            out[#out + 1] = "}"
        end
    else error("cannot encode " .. t) end
end

function M.encode(v)
    local out = {}
    enc(v, out)
    return table.concat(out)
end

return M
