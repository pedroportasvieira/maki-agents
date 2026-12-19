-- SPDX-License-Identifier: MIT
local Matcher = require("maki_agents.matcher")
local M = {}

local NS = "agent-completion"
local MAX_WIDTH = 40
local MAX_NAMES = 3
local NONE_TEXT = "no matching agent"
local ENTER_HINT = " · Enter"
local MORE_MARK = "+%d"

-- Query after "/agent " while cursor at end of single-line input.
function M.parse(text, cursor)
    text, cursor = text or "", cursor or #text
    if cursor ~= #text or text:find("[\n\r%z\1-\31]") then return nil end
    return text:match("^ */agent +(%S*)$")
end

local function clean(text)
    return (text:gsub("%c", ""))
end

local function span_mark(start, spans, position)
    return { start = start, virt_text = { spans }, virt_text_pos = position }
end

-- Marks describing what Enter on the current query will do.
function M.marks(matches, query, cursor, max_width, ui)
    max_width = max_width or MAX_WIDTH
    local function fit(text)
        return ui and ui.truncate_text(text, max_width).head or text:sub(1, max_width)
    end
    if query == nil then return {} end
    local kind, ranked, agent = Matcher.resolve(matches, query)
    if query == "" then
        local names = {}
        for i = 1, math.min(#ranked, MAX_NAMES) do names[i] = clean(ranked[i].name) end
        if #ranked > MAX_NAMES then names[#names + 1] = string.format(MORE_MARK, #ranked - MAX_NAMES) end
        return { span_mark(cursor, { clean(fit(table.concat(names, " · ") .. ENTER_HINT)), "dim" }, "eol") }
    end
    if kind == "select" then
        if agent.name:lower():sub(1, #query) == query:lower() then
            local suffix = agent.name:sub(#query + 1)
            if suffix == "" then return {} end
            return { span_mark(cursor, { clean(suffix), "dim" }, "inline") }
        end
        return { span_mark(cursor, { clean(fit("→ " .. agent.name)), "dim" }, "eol") }
    end
    if kind == "none" then
        return { span_mark(cursor, { NONE_TEXT, "dim" }, "eol") }
    end
    local shown = {}
    for i = 1, math.min(#ranked, MAX_NAMES) do shown[i] = clean(ranked[i].name) end
    if #ranked > MAX_NAMES then shown[#shown + 1] = string.format(MORE_MARK, #ranked - MAX_NAMES) end
    return { span_mark(cursor, { clean(fit(table.concat(shown, " · ") .. ENTER_HINT)), "dim" }, "eol") }
end


-- Registers InputChanged/ModeChanged; candidates_fn returns agent names
-- (ordered, default first) once per mode entry per session.
function M.attach(host, candidates_fn, max_width)
    local session_id, version, warned
    local placed = {} -- session_id -> version last decorated
    local names_by_session = {}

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
            names_by_session = {}
        end
    end

    local function on_input(event)
        local data = event.data or {}
        if data.session_id ~= session_id then
            for sid in pairs(placed) do clear(sid) end
            session_id, names_by_session = data.session_id, {}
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
        local names = names_by_session[session_id]
        if not names then
            local ok, result = pcall(candidates_fn)
            if not ok then host.log.warn("maki-agents: could not discover agents for suggestions: " .. tostring(result)) end
            names = result or {}
            names_by_session[session_id] = names
        end
        local items = {}
        for i, name in ipairs(names) do items[i] = { name = name } end
        decorate(session_id, version, M.marks(items, query, data.cursor, max_width, host.ui))
    end

    local function guard(fn)
        return function(event)
            local ok, err = pcall(fn, event)
            if not ok then host.log.error("maki-agents: " .. tostring(err)) end
        end
    end
    host.api.create_autocmd("InputChanged", { callback = guard(on_input) })
    host.api.create_autocmd("ModeChanged", { callback = guard(on_mode) })
end

return M
