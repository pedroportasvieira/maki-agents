-- SPDX-License-Identifier: MIT
local M = {}

-- The picker is intentionally local: no tool registration or model calls.
function M.open(host, agents, errors, on_select)
    local items = { { name = "default", description = "New standard Maki session", scope = "built-in" } }
    for _, agent in ipairs(agents) do items[#items + 1] = agent end

    local buf = host.ui.buf()
    local win = host.ui.open_win(buf, {
        title = "Agents",
        width = "85%",
        height = "75%",
        border = "rounded",
        focus = true,
        footer = { { "↑/↓", "select" }, { "Enter", "new session" }, { "Esc", "close" } },
    })
    local index = 1
    local window_height = win.height

    local function draw()
        local height = math.max(1, window_height - 4)
        local first = math.max(1, math.min(index, #items - height + 1))
        if index < first then first = index end
        local lines = {
            "Select an agent to start a new conversation.",
            #errors > 0 and ("Definition errors: " .. #errors .. " (see Maki log)") or "",
        }
        for i = first, math.min(#items, first + height - 1) do
            local item = items[i]
            local label = (i == index and "> " or "  ") .. item.name
                .. " [" .. item.scope .. "] — " .. item.description
            lines[#lines + 1] = { { label, i == index and "item_selected" or "dim" } }
        end
        local chosen = items[index]
        lines[#lines + 1] = chosen.path or "No custom persona"
        lines[#lines + 1] = "Model: " .. (chosen.model or "inherit") .. " | Thinking: " .. (chosen.thinking or "inherit")
        buf:set_lines(lines)
    end

    host.async.spawn(function()
        local selected
        local ok, err = pcall(function()
            draw()
            while true do
                local event = win:recv()
                if not event or event.type == "close" then break end
                if event.type == "resize" and event.height then window_height = event.height end
                if event.type == "key" then
                    local key = event.key
                    if key == "<Esc>" or key == "q" then break end
                    if key == "<CR>" then selected = items[index]; break end
                    if key == "<Down>" or key == "j" then index = math.min(index + 1, #items) end
                    if key == "<Up>" or key == "k" then index = math.max(index - 1, 1) end
                    if key == "<Home>" then index = 1 end
                    if key == "<End>" then index = #items end
                end
                draw()
            end
        end)
        win:close()
        if not ok then host.ui.flash("Agent picker failed; see Maki log"); host.log.error(tostring(err)); return end
        if selected then on_select(selected) end
    end)
end

return M
