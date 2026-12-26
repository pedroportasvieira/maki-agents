-- SPDX-License-Identifier: MIT
local M = {}

function M.object(text, json, schema, messages)
    if type(text) ~= "string" or #text > messages.limit then
        return nil, messages.size
    end
    local ok, value, err = pcall(json.decode, text)
    if not ok or err or type(value) ~= "table" then
        return nil, messages.decode
    end
    local compiled, validator = pcall(json.schema_validator, schema)
    if not compiled or not validator then
        return nil, messages.schema
    end
    local checked, violations = pcall(function() return validator:validate(value) end)
    if not checked or violations ~= nil then
        return nil, messages.shape
    end
    return value
end

return M
