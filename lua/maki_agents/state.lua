-- SPDX-License-Identifier: MIT
local Manifest = require("maki_agents.manifest")
local M = {}

local function location(host, id)
    local dir, err = host.session.data_dir({ session = id })
    if not dir then return nil, err end
    return host.fs.joinpath(dir, "primary-agent-v1"), dir
end

-- Snapshot the selected persona, not the catalogue. Existing conversations
-- retain their original identity even when a definition is edited or removed.
function M.save(host, id, agent)
    local path, dir = location(host, id)
    if not path then return nil, dir end
    local ok, err = host.fs.mkdir(dir, { parents = true })
    if not ok then return nil, err end
    return host.fs.atomic_write(path, agent.name .. "\n" .. Manifest.prompt(agent))
end

function M.load(host, id)
    if not id then return nil end
    local path, err = location(host, id)
    if not path then return nil, err end
    local meta, meta_err = host.fs.metadata(path)
    if meta_err then return nil, meta_err end
    if not meta then return nil end -- ordinary Maki sessions have no snapshot
    if not meta.is_file or meta.size > 131072 then
        return nil, "invalid agent session snapshot file"
    end
    local text, read_err = host.fs.read(path)
    if not text then return nil, read_err or "cannot read agent snapshot" end
    if type(text) ~= "string" or #text > 131072 then
        return nil, "invalid agent session snapshot"
    end
    local newline = text:find("\n", 1, true)
    local name = newline and text:sub(1, newline - 1)
    if not name or not Manifest.valid_name(name) then
        return nil, "invalid agent session snapshot"
    end
    local prompt = text:sub(newline + 1)
    if prompt == "" then return nil, "invalid agent session snapshot" end
    return { name = name, prompt = prompt }
end

return M
