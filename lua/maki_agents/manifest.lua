-- SPDX-License-Identifier: MIT
-- Parsing and validation are independent of the Maki host.
local M = {}

local fields = {
    name = true, description = true, model = true, thinking = true,
    skills = true, mode = true,
}

local function trim(value)
    local first = value:find("%S")
    if not first then return "" end
    local last = #value - value:reverse():find("%S") + 1
    return value:sub(first, last)
end

local function sequence_length(value, limit)
    if type(value) ~= "table" then return nil end
    local count, highest = 0, 0
    for key in pairs(value) do
        if type(key) ~= "number" or key < 1 or key % 1 ~= 0
            or (limit and key > limit) then
            return nil
        end
        count = count + 1
        if key > highest then highest = key end
    end
    if count ~= highest then return nil end
    return highest
end

local function identifier(value)
    return type(value) == "string" and #value <= 64
        and value:match("^[a-z0-9][a-z0-9%-]*$") ~= nil
        and not value:find("--", 1, true) and value:sub(-1) ~= "-"
end

local function scalar(value)
    return type(value) == "string" and #value <= 512
        and trim(value) ~= "" and not value:find("%c")
end

-- Reuse the manifest's validation for local model preferences.
M.valid_name = function(value) return identifier(value) and value ~= "default" end
M.valid_setting = scalar

function M.parse(text, filename, decode)
    if type(text) ~= "string" or #text > 65536 then
        return nil, "definition must be a text file of at most 64 KiB"
    end
    text = text:gsub("^\239\187\191", ""):gsub("\r\n", "\n")
    local metadata, body = {}, text
    if text:sub(1, 4) == "---\n" then
        local first, last = text:find("\n%-%-%-\n", 4)
        if not first then return nil, "missing closing frontmatter delimiter" end
        local value, err = decode(text:sub(5, first - 1))
        if err or type(value) ~= "table" then
            return nil, "invalid YAML frontmatter"
        end
        metadata, body = value, text:sub(last + 1)
    end
    for key in pairs(metadata) do
        if not fields[key] then return nil, "unsupported frontmatter field: " .. tostring(key) end
    end
    local name = metadata.name
    if name == nil then name = filename:gsub("%.md$", "") end
    if not M.valid_name(name) then
        return nil, "invalid or reserved agent name"
    end
    if metadata.mode ~= nil and metadata.mode ~= "primary" then
        return nil, "only primary agents are supported"
    end
    for _, key in ipairs({ "description", "model", "thinking" }) do
        if metadata[key] ~= nil and not scalar(metadata[key]) then
            return nil, key .. " must be a non-empty single-line string"
        end
    end
    if not body:find("%S") or body:find("%z") then
        return nil, "persona must be non-empty text without NUL bytes"
    end
    local skills, seen = {}, {}
    if metadata.skills ~= nil then
        if type(metadata.skills) ~= "table" then return nil, "skills must be a sequence" end
        local count = sequence_length(metadata.skills, 64)
        if not count then
            return nil, "skills must be a dense sequence of at most 64 names"
        end
        for i = 1, count do
            local skill = metadata.skills[i]
            if not identifier(skill) or seen[skill] then
                return nil, "invalid or duplicate skill name"
            end
            seen[skill] = true
            skills[#skills + 1] = skill
        end
    end
    return {
        name = name,
        description = metadata.description or "Custom agent",
        model = metadata.model ~= "inherit" and metadata.model or nil,
        thinking = metadata.thinking ~= "inherit" and metadata.thinking or nil,
        skills = skills,
        body = trim(body),
    }
end

function M.prompt(agent)
    local parts = { "Selected primary agent: " .. agent.name, agent.body }
    if agent.path then
        parts[#parts + 1] = "Agent definition: " .. agent.path
        parts[#parts + 1] = "Resolve any relative persona references from the definition's directory."
    end
    if #agent.skills > 0 then
        parts[#parts + 1] = "Relevant skills (load only as needed through the native skill tool): "
            .. table.concat(agent.skills, ", ")
    end
    return table.concat(parts, "\n\n")
end

return M
