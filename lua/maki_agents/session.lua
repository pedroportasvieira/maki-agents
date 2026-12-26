-- SPDX-License-Identifier: MIT
local State = require("maki_agents.state")
local Manifest = require("maki_agents.manifest")
local M = {}

-- A blank native session must be focused on creation. The host cannot store
-- an empty unfocused session. No prompt is submitted by this plugin.
-- In-memory state also covers the short interval while the snapshot is written.
local pending = {}
local failed = {}

function M.start(host, agent)
    local opts = { focus = true }
    if agent then
        opts.title = "Agent: " .. agent.name
        opts.model = agent.model
        opts.thinking = agent.thinking
    end
    local id, err = host.session.new(opts)
    if not id then return nil, err end
    if agent then
        pending[id] = Manifest.prompt(agent)
        local called, ok, save_err = pcall(State.save, host, id, agent)
        pending[id] = nil
        if not called or not ok then
            failed[id] = true
            -- The new tab is already focused; never delete a session that
            -- might contain input. Leave it visible and report activation failure.
            return nil, "new tab opened, but agent activation failed: " .. tostring(called and save_err or ok), id
        end
    end
    return id
end

function M.failed(id)
    return failed[id] == true
end

function M.hint(host, ctx)
    if not ctx or not ctx.session_id then return "" end
    local id = ctx.session_id
    if pending[id] then return pending[id] end
    if failed[id] then
        return "Agent activation failed. Ask the user to start a new agent session before doing agent-specific work."
    end
    local record, err = State.load(host, id)
    if err then
        host.log.error("maki-agents: " .. tostring(err))
        return "The selected agent state could not be read. Ask the user to restore it before doing agent-specific work."
    end
    return record and record.prompt or ""
end

return M
