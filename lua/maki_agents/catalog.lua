-- SPDX-License-Identifier: MIT
local Manifest = require("maki_agents.manifest")
local M = {}

local function read_definition(fs, decode, root, filename)
    local path = fs.joinpath(root.path, filename)
    local meta, read_err = fs.metadata(path)
    local content
    if meta and meta.is_file and meta.size <= 65536 then
        content, read_err = fs.read(path)
    else
        read_err = read_err or "not a regular definition file of at most 64 KiB"
    end
    local agent, parse_err
    if content then agent, parse_err = Manifest.parse(content, filename, decode) end
    if not agent then return nil, path, parse_err or read_err end
    agent.path = path
    agent.scope = root.scope
    return agent
end

-- Higher precedence roots are scanned last. Invalid definitions never
-- replace valid ones silently: an ambiguous name is blocked instead.
function M.discover(fs, decode, roots)
    local agents, errors, blocked, locations = {}, {}, {}, {}
    for _, root in ipairs(roots) do
        local entries, err = fs.dir(root.path)
        local location = { path = root.path, scope = root.scope, status = "scanned" }
        locations[#locations + 1] = location
        if not entries then
            local meta, meta_err = fs.metadata(root.path)
            if meta or meta_err then
                location.status = "unreadable"
            else
                location.status = "missing"
            end
            if not root.optional or location.status == "unreadable" then
                errors[#errors + 1] = root.path .. ": " .. tostring(err or meta_err or "directory unavailable")
            end
        else
            table.sort(entries, function(a, b) return a[1] < b[1] end)
            local local_names = {}
            for _, entry in ipairs(entries) do
                local filename, kind = entry[1], entry[2]
                if (kind == "file" or kind == "link") and filename:match("%.md$")
                    and not filename:find("[/\\]") then
                    local agent, path, parse_err = read_definition(fs, decode, root, filename)
                    if not agent then
                        errors[#errors + 1] = path .. ": " .. tostring(parse_err)
                        local fallback = filename:gsub("%.md$", "")
                        blocked[fallback] = true
                        agents[fallback] = nil
                    elseif local_names[agent.name] then
                        blocked[agent.name] = true
                        agents[agent.name] = nil
                        errors[#errors + 1] = "Duplicate agent in " .. root.path .. ": " .. agent.name
                    elseif not blocked[agent.name] then
                        local_names[agent.name] = true
                        agents[agent.name] = agent
                    end
                end
            end
        end
    end
    local ordered = {}
    for _, agent in pairs(agents) do ordered[#ordered + 1] = agent end
    table.sort(ordered, function(a, b) return a.name < b.name end)
    return agents, ordered, errors, locations
end

return M
