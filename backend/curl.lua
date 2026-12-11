-- Second way to fetch a page: the system's curl command, for when Millennium's own HTTP client rejects a site's
-- certificate. Why: Millennium's OpenSSL trusts only /etc/ssl/cert.pem, so HTTPS filtering (seen with AdGuard,
-- 2026-12-11) breaks every request; Apple's curl follows the Mac's trust settings. Certificates are still checked.
-- [Claude Sonnet 5.5, 2026-12-11]
local M = {}

M.PATH = "/usr/bin/curl"

-- libcurl's texts for "I don't trust this server's certificate". Only these fall back: a timeout or a dead network
-- would fail the same way twice and block the backend for twice as long. [Claude Sonnet 5.5, 2026-12-11]
function M.is_cert_error(err)
    local e = tostring(err or ""):lower()
    return e:find("peer certificate", 1, true) ~= nil or e:find("ssl ca cert", 1, true) ~= nil
end

-- One shell word, whatever is inside. [Claude Sonnet 5.5, 2026-12-11]
local function quote(s) return "'" .. s:gsub("'", "'\\''") .. "'" end

-- GET over HTTPS only -> { status, body }, or nil and an error. `-q` (must come first) skips ~/.curlrc, which
-- could turn certificate checks off. The shell prints curl's exit code last, so a cut-off transfer is not taken
-- for an answer. [Claude Sonnet 5.5, 2026-12-11]
function M.fetch(url, user_agent, timeout)
    if not url:match("^https://") then return nil, "curl: not an https url" end
    local cmd = quote(M.PATH) .. " -q -sS -L --proto '=https' --proto-redir '=https' --max-filesize 8388608"
        .. " --max-time " .. math.floor(timeout) .. " -A " .. quote(user_agent) .. " -w '\\n%{http_code}'"
        .. " --url " .. quote(url) .. " 2>/dev/null; printf '\\n%d' $?"
    local pipe = io.popen(cmd, "r")
    if not pipe then return nil, "curl: could not start" end
    local out = pipe:read("*a") or ""
    pipe:close()
    local body, status, code = out:match("^(.*)\n(%d%d%d)\n(%d+)$")
    if code ~= "0" or status == "000" then
        return nil, "curl: failed (exit " .. tostring(code or out:match("(%d+)$")) .. ")"
    end
    return { status = tonumber(status), body = body }
end

return M
