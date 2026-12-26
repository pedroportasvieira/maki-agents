-- SPDX-License-Identifier: MIT
local M = {}

local MAX_BYTES = 65536
M.DEFAULT_LEADER = "<Space>"

local schema = {
    type = "object",
    additionalProperties = false,
    properties = { leader = { type = "string" } },
}

-- Keys reserved by Maki, typed to start a message, or bound by the plugin.
local REJECTED = {
    ["<C-c>"] = true, ["<C-z>"] = true, ["<Paste>"] = true,
    ["<Esc>"] = true, ["<CR>"] = true, ["<BS>"] = true,
    ["<Right>"] = true,
}

-- A leader that types text is only used with an empty draft in insert mode.
function M.is_typing(key)
    return type(key) == "string" and (#key == 1 or key == "<Space>")
end

function M.validate_leader(host, key)
    if type(key) ~= "string" or key == "" then
        return nil, "leader must be a key name"
    end
    local called, canon, err = pcall(host.keymap.normalize, key)
    if not called then return nil, tostring(canon) end
    if not canon then return nil, tostring(err or "invalid key") end
    if REJECTED[canon] then
        return nil, canon .. " cannot be used as the leader"
    end
    if canon == "<Space>" then return canon end
    if #canon == 1 then
        if not canon:match("^[%p]$") or canon == "/" or canon == "!" then
            return nil, canon .. " would prevent starting messages"
        end
        return canon
    end
    if canon:match("^<F%d+>$") then
        local n = tonumber(canon:match("^<F(%d+)>$"))
        if n >= 1 and n <= 24 then return canon end
        return nil, canon .. " is not a supported function key"
    end
    if canon:match("^<C%-") or canon:match("^<M%-") then return canon end
    return nil, canon .. " cannot be used as the leader"
end

function M.parse(text, json, host)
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
        return nil, "expected an object containing only a string leader setting"
    end
    if value.leader == nil then return { leader = M.DEFAULT_LEADER } end
    local canon, key_err = M.validate_leader(host, value.leader)
    if not canon then return nil, key_err end
    return { leader = canon }
end

function M.load(host)
    local defaults = { leader = M.DEFAULT_LEADER }
    local config = host.env.config_dir()
    if not config then return defaults end
    local path = host.fs.joinpath(config, "agent-settings.json")
    local meta, err = host.fs.metadata(path)
    if err then return defaults, path .. ": cannot inspect settings" end
    if not meta then return defaults end
    if not meta.is_file or type(meta.size) ~= "number" or meta.size > MAX_BYTES then
        return defaults, path .. ": expected a regular file of at most 64 KiB"
    end
    local text = host.fs.read(path)
    if not text then return defaults, path .. ": cannot read settings" end
    local parsed, parse_err = M.parse(text, host.json, host)
    if not parsed then return defaults, path .. ": " .. tostring(parse_err) end
    return parsed
end

-- Explicit capture/reset may replace an invalid file; the picker warns first.
function M.save(host, leader)
    local config = host.env.config_dir()
    if not config then return nil, "Maki configuration directory unavailable" end
    local canon
    if leader ~= nil then
        local err
        canon, err = M.validate_leader(host, leader)
        if not canon then return nil, err end
    end
    local path = host.fs.joinpath(config, "agent-settings.json")
    local text = "{}\n"
    if canon then
        local encoded, encode_err = host.json.encode({ leader = canon })
        if type(encoded) ~= "string" or #encoded > MAX_BYTES then
            return nil, tostring(encode_err or "settings exceed size limit")
        end
        text = encoded
    end
    local ok, write_err = host.fs.atomic_write(path, text)
    if not ok then return nil, tostring(write_err or "cannot write settings") end
    return canon or M.DEFAULT_LEADER
end

return M
