-- SPDX-License-Identifier: MIT
local Settings = require("maki_agents.settings")
local M = {}

local MODES = { "n", "i" }
M.CHORD = "<C-n>"
local DESC = "Repeat current agent shortcut"

function M.attach(host, action, enabled)
    local self = {
        host = host,
        action = action,
        chord = M.CHORD,
        enabled = enabled and true or false,
        active = false,
        error = nil,
    }
    local bound = false

    local function save(target)
        local called, ok, err = pcall(Settings.save, host, target)
        if not called then return nil, tostring(ok) end
        return ok, err
    end

    local function on_key()
        local ok, err = pcall(self.action)
        if not ok then
            host.log.error("maki-agents: repeat agent failed: " .. tostring(err))
        end
    end

    local function bind()
        if bound then return true end
        local ok, err = pcall(host.keymap.set, MODES, M.CHORD, on_key, {
            desc = DESC, unique = true,
        })
        if not ok then return nil, tostring(err) end
        bound = true
        self.active = true
        return true
    end

    local function unbind()
        if not bound then return true end
        local ok, err = pcall(host.keymap.del, MODES, M.CHORD)
        if not ok then
            local message = tostring(err)
            host.log.warn("maki-agents: cannot remove key binding: " .. message)
            return nil, message
        end
        bound = false
        self.active = false
        return true
    end

    function self.set_enabled(target)
        target = target and true or false
        if target then
            local was_bound = bound
            local ok, bind_err = bind()
            if not ok then
                self.error = "Cannot bind " .. M.CHORD .. ": " .. tostring(bind_err)
                host.log.error("maki-agents: " .. self.error)
                return nil, self.error
            end
            local saved, save_err = save(true)
            if not saved then
                self.error = "Cannot save settings: " .. tostring(save_err)
                if was_bound then
                    self.error = self.error .. "; binding remains active until reload"
                else
                    local unbound, unbind_err = unbind()
                    if not unbound then
                        self.error = self.error .. "; cannot remove key binding: " .. tostring(unbind_err)
                            .. " (binding remains active until reload)"
                    end
                end
                host.log.error("maki-agents: " .. self.error)
                return nil, self.error
            end
            self.enabled = true
            self.error = nil
            return true
        end
        local saved, save_err = save(false)
        if not saved then
            self.error = "Cannot save settings: " .. tostring(save_err)
            return nil, self.error
        end
        local unbound, unbind_err = unbind()
        if not unbound then
            self.error = "Settings saved, but cannot remove key binding: " .. tostring(unbind_err)
                .. "; " .. M.CHORD .. " remains active until reload"
            host.log.error("maki-agents: " .. self.error)
            return nil, self.error
        end
        self.enabled = false
        self.error = nil
        return true
    end

    if self.enabled then
        local ok, bind_err = bind()
        if not ok then
            self.error = "Shortcut unavailable: " .. tostring(bind_err)
            host.log.error("maki-agents: " .. self.error)
        end
    end
    return self
end

return M
