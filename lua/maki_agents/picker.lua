-- SPDX-License-Identifier: MIT
local M = {}

local MAX_QUERY = 64
local MAX_WIDTH = 82
local MAX_HEIGHT = 18

local function default_agent()
    return { name = "default", description = "Standard Maki conversation", scope = "built-in" }
end

-- Agent identifiers are ASCII; literal, case-insensitive matching is enough.
-- No fuzzy matcher or model call is required for catalogue navigation.
function M.filter(items, query)
    local matches = {}
    local needle = query:lower()
    for _, item in ipairs(items) do
        if item.name:lower():find(needle, 1, true) then
            matches[#matches + 1] = item
        end
    end
    return matches
end

function M.dimensions(terminal, count, location_count, has_errors)
    local diagnostics = count == 1 and (location_count + 2) or 0
    local desired = 5 + count + diagnostics + (has_errors and 1 or 0)
    return {
        width = math.max(1, math.min(MAX_WIDTH, terminal.cols - 4)),
        height = math.max(1, math.min(MAX_HEIGHT, terminal.rows - 4, desired)),
    }
end

local function append_query(query, text)
    -- Accept only identifier characters; the query remains safe to render.
    return (query .. text:gsub("[^a-zA-Z0-9%-]", "")):sub(1, MAX_QUERY)
end

local function styled(text, style)
    return { { text, style } }
end

-- Local UI only. Never submits a message or registers an LLM tool.
function M.open(host, agents, errors, locations, on_select)
    local items = { default_agent() }
    for _, agent in ipairs(agents) do items[#items + 1] = agent end
    local empty_catalog = #agents == 0
    local size = M.dimensions(host.ui.terminal_size(), #items, #locations, #errors > 0)

    local buf = host.ui.buf()
    local win = host.ui.open_win(buf, {
        title = "Agents",
        width = size.width,
        height = size.height,
        border = "rounded",
        focus = true,
        footer = { { "↑/↓", "move" }, { "Enter", "open" }, { "Esc", "close" } },
    })
    if not win then
        host.ui.flash("Agent picker requires an interactive Maki window")
        return
    end

    local query, index, first = "", 1, 1
    local matches = items
    local width, height = win.width, win.height

    local function fit(text)
        if host.ui.display_width(text) <= width then return text end
        if width <= 1 then return host.ui.truncate_text(text, width).head end
        return host.ui.truncate_text(text, width - 1).head .. "…"
    end

    local function change_query(next_query)
        if query ~= next_query then
            query = next_query
            matches = M.filter(items, query)
            index, first = 1, 1
        end
    end

    local function draw()
        local lines = {}
        local function add(text, style)
            if #lines < height then lines[#lines + 1] = styled(fit(text), style) end
        end

        local error_line = #errors > 0 and 1 or 0
        local details = height >= 6 and 2 or 0
        local diagnostic_rows = 0
        if empty_catalog and height >= 7 then
            -- Preserve room for search, one selection, and details.
            diagnostic_rows = math.min(#locations + 2, math.max(0, height - 4 - details - error_line))
        end
        local capacity = math.max(1, height - 2 - details - diagnostic_rows - error_line)
        first = math.max(1, math.min(first, math.max(1, #matches - capacity + 1)))
        if index < first then first = index end
        if index >= first + capacity then first = index - capacity + 1 end

        add("Search: " .. query .. "_", "bold")
        local count = string.format("%d/%d agents", #matches, #items)
        if #matches > capacity then
            count = count .. string.format(" · %d–%d", first, math.min(#matches, first + capacity - 1))
        end
        add(count, "dim")

        if #matches == 0 then
            add("No matching agents. Backspace or Ctrl+U to clear.", "dim")
        else
            for i = first, math.min(#matches, first + capacity - 1) do
                local item = matches[i]
                local prefix = i == index and "› " or "  "
                local label = prefix .. item.name .. "  [" .. item.scope .. "]  " .. item.description
                if i == index then
                    add(label, "item_selected")
                elseif #lines < height then
                    local name = fit(prefix .. item.name)
                    local remaining = math.max(0, width - host.ui.display_width(name))
                    local suffix = "  [" .. item.scope .. "]  " .. item.description
                    if remaining > 0 then suffix = host.ui.truncate_text(suffix, remaining).head else suffix = "" end
                    lines[#lines + 1] = { { name, "bold" }, { suffix, "dim" } }
                end
            end
        end

        local chosen = matches[index]
        if chosen and details > 0 then
            add("Model: " .. (chosen.model or "inherit") .. "  ·  Thinking: " .. (chosen.thinking or "inherit"), "dim")
            add(chosen.path or "No custom persona", "dim")
        end
        if error_line > 0 then
            add(string.format("%d discovery error(s) — see Maki log", #errors), "bold")
        end
        if diagnostic_rows > 0 then
            add("No custom agents. Add a Markdown definition to:", "bold")
            local visible = math.min(#locations, diagnostic_rows - 1)
            -- Reserve a footer for omitted paths when the terminal is small.
            if visible < #locations then visible = math.max(0, visible - 1) end
            for i = 1, visible do
                local location = locations[i]
                add(location.scope .. " [" .. location.status .. "]: " .. location.path, "dim")
            end
            if visible < #locations then
                add("More directories in the Maki log.", "dim")
            elseif #locations == 0 then
                add("No search directories available; check configuration.", "dim")
            end
        end
        buf:set_lines(lines)
    end

    host.async.spawn(function()
        local selected
        local ok, err = pcall(function()
            draw()
            while true do
                local event = win:recv()
                if not event or event.type == "close" then break end
                if event.type == "resize" then
                    width = event.width or width
                    height = event.height or height
                elseif event.type == "paste" then
                    change_query(append_query(query, event.text or ""))
                elseif event.type == "key" then
                    local key = event.key
                    if key == "<Esc>" then break
                    elseif key == "<CR>" then
                        if matches[index] then selected = matches[index]; break end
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
            host.ui.flash("Agent picker failed; see Maki log")
            host.log.error(tostring(err))
            return
        end
        if selected then on_select(selected) end
    end)
end

return M
