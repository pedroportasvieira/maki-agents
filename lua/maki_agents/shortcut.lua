-- SPDX-License-Identifier: MIT
local Settings = require("maki_agents.settings")
local M = {}

local MODES = { "n", "i" }
local SECOND = "n"
local TIMEOUT_MS = 1000

-- Documented native shortcuts; shadowing is warned, not blocked.
local NATIVE = {
    ["<C-f>"] = true, ["<C-s>"] = true, ["<Tab>"] = true,
    ["<C-p>"] = true, ["<C-n>"] = true, ["<C-u>"] = true,
    ["<C-r>"] = true,
}

function M.attach(host, action, configured)
    local self = { host = host, action = action, pending = nil }
    local bound = false

    local function remove(lhs)
        local ok, err = pcall(host.keymap.del, MODES, lhs)
        if not ok then host.log.warn("maki-agents: cannot remove key binding: " .. tostring(err)) end
    end

    local function clear_pending()
        local pending = self.pending
        if not pending then return end
        self.pending = nil
        if pending.timer then pending.timer:stop() end
        pcall(host.keymap.del, MODES, SECOND)
    end

    local function on_second(ev)
        local pending = self.pending
        if not pending then
            if ev and ev.fallback then return ev.fallback() end
            return
        end
        clear_pending()
        local current = ev and ev.input and ev.input.text
        if current ~= pending.draft then
            if ev and ev.fallback then return ev.fallback() end
            return
        end
        local ok, err = pcall(self.action)
        if not ok then host.log.error("maki-agents: repeat agent failed: " .. tostring(err)) end
    end

    local function on_leader(ev)
        if self.pending then
            clear_pending()
            if ev.fallback then return ev.fallback() end
            return
        end
        local leader = self.leader
        local mode = host.fn and host.fn.mode and host.fn.mode() or "n"
        local draft
        if mode == "i" and Settings.is_typing(leader) then
            local input = ev.input
            if not input or input.text ~= "" then
                if ev.fallback then return ev.fallback() end
                return
            end
            draft = input.text
        else
            draft = ev.input and ev.input.text
        end
        local ok, err = pcall(host.keymap.set, MODES, SECOND, on_second,
            { desc = "Repeat agent (leader pending)" })
        if not ok then
            host.log.error("maki-agents: cannot arm repeat-agent shortcut: " .. tostring(err))
            if ev.fallback then return ev.fallback() end
            return
        end
        local pending = { draft = draft }
        pending.timer = host.defer_fn(function()
            if self.pending == pending then clear_pending() end
        end, TIMEOUT_MS)
        self.pending = pending
    end

    -- Returns true, warning on success; nil, err on failure.
    local function bind(leader)
        local handler = function(ev) return on_leader(ev) end
        local ok, err = pcall(host.keymap.set, MODES, leader, handler, {
            desc = "Repeat current agent shortcut", unique = true,
        })
        local conflict
        if not ok then
            conflict = tostring(err)
            host.log.warn("maki-agents: leader " .. leader .. " conflict: " .. conflict)
            ok, err = pcall(host.keymap.set, MODES, leader, handler, {
                desc = "Repeat current agent shortcut",
            })
        end
        if not ok then return nil, tostring(err) end
        return true, nil, conflict
    end

    local function warnings(leader, conflict)
        local parts = {}
        if conflict then parts[#parts + 1] = conflict end
        if NATIVE[leader] then
            parts[#parts + 1] = leader .. " may shadow a native Maki shortcut"
        end
        if #parts == 0 then return nil end
        return table.concat(parts, "; ")
    end

    function self.set(key)
        local target = key
        if target == nil then
            target = Settings.DEFAULT_LEADER
        else
            local err
            target, err = Settings.validate_leader(host, target)
            if not target then return nil, err end
        end
        if target == self.leader and bound then
            local saved, save_err = Settings.save(host,
                target ~= Settings.DEFAULT_LEADER and target or nil)
            if not saved then
                self.error = "Cannot save settings: " .. tostring(save_err)
                return nil, self.error
            end
            self.error = nil
            return target
        end
        local ok, bind_err, conflict = bind(target)
        if not ok then
            self.error = "Cannot bind " .. target .. ": " .. tostring(bind_err)
            host.log.error("maki-agents: " .. self.error)
            return nil, self.error
        end
        local saved, save_err = Settings.save(host,
            target ~= Settings.DEFAULT_LEADER and target or nil)
        if not saved then
            remove(target)
            self.error = "Cannot save settings: " .. tostring(save_err)
            return nil, self.error
        end
        if bound and self.leader and self.leader ~= target then remove(self.leader) end
        self.leader, bound = target, true
        self.error = nil
        self.warning = warnings(target, conflict)
        if self.warning then host.log.warn("maki-agents: " .. self.warning) end
        return target
    end

    function self.reset() return self.set(nil) end

    local default = configured or Settings.DEFAULT_LEADER
    local canon, err = Settings.validate_leader(host, default)
    if not canon then
        host.log.warn("maki-agents: invalid shortcut leader: " .. tostring(err)
            .. "; using " .. Settings.DEFAULT_LEADER)
        canon = Settings.DEFAULT_LEADER
    end
    local ok, bind_err, conflict = bind(canon)
    self.leader = canon
    if ok then
        bound = true
        self.warning = warnings(canon, conflict)
        if self.warning then host.log.warn("maki-agents: " .. self.warning) end
    else
        self.error = "Shortcut unavailable: " .. tostring(bind_err)
        host.log.error("maki-agents: " .. self.error)
    end
    return self
end

return M
