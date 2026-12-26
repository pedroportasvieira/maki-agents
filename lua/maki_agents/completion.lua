-- SPDX-License-Identifier: MIT
local Matcher = require("maki_agents.matcher")
local M = {}

local NS = "agent-completion"
local MAX_WIDTH = 40
local MAX_NAMES = 3
local NONE_TEXT = "no matching agent"
local ENTER_HINT = " · Enter"
local MORE_MARK = "+%d"
local ACCEPT_HINT = " · → to autocomplete"
-- Tab cannot be used: the native "/" command palette takes it first.
local ACCEPT_KEY = "<Right>"

-- Query after "/agent " while cursor at end of single-line input.
function M.parse(text, cursor)
    if type(text) ~= "string" then return nil end
    cursor = cursor or #text
    if cursor ~= #text or text:find("[\n\r%z\1-\31]") then return nil end
    return text:match("^ */agent +(%S*)$")
end

local function clean(text)
    return (text:gsub("%c", ""))
end

local function span_mark(start, spans, position)
    return { start = start, virt_text = { spans }, virt_text_pos = position }
end

-- Marks describing what Enter on the current query will do. A single
-- suggestion also hints the accept key when the hint fits max_width.
function M.marks(matches, query, cursor, max_width, ui)
    max_width = max_width or MAX_WIDTH
    local function fit(text)
        return ui and ui.truncate_text(text, max_width).head or text:sub(1, max_width)
    end
    local function hinted(text)
        local full = text .. ACCEPT_HINT
        local width = ui and ui.display_width and ui.display_width(full) or #full
        return width <= max_width and full or text
    end
    if query == nil then return {} end
    local kind, ranked, agent = Matcher.resolve(matches, query)
    if kind == "select" then
        local needle = query:lower()
        if agent.name:lower():sub(1, #needle) == needle then
            local suffix = agent.name:sub(#needle + 1)
            if suffix == "" then return {} end
            return { span_mark(cursor, { hinted(clean(suffix)), "dim" }, "inline") }
        end
        return { span_mark(cursor, { clean(fit(hinted("→ " .. agent.name))), "dim" }, "eol") }
    end
    if kind == "none" then
        return { span_mark(cursor, { NONE_TEXT, "dim" }, "eol") }
    end
    local shown = {}
    for i = 1, math.min(#ranked, MAX_NAMES) do shown[i] = clean(ranked[i].name) end
    if #ranked > MAX_NAMES then shown[#shown + 1] = string.format(MORE_MARK, #ranked - MAX_NAMES) end
    return { span_mark(cursor, { clean(fit(table.concat(shown, " · ") .. ENTER_HINT)), "dim" }, "eol") }
end

-- Edit replacing the query with the single suggested agent, or nil when the
-- query is empty, ambiguous, unknown or already the agent's exact name.
function M.accept(matches, query, cursor)
    if query == nil or query == "" then return nil end
    local kind, _, agent = Matcher.resolve(matches, query)
    if kind ~= "select" or agent.name == query then return nil end
    return { start = cursor - #query, stop = cursor, text = agent.name }
end

-- Registers InputChanged/ModeChanged and the accept key; candidates_fn
-- returns agent names (ordered, default first) once per mode entry per session.
function M.attach(host, candidates_fn, max_width)
    local session_id, version, warned
    local placed = {} -- session_id -> version last decorated
    local items_by_session = {}

    local function decorate(sid, ver, marks)
        if not ver then return end
        local ok, res, err = pcall(host.ui.input_decorate, {
            ns = NS, marks = marks, version = ver, session_id = sid,
        })
        if not ok then host.log.error("maki-agents: " .. tostring(res))
        elseif not res then host.log.debug("maki-agents: completion decorate skipped: " .. tostring(err))
        elseif #marks > 0 then placed[sid] = ver
        else placed[sid] = nil end
    end

    local function clear(sid)
        local ver = placed[sid]
        if not ver then return end
        placed[sid] = nil
        decorate(sid, ver, {})
    end

    local function on_mode()
        local mode = host.fn and host.fn.mode and host.fn.mode() or "n"
        if mode ~= "i" then
            if session_id then clear(session_id) end
            items_by_session = {}
        end
    end

    local function items_for(sid)
        local items = items_by_session[sid]
        if not items then
            local ok, names = pcall(candidates_fn)
            if not ok then
                host.log.warn("maki-agents: could not discover agents for suggestions: " .. tostring(names))
                names = {}
            end
            items = {}
            for i, name in ipairs(names or {}) do items[i] = { name = name } end
            items_by_session[sid] = items
        end
        return items
    end

    local function on_input(event)
        local data = event.data or {}
        if data.session_id ~= session_id then
            for sid in pairs(placed) do clear(sid) end
            session_id, items_by_session = data.session_id, {}
        end
        version = data.version
        if data.text == nil then
            if not warned then
                warned = true
                host.log.info("maki-agents: input text unavailable; agent suggestions disabled")
            end
            if session_id then clear(session_id) end
            return
        end
        local query = M.parse(data.text, data.cursor)
        if not query then
            if session_id then clear(session_id) end
            return
        end
        decorate(session_id, version, M.marks(items_for(session_id), query, data.cursor, max_width, host.ui))
    end

    local function on_accept(event, fallback_once)
        local input = event and event.input
        if type(input) ~= "table" or type(input.text) ~= "string" then
            return fallback_once()
        end
        local cursor = input.cursor
        if cursor == nil then cursor = #input.text end
        local query = M.parse(input.text, cursor)
        local edit = query and M.accept(items_for(input.session_id), query, cursor)
        if not edit then return fallback_once() end
        edit.version, edit.session_id, edit.strict = input.version, input.session_id, true
        local ok, res, err = pcall(host.ui.input_edit, edit)
        if not ok or not res then
            host.log.debug("maki-agents: completion accept skipped: " .. tostring(ok and err or res))
            return fallback_once()
        end
    end

    local function accept_handler(event)
        local called = false
        local function fallback_once()
            if called then return end
            called = true
            if event and type(event.fallback) == "function" then
                local ok, err = pcall(event.fallback)
                if not ok then
                    host.log.error("maki-agents: right-key fallback failed: " .. tostring(err))
                end
            end
        end
        local ok, err = pcall(on_accept, event, fallback_once)
        if not ok then
            host.log.error("maki-agents: " .. tostring(err))
            fallback_once()
        end
    end

    local function guard(fn)
        return function(event)
            local ok, err = pcall(fn, event)
            if not ok then host.log.error("maki-agents: " .. tostring(err)) end
        end
    end
    host.api.create_autocmd("InputChanged", { callback = guard(on_input) })
    host.api.create_autocmd("ModeChanged", { callback = guard(on_mode) })
    host.keymap.set("i", ACCEPT_KEY, accept_handler, { desc = "Accept /agent suggestion" })
end

return M
