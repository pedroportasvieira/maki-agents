-- SPDX-License-Identifier: MIT
local Catalog = require("maki_agents.catalog")
local Session = require("maki_agents.session")
local State = require("maki_agents.state")
local Picker = require("maki_agents.picker")

local M = {}
local initialized = false

function M.setup(opts)
    if initialized then return M end
    opts = opts or {}
    assert(type(opts) == "table", "maki-agents: options must be a table")
    local dirs = opts.directories or {}
    assert(type(dirs) == "table", "maki-agents: directories must be an array")
    for _, path in ipairs(dirs) do assert(type(path) == "string", "invalid agent directory") end

    local function catalog()
        local fs = maki.fs
        local roots = {}
        local config = maki.env.config_dir()
        if config then roots[#roots + 1] = { path = fs.joinpath(config, "agents"), scope = "user", optional = true } end
        for _, path in ipairs(dirs) do
            roots[#roots + 1] = { path = fs.normalize(path), scope = "configured" }
        end
        local cwd = maki.uv.cwd()
        if cwd and opts.project_agents ~= false then
            local root = fs.root(cwd, ".git") or cwd
            roots[#roots + 1] = { path = fs.joinpath(root, ".maki", "agents"), scope = "project", optional = true }
        end
        local by_name, ordered, errors, locations = Catalog.discover(fs, maki.yaml.decode, roots)
        for _, err in ipairs(errors) do maki.log.warn("maki-agents: " .. err) end
        if #ordered == 0 then
            for _, location in ipairs(locations) do
                maki.log.info("maki-agents: " .. location.path .. " (" .. location.status .. ")")
            end
        end
        return by_name, ordered, errors, locations
    end

    local function update_status(id)
        if not id then return end
        local record = State.load(maki, id)
        if record then
            maki.ui.status_segment({ id = "primary-agent", session = id, text = "agent:" .. record.name })
        else
            maki.ui.status_segment({ id = "primary-agent", session = id, remove = true })
        end
    end

    local function select_agent(agent)
        local ok, id, err, failed_id = pcall(Session.start, maki, agent.name ~= "default" and agent or nil)
        if not ok or not id then
            if failed_id then
                maki.ui.status_segment({ id = "primary-agent", session = failed_id, text = "agent:failed" })
            end
            maki.ui.flash("Cannot start agent: " .. tostring(ok and err or id))
            return
        end
        update_status(id)
        maki.ui.flash("New session: " .. agent.name)
    end

    local function choose(name)
        local by_name, ordered, errors, locations = catalog()
        if name == "" then
            Picker.open(maki, ordered, errors, locations, select_agent)
            return
        end
        if name == "default" then select_agent({ name = "default" }); return end
        local agent = by_name[name]
        if not agent then
            maki.ui.flash("Unknown or invalid agent: " .. name .. " (use /agent; see log)")
            return
        end
        select_agent(agent)
    end

    maki.api.register_prompt_hint({
        slot = "conventions",
        content = function(ctx) return Session.hint(maki, ctx) end,
    })
    maki.api.register_command({
        name = "/agent",
        description = "Select or name an agent for a new conversation",
        nargs = "*",
        handler = function(command)
            if #command.fargs > 1 then maki.ui.flash("Usage: /agent [name]"); return end
            choose(command.fargs[1] or "")
        end,
    })
    maki.api.create_autocmd("SessionFocusChanged", {
        callback = function(event) update_status(event.data.session_id) end,
    })
    initialized = true
    return M
end

return M
