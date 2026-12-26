-- SPDX-License-Identifier: MIT
local Manifest = require("maki_agents.manifest")
local M = {}
local MAX_QUERY_BYTES = 128

local function is_continuation(byte)
    return byte and byte >= 0x80 and byte <= 0xBF
end

local function truncate_utf8(text, limit)
    if #text <= limit then return text end
    local cut = limit
    while cut > 0 and is_continuation(text:byte(cut + 1)) do cut = cut - 1 end
    return text:sub(1, cut)
end

local function append_query(query, text)
    return truncate_utf8(query .. (text or ""):gsub("%c", ""), MAX_QUERY_BYTES)
end

local function delete_last_utf8(text)
    if text == "" then return "" end
    local start = #text
    while start > 1 and is_continuation(text:byte(start)) do
        start = start - 1
    end
    return text:sub(1, start - 1)
end

local function row(label, value, reset)
    return { label = label, value = value, reset = reset }
end

local function refresh(editor, preferred)
    editor.matches = {}
    local query = editor.query:lower()
    editor.index, editor.first = 1, 1
    for _, item in ipairs(editor.items) do
        if item.label:lower():find(query, 1, true) then
            editor.matches[#editor.matches + 1] = item
            if preferred and item.value == preferred then editor.index = #editor.matches end
        end
    end
end

function M.begin(host, agent)
    if not host.model or not host.model.available then
        return nil, "Native model catalogue unavailable in this Maki version"
    end
    local specs, err = host.model.available()
    if type(specs) ~= "table" then return nil, err or "Model catalogue unavailable" end
    local editor = { agent = agent, stage = "model", query = "", items = {
        row("Reset to agent defaults", nil, true),
        row("Inherit Maki model", "inherit"),
    }}
    local seen, sorted = {}, {}
    for _, spec in ipairs(specs) do
        if Manifest.valid_setting(spec) and spec:find("/", 1, true) and not seen[spec] then
            seen[spec] = true
            sorted[#sorted + 1] = spec
        end
    end
    table.sort(sorted)
    for _, spec in ipairs(sorted) do editor.items[#editor.items + 1] = row(spec, spec) end
    if #sorted == 0 then editor.notice = "No models listed yet; reopen to refresh." end
    refresh(editor, agent.model or "inherit")
    return editor
end

-- Maki exposes native thinking options for the focused model only.
-- Never switch that session just to inspect another model. These are native
-- requested effort names; Maki resolves/snaps them when a new chat opens.
local function reasoning(host, editor)
    editor.items = { row("Inherit Maki thinking", "inherit") }
    for _, effort in ipairs({"off", "adaptive", "minimal", "low", "medium", "high", "xhigh", "max"}) do
        editor.items[#editor.items + 1] = row(effort, effort)
    end
    editor.stage, editor.query = "thinking", ""
    editor.notice = "Requested effort; Maki resolves supported levels."
    -- For the currently focused model only, use the actual native choices.
    if editor.model ~= "inherit" and host.model.get then
        local ok, current = pcall(host.model.get)
        if ok and type(current) == "table" and current.spec == editor.model
            and type(current.thinking_options) == "table" then
            editor.items = { row("Inherit Maki thinking", "inherit") }
            for _, option in ipairs(current.thinking_options) do
                if type(option) == "table" and Manifest.valid_setting(option.name) then
                    editor.items[#editor.items + 1] = row(option.name, option.name)
                end
            end
            editor.notice = nil
        end
    end
    refresh(editor, editor.agent.thinking or "inherit")
end

function M.event(host, editor, event)
    if event.type == "paste" and editor.stage == "model" then
        editor.query = append_query(editor.query, event.text)
        refresh(editor)
        return
    end
    if event.type ~= "key" then return end
    local key = event.key
    if key == "<Esc>" then return "cancel" end
    if key == "<CR>" then
        local selected = editor.matches[editor.index]
        if not selected then return end
        if editor.stage == "thinking" then
            return "save", {model=editor.model, thinking=selected.value}
        end
        if selected.reset then return "save", {} end
        editor.model = selected.value
        if editor.model ~= "inherit" and host.model.info then
            local ok, info = pcall(host.model.info, editor.model)
            if ok and type(info) == "table" and info.supports_thinking == false then
                return "save", {model=editor.model, thinking="inherit"}
            end
        end
        reasoning(host, editor)
    elseif key == "<Down>" or key == "<C-n>" then
        editor.index = math.min(math.max(1, #editor.matches), editor.index + 1)
    elseif key == "<Up>" or key == "<C-p>" then
        editor.index = math.max(1, editor.index - 1)
    elseif key == "<Home>" then editor.index = 1
    elseif key == "<End>" then editor.index = math.max(1, #editor.matches)
    elseif editor.stage == "model" then
        if key == "<BS>" then editor.query = delete_last_utf8(editor.query)
        elseif key == "<C-u>" then editor.query = ""
        elseif #key == 1 and not key:find("%c") then
            editor.query = append_query(editor.query, key)
        else return end
        refresh(editor)
    end
end

function M.lines(editor, width, height, fit)
    local lines = {}
    local function add(text, style)
        if #lines < height then lines[#lines + 1] = {{fit(text, width), style}} end
    end
    add("Configure: " .. editor.agent.name, "bold")
    if height >= 3 then
        if editor.stage == "model" then add("Model search: " .. editor.query .. "_", "dim")
        else add("Thinking: " .. editor.model, "dim") end
    end
    local bottom = height >= 5 and 1 or 0
    local notice = editor.notice and height >= 6 and 1 or 0
    local capacity = math.max(1, height - #lines - bottom - notice)
    editor.first = math.max(1, math.min(editor.first, math.max(1, #editor.matches - capacity + 1)))
    if editor.index < editor.first then editor.first = editor.index end
    if editor.index >= editor.first + capacity then editor.first = editor.index - capacity + 1 end
    if #editor.matches == 0 then add("No matching models", "dim") end
    for i = editor.first, math.min(#editor.matches, editor.first + capacity - 1) do
        local item = editor.matches[i]
        add((i == editor.index and "› " or "  ") .. item.label,
            i == editor.index and "item_selected" or "dim")
    end
    if notice > 0 then add(editor.notice, "dim") end
    if bottom > 0 then
        add(editor.stage == "model" and "Enter choose · Esc cancel" or "Enter save · Esc cancel", "dim")
    end
    return lines
end

return M
