-- SPDX-License-Identifier: MIT
local Settings = require("maki_agents.settings")
local M = {}

local function leader_of(shortcut)
    return shortcut.leader or Settings.DEFAULT_LEADER
end

local function label(shortcut)
    local leader = leader_of(shortcut)
    local text = "Repeat agent shortcut: " .. leader .. " then n"
    if leader == Settings.DEFAULT_LEADER then text = text .. " (default)" end
    return text
end

function M.begin(host, shortcut)
    local _, settings_err = Settings.load(host)
    return { shortcut = shortcut, stage = "list", notice = settings_err }
end

function M.event(host, editor, event)
    if event.type == "paste" then
        if editor.stage == "capture" then
            editor.notice = "Paste is not a key; press a key or Esc"
        end
        return
    end
    if event.type ~= "key" then return end
    local key = event.key
    if editor.stage == "capture" then
        if key == "<Esc>" then
            editor.stage = "list"
            editor.notice = "Capture cancelled; shortcut unchanged"
            return
        end
        local canon, err = Settings.validate_leader(host, key)
        if not canon then
            editor.notice = "Cannot use " .. tostring(key) .. ": " .. tostring(err)
            return
        end
        local ok, set_err = editor.shortcut.set(key)
        editor.stage = "list"
        if ok then
            editor.notice = "Saved: " .. canon .. " then n"
        else
            editor.notice = "Cannot save shortcut: " .. tostring(set_err)
        end
        return
    end
    if key == "<Esc>" then
        return "close"
    elseif key == "<CR>" then
        editor.stage = "capture"
        editor.notice = nil
    elseif key == "r" then
        local ok, err = editor.shortcut.reset()
        editor.notice = ok
            and ("Reset to default: " .. Settings.DEFAULT_LEADER .. " then n")
            or ("Cannot reset shortcut: " .. tostring(err))
    end
end

function M.lines(editor, width, height, fit)
    local lines = {}
    local function add(text, style)
        if #lines < height then lines[#lines + 1] = { { fit(text, width), style } } end
    end
    local shortcut = editor.shortcut
    add("Settings", "bold")
    if editor.stage == "capture" then
        add("Press the new leader key… (Esc cancels)", "bold")
    else
        add("› " .. label(shortcut), "item_selected")
        local active = Settings.is_typing(leader_of(shortcut))
            and "empty draft only" or "any draft"
        add("Insert mode: " .. active, "dim")
    end
    if editor.notice then add(editor.notice, "dim") end
    if shortcut.warning then add("Warning: " .. shortcut.warning, "bold") end
    if shortcut.error then add("Error: " .. shortcut.error, "bold") end
    add(editor.stage == "capture" and "Esc cancel"
        or "Enter capture key · r reset · Esc back", "dim")
    return lines
end

return M
