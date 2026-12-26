-- SPDX-License-Identifier: MIT
local M = {}

local MAX_BYTES = 65536

local schema = {
    type = "object",
    additionalProperties = false,
    properties = {
        repeat_agent = { type = "boolean" },
    },
}

local function defaults()
    return { repeat_agent = true }
end

function M.parse(text, json)
    if type(text) ~= "string" or #text > MAX_BYTES then
        return nil, "settings must be a text file of at most 64 KiB"
    end
    local ok, value, err = pcall(json.decode, text)
    if not ok or err or type(value) ~= "table" then
        return nil, "invalid settings JSON object"
    end
    local compiled, validator = pcall(json.schema_validator, schema)
    if not compiled or not validator then
        return nil, "cannot validate settings schema"
    end
    local checked, violations = pcall(function() return validator:validate(value) end)
    if not checked or violations ~= nil then
        return nil, "expected an object with only a boolean repeat_agent setting"
    end
    local settings = defaults()
    if value.repeat_agent ~= nil then
        if type(value.repeat_agent) ~= "boolean" then
            return nil, "repeat_agent must be a boolean"
        end
        settings.repeat_agent = value.repeat_agent
    end
    return settings
end

function M.load(host)
    local fallback = defaults()
    local config = host.env.config_dir()
    if not config then return fallback end
    local path = host.fs.joinpath(config, "agent-settings.json")
    local meta, err = host.fs.metadata(path)
    if err then return fallback, path .. ": cannot inspect settings" end
    if not meta then return fallback end
    if not meta.is_file or type(meta.size) ~= "number" or meta.size > MAX_BYTES then
        return fallback, path .. ": expected a regular file of at most 64 KiB"
    end
    local text = host.fs.read(path)
    if not text then return fallback, path .. ": cannot read settings" end
    local parsed, parse_err = M.parse(text, host.json)
    if not parsed then return fallback, path .. ": " .. tostring(parse_err) end
    return parsed
end

-- Explicit toggles may replace an invalid file; the picker warns first.
function M.save(host, enabled)
    if type(enabled) ~= "boolean" then return nil, "repeat_agent must be a boolean" end
    local config = host.env.config_dir()
    if not config then return nil, "Maki configuration directory unavailable" end
    local path = host.fs.joinpath(config, "agent-settings.json")
    local text = "{}\n"
    if not enabled then
        local encoded, encode_err = host.json.encode({ repeat_agent = false })
        if type(encoded) ~= "string" or #encoded > MAX_BYTES then
            return nil, tostring(encode_err or "settings exceed size limit")
        end
        text = encoded
    end
    local ok, write_err = host.fs.atomic_write(path, text)
    if not ok then return nil, tostring(write_err or "cannot write settings") end
    return true
end

return M
