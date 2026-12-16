-- SPDX-License-Identifier: MIT
local Manifest = require("maki_agents.manifest")
local M = {}

local MAX_BYTES = 65536

-- The only supported fields are native session model and thinking settings.
-- Never allow local preferences to replace a persona, tools, or permissions.
function M.parse(text, decode)
    if type(text) ~= "string" or #text > MAX_BYTES then
        return nil, "preferences must be a text file of at most 64 KiB"
    end
    if not text:find("%S") then return {} end
    local ok, value, err = pcall(decode, text)
    if not ok or err or type(value) ~= "table" then
        return nil, "invalid preferences YAML mapping"
    end
    for name, profile in pairs(value) do
        if not Manifest.valid_name(name) or type(profile) ~= "table" then
            return nil, "expected agent names mapped to model preferences"
        end
        for key, setting in pairs(profile) do
            if key ~= "model" and key ~= "thinking" then
                return nil, "unsupported agent preference field"
            end
            if not Manifest.valid_setting(setting) then
                return nil, "model and thinking must be non-empty single-line strings"
            end
        end
    end
    return value
end

function M.load(host)
    local config = host.env.config_dir()
    if not config then return {} end
    local path = host.fs.joinpath(config, "agent-models.yaml")
    local meta, err = host.fs.metadata(path)
    if err then return nil, path .. ": cannot inspect preferences" end
    if not meta then return {} end
    if not meta.is_file or type(meta.size) ~= "number" or meta.size > MAX_BYTES then
        return nil, path .. ": expected a regular file of at most 64 KiB"
    end
    local text = host.fs.read(path)
    if not text then return nil, path .. ": cannot read preferences" end
    local profiles, parse_err = M.parse(text, host.yaml.decode)
    if not profiles then return nil, path .. ": " .. parse_err end
    return profiles
end

-- Apply preferences to freshly discovered catalogue records, never to files
-- or previously created sessions. Explicit inherit clears a manifest value.
function M.apply(agents, profiles)
    for _, agent in ipairs(agents) do
        local profile = profiles[agent.name]
        if profile then
            for _, key in ipairs({"model", "thinking"}) do
                local value = profile[key]
                if value ~= nil then
                    agent[key] = value ~= "inherit" and value or nil
                end
            end
        end
    end
end

return M
