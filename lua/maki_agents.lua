-- SPDX-License-Identifier: MIT
local Catalog = require("maki_agents.catalog")
local Completion = require("maki_agents.completion")
local Matcher = require("maki_agents.matcher")
local Session = require("maki_agents.session")
local State = require("maki_agents.state")
local Picker = require("maki_agents.picker")
local Paths = require("maki_agents.paths")
local Preferences = require("maki_agents.preferences")
local Settings = require("maki_agents.settings")
local Shortcut = require("maki_agents.shortcut")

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
        local roots = Paths.roots(maki, opts)
        local by_name, ordered, errors, locations = Catalog.discover(fs, maki.yaml.decode, roots)
        local profiles, preference_err = Preferences.load(maki)
        if not profiles then
            -- Do not silently use a different model when local preferences
            -- cannot be loaded. Native default remains available.
            maki.log.warn("maki-agents: " .. preference_err)
            return nil, nil, nil, nil, preference_err
        end
        Preferences.apply(ordered, profiles)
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

    local shortcut
    local function open_picker(ordered, errors, locations, query)
        Picker.open(maki, ordered, errors, locations, select_agent, function(agent, profile)
            local profiles, err = Preferences.update(maki, agent.name, profile)
            if not profiles then return nil, err end
            Preferences.apply(ordered, profiles)
            return true
        end, { query = query, shortcut = shortcut })
    end

    local function choose(name)
        if name:lower() == "default" then select_agent({ name = "default" }); return end
        local _, ordered, errors, locations, preference_err = catalog()
        if preference_err then
            maki.ui.flash("Invalid agent model preferences: " .. preference_err)
            return
        end
        if name == "" then
            open_picker(ordered, errors, locations)
            return
        end
        local items = { Picker.default_agent() }
        for _, agent in ipairs(ordered) do items[#items + 1] = agent end
        local kind, _, agent = Matcher.resolve(items, name)
        if kind == "select" then
            select_agent(agent)
        elseif kind == "picker" then
            open_picker(ordered, errors, locations, name)
        else
            maki.ui.flash("Unknown or invalid agent: " .. name .. " (use /agent; see log)")
        end
    end

    local function repeat_agent()
        local id, id_err = maki.session.current()
        if not id then
            maki.ui.flash("No focused session: " .. tostring(id_err or "unavailable"))
            return
        end
        local record, state_err = State.load(maki, id)
        if state_err then
            maki.ui.flash("Invalid agent state: " .. tostring(state_err))
            return
        end
        if not record then
            choose("")
            return
        end
        local by_name, _, _, _, pref_err = catalog()
        if pref_err then
            maki.ui.flash("Invalid agent model preferences: " .. pref_err)
            return
        end
        -- Exact lookup only: a removed agent must never match a partial name.
        local agent = by_name[record.name]
        if agent then
            select_agent(agent)
        else
            maki.ui.flash("Unknown or invalid agent: " .. record.name .. " (use /agent; see log)")
        end
    end

    local settings, settings_err = Settings.load(maki)
    if settings_err then maki.log.warn("maki-agents: " .. settings_err) end
    shortcut = Shortcut.attach(maki, repeat_agent, settings.repeat_agent)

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
    maki.api.register_command({
        name = "/agent-new",
        description = "Start a new conversation with the focused session's agent",
        handler = function() repeat_agent() end,
    })
    Completion.attach(maki, function()
        -- Quiet discovery: suggestions do not log or report root status.
        local _, ordered = Catalog.discover(maki.fs, maki.yaml.decode, Paths.roots(maki, opts))
        local names = { Picker.default_agent().name }
        for _, agent in ipairs(ordered) do names[#names + 1] = agent.name end
        return names
    end)
    maki.api.create_autocmd("SessionFocusChanged", {
        callback = function(event) update_status(event.data.session_id) end,
    })
    initialized = true
    return M
end

return M
