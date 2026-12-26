-- SPDX-License-Identifier: MIT
local Settings = require("maki_agents.settings")
local M = {}

-- Structured list: rows carry a section, label, value and description so
-- further plugin settings can be added without changing the view.
local function shortcut_value(shortcut)
    if shortcut.active == nil or shortcut.active == shortcut.enabled then
        return shortcut.enabled and "Enabled" or "Disabled"
    end
    if shortcut.active then return "Active (not saved)" end
    return "Unavailable"
end

local function rows_for(shortcut)
    return {
        {
            section = "Agent shortcuts",
            key = "repeat_agent",
            label = "Repeat agent shortcut",
            value = shortcut_value(shortcut),
            description = "Start a new conversation with the focused session's agent.",
            detail = "Key: Ctrl+n in normal and insert mode. Disable if it conflicts.",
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

function M.lines(editor, width, height, fit, ui)
    local width_of = ui and ui.display_width or function(text) return #text end
    local shortcut = editor.shortcut
    local rows = rows_for(shortcut)
    local selected = rows[editor.index] or rows[1]
    local status = status_lines(editor, shortcut)

    -- Reserve a distinct bottom status area and guarantee room for it.
    local visible_status = {}
    local status_height = 0
    if #status > 0 and height >= 6 then
        local room = math.max(1, height - 5)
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

    local body = math.max(0, height - #lines - status_height)
    local section_count = body >= 3 and 1 or 0
    local rows_budget = math.max(1, body - section_count)

    local details = {}
    if selected then
        if selected.label then details[#details + 1] = { selected.label, "bold" } end
        if selected.description then details[#details + 1] = { selected.description, "dim" } end
        if selected.detail then details[#details + 1] = { selected.detail, "dim" } end
    end
    local room_for_details = rows_budget - 1
    local detail_blank, detail_lines = false, {}
    if room_for_details >= #details + 1 then
        detail_blank, detail_lines = true, details
    elseif room_for_details >= #details then
        detail_lines = details
    elseif room_for_details == 2 then
        detail_lines = {
            { selected.description or selected.label or "", "dim" },
            { selected.detail or "", "dim" },
        }
    elseif room_for_details == 1 then
        detail_lines = { { selected.description or selected.label or "", "dim" } }
    end
    local reserved_details = #detail_lines + (detail_blank and 1 or 0)
    local capacity = math.max(1, rows_budget - reserved_details)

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
        local left_width = width_of(left)
        local value_width = width_of(row.value)
        local text
        if left_width + 1 + value_width <= width then
            text = left .. string.rep(" ", width - left_width - value_width) .. row.value
        elseif value_width + 1 <= width then
            local available = width - value_width - 1
            text = (available > 0 and (fit(left, available) .. " ") or "") .. row.value
        else
            text = fit(row.value, width)
        end
        add(text, chosen and "item_selected" or nil)
    end
    if detail_blank then blank() end
    for _, item in ipairs(detail_lines) do add(item[1], item[2]) end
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
