-- SPDX-License-Identifier: MIT
local Settings = require("maki_agents.settings")
local M = {}

-- Structured list: rows carry a section, label, value and description so
-- further plugin settings can be added without changing the view.
local function rows_for(shortcut)
    return {
        {
            section = "Agent shortcuts",
            key = "repeat_agent",
            label = "Repeat agent shortcut",
            value = shortcut.enabled and "Enabled" or "Disabled",
            description = "Start a new conversation with the focused session's agent.",
            detail = "Key: " .. shortcut.chord
                .. " in normal and insert mode. Disable if it conflicts.",
        },
    }
end

local function status_lines(editor, shortcut)
    local out = {}
    if editor.settings_err then
        out[#out + 1] = { kind = "Warning", text = editor.settings_err }
    end
    if shortcut.error then
        out[#out + 1] = { kind = "Error", text = shortcut.error }
    end
    if shortcut.warning then
        out[#out + 1] = { kind = "Warning", text = shortcut.warning }
    end
    if editor.notice then
        out[#out + 1] = editor.notice
    end
    return out
end

function M.begin(host, shortcut)
    local _, settings_err = Settings.load(host)
    return {
        shortcut = shortcut,
        index = 1,
        offset = 1,
        settings_err = settings_err,
    }
end

function M.event(host, editor, event)
    if event.type ~= "key" then return end
    local key = event.key
    if key == "<Esc>" then return "close" end
    local rows = rows_for(editor.shortcut)
    if key == "<Up>" or key == "<C-p>" then
        editor.index = math.max(1, editor.index - 1)
        editor.notice = nil
    elseif key == "<Down>" or key == "<C-n>" then
        editor.index = math.min(#rows, editor.index + 1)
        editor.notice = nil
    elseif key == "<Home>" then
        editor.index = 1
        editor.notice = nil
    elseif key == "<End>" then
        editor.index = #rows
        editor.notice = nil
    elseif key == "<CR>" then
        local row = rows[editor.index]
        if row and row.key == "repeat_agent" then
            local target = not editor.shortcut.enabled
            local ok, err = editor.shortcut.set_enabled(target)
            if ok then
                editor.settings_err = nil
                editor.notice = {
                    kind = "Saved",
                    text = "Repeat agent shortcut " .. (target and "enabled" or "disabled") .. ".",
                }
            else
                editor.notice = { kind = "Error", text = tostring(err) }
            end
        end
    end
end

local function rule_for(width)
    return string.rep("─", math.max(1, width))
end

function M.lines(editor, width, height, fit)
    local shortcut = editor.shortcut
    local rows = rows_for(shortcut)
    local selected = rows[editor.index] or rows[1]
    local status = status_lines(editor, shortcut)

    -- Reserve a distinct bottom status area when the window is tall enough.
    local visible_status = {}
    local status_height = 0
    if #status > 0 and height >= 10 then
        local room = math.max(1, height - 7)
        for i = 1, math.min(#status, room) do visible_status[i] = status[i] end
        status_height = #visible_status + 2 -- blank, rule, messages
    end

    local lines = {}
    local function add(text, style)
        if #lines < height then lines[#lines + 1] = { { fit(text, width), style } } end
    end
    local function blank()
        if #lines < height then lines[#lines + 1] = { { "", "dim" } } end
    end

    add("maki-agents settings", "bold")
    add(rule_for(width), "dim")

    local body = height - #lines - status_height
    local show_details = body >= 5
    local detail_count = show_details and (1 + 3) or 0 -- blank + label/description/detail
    local section_count = body >= 4 and 1 or 0
    local capacity = math.max(1, body - section_count - detail_count)
    editor.offset = math.max(1, math.min(editor.offset, math.max(1, #rows - capacity + 1)))
    if editor.index < editor.offset then editor.offset = editor.index end
    if editor.index >= editor.offset + capacity then
        editor.offset = editor.index - capacity + 1
    end

    if section_count > 0 then add(selected.section or rows[1].section, "bold") end
    for i = editor.offset, math.min(#rows, editor.offset + capacity - 1) do
        local row = rows[i]
        local chosen = i == editor.index
        local prefix = chosen and "› " or "  "
        local left = prefix .. row.label
        local gap = math.max(1, width - #left - #row.value)
        local text = left .. string.rep(" ", gap) .. row.value
        if #left + 1 + #row.value > width then text = left .. "  " .. row.value end
        add(text, chosen and "item_selected" or nil)
    end
    if show_details then
        blank()
        add(selected.label, "bold")
        add(selected.description or "", "dim")
        if selected.detail then add(selected.detail, "dim") end
    end
    if #visible_status > 0 then
        blank()
        add(rule_for(width), "dim")
        for _, item in ipairs(visible_status) do
            add(item.kind .. ": " .. item.text, item.kind == "Saved" and "dim" or "bold")
        end
    end
    return lines
end

return M
