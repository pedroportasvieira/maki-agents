-- SPDX-License-Identifier: MIT
local Matcher = require("maki_agents.matcher")
local ModelPicker = require("maki_agents.model_picker")
local SettingsPicker = require("maki_agents.settings_picker")
local Paths = require("maki_agents.paths")
local M = {}

local MAX_QUERY = 64
local MAX_WIDTH = 82
local MAX_HEIGHT = 18

function M.default_agent()
    return { name = "default", description = "Standard Maki conversation", scope = "built-in" }
end

function M.filter(items, query)
    return Matcher.rank(items, query)
end

local function append_query(query, text)
    return (query .. text:gsub("[^a-zA-Z0-9%-]", "")):sub(1, MAX_QUERY)
end

local function sanitize_query(query)
    return append_query("", query or "")
end

local function styled(text, style)
    return { { text, style } }
end

local function fit(ui, text, width)
    if ui.display_width(text) <= width then return text end
    if width <= 1 then return ui.truncate_text(text, width).head end
    return ui.truncate_text(text, width - 1).head .. "…"
end

-- Keep every path character: wrap instead of truncating diagnostics.
-- The viewport can scroll through every wrapped row.
local function wrap(rows, ui, text, width, style)
    width = math.max(1, width)
    repeat
        local part = ui.truncate_text(text, width)
        if part.head == "" and part.tail ~= "" then
            -- A very narrow viewport cannot fit a wide glyph. Preserve the
            -- remaining text in the buffer rather than looping forever.
            rows[#rows + 1] = styled(text, style)
            return
        end
        rows[#rows + 1] = styled(part.head, style)
        text = part.tail
    until text == ""
end

local scope_labels = {
    ["shared-global"] = "Global · shared",
    user = "Global · Maki",
    configured = "Configured",
    ["shared-project"] = "Project · shared",
    project = "Project · Maki",
}
local status_labels = { missing = "not created", unreadable = "unreadable", scanned = "scanned" }

local function empty_content(ui, width, locations, errors, home)
    local rows = {}
    wrap(rows, ui, "No custom agents found", width, "bold")
    wrap(rows, ui, "Create a Markdown (.md) definition in:", width, "dim")
    if #locations > 0 then rows[#rows + 1] = styled("", "dim") end
    for _, location in ipairs(locations) do
        local label = (scope_labels[location.scope] or location.scope)
            .. " · " .. (status_labels[location.status] or location.status)
        wrap(rows, ui, label, width, "bold")
        wrap(rows, ui, Paths.display(location.path, home), width, "dim")
    end
    if #locations == 0 then
        wrap(rows, ui, "No search directories available; check configuration.", width, "dim")
    end
    if #errors > 0 then
        rows[#rows + 1] = styled("", "dim")
        wrap(rows, ui, string.format("%d discovery error(s) — see Maki log", #errors), width, "bold")
    end
    return rows
end

-- Local UI only. Never submits a message or registers an LLM tool.
function M.open(host, agents, errors, locations, on_select, on_configure, opts)
    local ui = host.ui
    local home = host.uv.os_homedir()
    local items = { M.default_agent() }
    for _, agent in ipairs(agents) do items[#items + 1] = agent end
    local empty_catalog = #agents == 0
    local terminal = ui.terminal_size()
    local outer_width = math.max(1, math.min(MAX_WIDTH, terminal.cols - 4))
    -- Window options include the border; win.height is the content height.
    local desired = empty_catalog
        and (4 + #empty_content(ui, math.max(1, outer_width - 2), locations, errors, home))
        or (8 + #items + (#errors > 0 and 1 or 0))
    local outer_height = math.max(1, math.min(MAX_HEIGHT, terminal.rows - 4, desired))

    local shortcut = opts and opts.shortcut
    local footers
    if empty_catalog then
        footers = { { "↑/↓", "scroll" }, { "Enter", "default" } }
    elseif on_configure then
        footers = { { "↑/↓", "move" }, { "Tab", "configure" }, { "Enter", "open" } }
    else
        footers = { { "↑/↓", "move" }, { "Enter", "open" } }
    end
    if shortcut then footers[#footers + 1] = { "Shift+Tab", "settings" } end
    footers[#footers + 1] = { "Esc", "close" }
    local SETTINGS_FOOTER = {
        { "↑/↓", "move" }, { "Enter", "toggle" }, { "Esc", "back" },
    }

    local buf = ui.buf()
    local win = ui.open_win(buf, {
        title = "Agents",
        width = outer_width,
        height = outer_height,
        border = "rounded",
        focus = true,
        footer = footers,
    })
    if not win then
        ui.flash("Agent picker requires an interactive Maki window")
        return
    end

    local query, index, first = sanitize_query(opts and opts.query), 1, 1
    local matches = M.filter(items, query)
    local width, height = win.width, win.height
    local info_first, info_max = 1, 1
    local editor, settings_view, notice

    local function draw_empty()
        local content = empty_content(ui, width, locations, errors, home)
        local lines = {}
        -- Pin the only selectable action above a distinct information area
        -- when the viewport is tall enough. In tiny windows scroll everything.
        local pinned = height >= 3
        local default_line = styled(fit(ui, "› default — Standard Maki conversation", width), "item_selected")
        if pinned then
            lines = { default_line, styled("", "dim") }
        else
            table.insert(content, 1, default_line)
        end
        local capacity = math.max(0, height - #lines)
        info_max = math.max(1, #content - capacity + 1)
        info_first = math.max(1, math.min(info_first, info_max))
        for i = info_first, math.min(#content, info_first + capacity - 1) do
            lines[#lines + 1] = content[i]
        end
        buf:set_lines(lines)
    end

    local function change_query(next_query)
        if query ~= next_query then
            query = next_query
            matches = M.filter(items, query)
            index, first = 1, 1
        end
    end

    local function draw_picker()
        local lines = {}
        local function add(text, style)
            if #lines < height then lines[#lines + 1] = styled(fit(ui, text, width), style) end
        end
        local chosen = matches[index]
        local error_line = (notice or #errors > 0) and height >= 5 and 1 or 0
        local details = chosen and chosen.name ~= "default" and height >= 7 and 3 or 0
        local spacing = height >= 5 and 1 or 0
        local capacity = math.max(1, height - 1 - spacing - details - error_line)
        first = math.max(1, math.min(first, math.max(1, #matches - capacity + 1)))
        if index < first then first = index end
        if index >= first + capacity then first = index - capacity + 1 end

        local search = "Search: " .. query .. "_"
        if query ~= "" or #matches > capacity then
            search = search .. string.format("   %d/%d agents", #matches, #items)
        end
        if #matches > capacity then
            search = search .. string.format(" · %d–%d", first, math.min(#matches, first + capacity - 1))
        end
        add(search, "bold")
        if spacing > 0 then add("", "dim") end

        if #matches == 0 then
            add("No matching agents. Backspace or Ctrl+U to clear.", "dim")
        else
            for i = first, math.min(#matches, first + capacity - 1) do
                local item = matches[i]
                local prefix = i == index and "› " or "  "
                local name = prefix .. item.name
                local suffix = item.scope == "built-in" and ("  " .. item.description)
                    or ("  [" .. (scope_labels[item.scope] or item.scope) .. "]  " .. item.description)
                if i == index then
                    add(name .. suffix, "item_selected")
                elseif #lines < height then
                    name = fit(ui, name, width)
                    local remaining = math.max(0, width - ui.display_width(name))
                    suffix = remaining > 0 and ui.truncate_text(suffix, remaining).head or ""
                    lines[#lines + 1] = { { name, "bold" }, { suffix, "dim" } }
                end
            end
        end
        if details > 0 then
            add("", "dim")
            add("Model: " .. (chosen.model or "inherit") .. "  ·  Thinking: " .. (chosen.thinking or "inherit"), "dim")
            add(Paths.display(chosen.path or "", home), "dim")
        end
        if error_line > 0 then
            add(notice or string.format("%d discovery error(s) — see Maki log", #errors), "bold")
        end
        buf:set_lines(lines)
    end

    local settings_saved_height
    local function open_settings()
        settings_view = SettingsPicker.begin(host, shortcut)
        settings_saved_height = height
        local desired = math.max(1, math.min(MAX_HEIGHT, terminal.rows - 4, 14))
        if win.set_config then
            win:set_config({ title = "Settings", height = desired, footer = SETTINGS_FOOTER })
            height = math.max(1, desired - 2)
        end
    end

    local function close_settings()
        settings_view = nil
        if win.set_config then
            win:set_config({
                title = "Agents",
                height = (settings_saved_height or height) + 2,
                footer = footers,
            })
            height = settings_saved_height or height
        end
        settings_saved_height = nil
    end

    local function draw()
        if settings_view then
            buf:set_lines(SettingsPicker.lines(settings_view, width, height,
                function(text, w) return fit(ui, text, w) end))
        elseif editor then
            buf:set_lines(ModelPicker.lines(editor, width, height, function(text, w) return fit(ui, text, w) end))
        elseif empty_catalog then draw_empty() else draw_picker() end
    end

    host.async.spawn(function()
        local selected
        local ok, err = pcall(function()
            draw()
            while true do
                local event = win:recv()
                if not event or event.type == "close" then break end
                if event.type == "resize" then
                    local new_width = event.width or width
                    local new_height = event.height or height
                    if settings_view and settings_saved_height then
                        local delta = new_height - height
                        settings_saved_height = math.max(1,
                            math.min(settings_saved_height + delta, new_height))
                    end
                    width, height = new_width, new_height
                elseif settings_view then
                    if SettingsPicker.event(host, settings_view, event) == "close" then
                        close_settings()
                    end
                elseif editor then
                    local action, profile = ModelPicker.event(host, editor, event)
                    if action == "cancel" then editor = nil
                    elseif action == "save" then
                        local called, saved, save_err = pcall(on_configure, editor.agent, profile)
                        if called and saved then
                            notice = "Model preferences saved"
                            editor = nil
                        else
                            notice = "Cannot save model preferences: " .. tostring(called and save_err or saved)
                            editor = nil
                        end
                        ui.flash(notice)
                    end
                elseif event.type == "paste" and not empty_catalog then
                    change_query(append_query(query, event.text or ""))
                elseif event.type == "key" then
                    local key = event.key
                    if key == "<Esc>" then break
                    elseif key == "<S-Tab>" then
                        if shortcut then open_settings() end
                    elseif key == "<CR>" then
                        if empty_catalog or matches[index] then
                            selected = empty_catalog and items[1] or matches[index]
                            break
                        end
                    elseif empty_catalog then
                        if key == "<Down>" or key == "<C-n>" then info_first = math.min(info_max, info_first + 1)
                        elseif key == "<Up>" or key == "<C-p>" then info_first = math.max(1, info_first - 1)
                        elseif key == "<Home>" then info_first = 1
                        elseif key == "<End>" then info_first = info_max
                        end
                    elseif key == "<Tab>" and on_configure then
                        local chosen = matches[index]
                        if chosen and chosen.name ~= "default" then
                            local called, next_editor, open_err = pcall(ModelPicker.begin, host, chosen)
                            if called and next_editor then
                                editor, notice = next_editor, nil
                            else
                                notice = "Cannot configure model: " .. tostring(called and open_err or next_editor)
                                ui.flash(notice)
                            end
                        end
                    elseif key == "<Down>" or key == "<C-n>" then
                        index = math.min(index + 1, math.max(1, #matches))
                    elseif key == "<Up>" or key == "<C-p>" then
                        index = math.max(index - 1, 1)
                    elseif key == "<Home>" then index = 1
                    elseif key == "<End>" then index = math.max(1, #matches)
                    elseif key == "<BS>" then change_query(query:sub(1, -2))
                    elseif key == "<C-u>" then change_query("")
                    elseif #key == 1 and key:match("[a-zA-Z0-9%-]") then
                        change_query(append_query(query, key))
                    end
                end
                draw()
            end
        end)
        win:close()
        if not ok then
            ui.flash("Agent picker failed; see Maki log")
            host.log.error(tostring(err))
            return
        end
        if selected then on_select(selected) end
    end)
end

return M
