-- SPDX-License-Identifier: MIT
local Settings = require("maki_agents.settings")
local M = {}

local MODES = { "n", "i" }
M.CHORD = "<M-n>"
local DESC = "Repeat current agent shortcut"

function M.attach(host, action, enabled)
    local self = {
        host = host,
        action = action,
        chord = M.CHORD,
        enabled = enabled and true or false,
        error = nil,
        warning = nil,
    }

    local function bind()
        local handler = function()
            local ok, err = pcall(self.action)
            if not ok then
                host.log.error("maki-agents: repeat agent failed: " .. tostring(err))
            end
        end
        local ok, err = pcall(host.keymap.set, MODES, M.CHORD, handler, {
            desc = DESC, unique = true,
        })
        local conflict
        if not ok then
            conflict = tostring(err)
            host.log.warn("maki-agents: shortcut " .. M.CHORD .. " conflict: " .. conflict)
            ok, err = pcall(host.keymap.set, MODES, M.CHORD, handler, { desc = DESC })
        end
        if not ok then return nil, tostring(err) end
        return true, nil, conflict
    end

    local function unbind()
        pcall(host.keymap.del, MODES, M.CHORD)
    end

    function self.set_enabled(target)
        target = target and true or false
        if target then
            local ok, bind_err, conflict = bind()
            if not ok then
                self.error = "Cannot bind " .. M.CHORD .. ": " .. tostring(bind_err)
                host.log.error("maki-agents: " .. self.error)
                return nil, self.error
            end
            local saved, save_err = Settings.save(host, true)
            if not saved then
                unbind()
                self.error = "Cannot save settings: " .. tostring(save_err)
                return nil, self.error
            end
            self.enabled = true
            self.error = nil
            self.warning = conflict
            if conflict then host.log.warn("maki-agents: " .. conflict) end
            return true
        end
        local saved, save_err = Settings.save(host, false)
        if not saved then
            self.error = "Cannot save settings: " .. tostring(save_err)
            return nil, self.error
        end
        unbind()
        self.enabled = false
        self.error = nil
        self.warning = nil
        return true
    end

    if self.enabled then
        local ok, bind_err, conflict = bind()
        if ok then
            self.warning = conflict
            if conflict then host.log.warn("maki-agents: " .. conflict) end
        else
            self.error = "Shortcut unavailable: " .. tostring(bind_err)
            host.log.error("maki-agents: " .. self.error)
        end
    end
    return self
end

return M
