-- The plugin's settings: names, defaults and limits, read from Millennium's per-plugin config (millennium.config).
-- An unset or invalid key means the default. Why defaults here and not in Millennium: Millennium has no declared
-- settings, only a key/value store (checked 2026-12-03). [Claude Sonnet 5.5, 2026-12-03]
local M = {}

M.SOURCES = { "steam", "agw", "crossover", "fex", "protondb" }

-- Default priority per source by system: macOS puts the Mac sources first, Linux on ARM (Asahi) FEX and ProtonDB,
-- other systems ProtonDB. Higher goes first; 0 hides the source (user decision 2026-12-03). The Steam source only
-- reads the macOS flag, so it is off (0) everywhere but macOS. [Claude Sonnet 5.5, 2026-12-11]
function M.default_priorities(os_name, arch)
    if os_name == "OSX" then return { steam = 50, agw = 40, crossover = 30, fex = 20, protondb = 10 } end
    if os_name == "Linux" and arch == "arm64" then return { fex = 40, protondb = 30, agw = 20, crossover = 10, steam = 0 } end
    return { protondb = 40, agw = 30, crossover = 20, fex = 10, steam = 0 }
end

-- Key -> { default, min, max }. Priorities are added by M.spec. [Claude Sonnet 5.5, 2026-12-03]
function M.spec(os_name, arch)
    local spec = {
        refetch_days = { 7, 1, 365 },
        keep_months = { 6, 1, 120 },
        crossover_delay_s = { 100, 0, 3600 },
    }
    for source, p in pairs(M.default_priorities(os_name, arch)) do spec["priority_" .. source] = { p, 0, 1000 } end
    return spec
end

-- Settings table from a raw config table (whatever millennium.config.get_all returned, or nil).
-- [Claude Sonnet 5.5, 2026-12-03]
function M.resolve(raw, os_name, arch)
    raw = type(raw) == "table" and raw or {}
    local out = {}
    for key, s in pairs(M.spec(os_name, arch)) do
        local v = tonumber(raw[key])
        if v == nil or v ~= v then v = s[1] end
        out[key] = math.max(s[2], math.min(s[3], math.floor(v)))
    end
    out.priority = {}
    for _, source in ipairs(M.SOURCES) do out.priority[source] = out["priority_" .. source] end
    return out
end

return M
