-- SPDX-License-Identifier: MIT
local State = require("maki_agents.state")
local M = {}

function M.start(host, agent)
    local opts = { focus = false }
    if agent then
        opts.title = "Agent: " .. agent.name
        opts.model = agent.model
        opts.thinking = agent.thinking
    end
    -- Do not focus or submit any message before the selected prompt is saved.
    local id, err = host.session.new(opts)
    if not id then return nil, err end
    if agent then
        local ok, save_err = State.save(host, id, agent)
        if not ok then
            -- Only delete the empty, newly created session; never a user chat.
            local deleted, delete_err = host.session.delete(id)
            if not deleted then
                host.log.warn("maki-agents: empty session cleanup failed: " .. tostring(delete_err))
            end
            return nil, "cannot persist agent: " .. tostring(save_err)
        end
    end
    local focused, focus_err = host.session.focus(id)
    if not focused then
        return nil, "session created but could not focus it: " .. tostring(focus_err)
    end
    return id
end

function M.hint(host, ctx)
    if not ctx or not ctx.session_id then return "" end
    local record, err = State.load(host, ctx.session_id)
    if err then
        host.log.error("maki-agents: " .. tostring(err))
        return "The selected agent state could not be read. Ask the user to restore it before doing agent-specific work."
    end
    return record and record.prompt or ""
end

return M
