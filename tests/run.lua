-- SPDX-License-Identifier: MIT
package.path = "lua/?.lua;lua/?/init.lua;" .. package.path
local Manifest = require("maki_agents.manifest")
local Catalog = require("maki_agents.catalog")
local Session = require("maki_agents.session")
local State = require("maki_agents.state")

local passed, failed = 0, 0
local function equal(a, b)
    assert(a == b, "expected " .. tostring(b) .. ", got " .. tostring(a))
end
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then passed = passed + 1; print("PASS " .. name)
    else failed = failed + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
end
local function decode() return { name = "reviewer", skills = { "review" }, model = "inherit", thinking = "high" } end
local function plain() return assert(Manifest.parse("You are a reviewer.", "reviewer.md", decode)) end

test("plain Markdown", function()
    equal(plain().name, "reviewer")
    equal(plain().body, "You are a reviewer.")
end)
test("frontmatter and CRLF", function()
    local agent = assert(Manifest.parse("---\r\nname: reviewer\r\n---\r\nReview.\r\n", "a.md", decode))
    equal(agent.name, "reviewer"); equal(agent.model, nil); equal(agent.thinking, "high")
    equal(agent.skills[1], "review"); equal(agent.body, "Review.")
end)
test("malformed and unsupported definitions", function()
    equal(Manifest.parse("---\nname: x", "x.md", decode), nil)
    equal(Manifest.parse(" ", "x.md", decode), nil)
    equal(Manifest.parse("body", "default.md", decode), nil)
    equal(Manifest.parse("---\na: b\n---\nbody", "x.md", function() return { tools = {} } end), nil)
    equal(Manifest.parse("---\na: b\n---\nbody", "x.md", function() return { skills = {"a", "a"} } end), nil)
    equal(Manifest.parse("---\na: b\n---\nbody", "x.md", function() return { mode = "subagent" } end), nil)
end)
test("native skill names are hints only", function()
    local a = plain(); a.skills = {"review"}; a.path = "/library/reviewer.md"
    local prompt = Manifest.prompt(a)
    assert(prompt:find("review", 1, true)); assert(prompt:find(a.path, 1, true))
end)

local fake_count = 0
local function fake()
    fake_count = fake_count + 1
    local prefix = "s" .. fake_count .. "-"
    local files, directories, sessions, events = {}, {}, {}, {}
    local host = {
        fs = {
            joinpath = function(...) return table.concat({...}, "/") end,
            dir = function(path) return directories[path] end,
            read = function(path) return files[path] end,
            metadata = function(path)
                if files[path] then return { is_file = true, size = #files[path] } end
                if directories[path] then return { is_dir = true } end
            end,
            mkdir = function() return true end,
            atomic_write = function(path, value) files[path] = value; events[#events+1] = "save"; return true end,
        },
        session = {
            data_dir = function(opts) return "/state/" .. opts.session end,
            new = function(opts)
                equal(opts.focus, true); equal(opts.prompt, nil)
                local id = prefix .. tostring(#sessions + 1)
                sessions[#sessions+1] = opts
                events[#events+1] = "new"
                return id
            end,
            focus = function(id) events[#events+1] = "focus:" .. id; return true end,
            delete = function(id) events[#events+1] = "delete:" .. id; return true end,
        },
        log = { warn = function() end, error = function() end },
    }
    return host, files, directories, sessions, events
end

test("catalog precedence and ordering", function()
    local h, f, d = fake()
    d["/global"] = { {"b.md", "file"}, {"a.md", "file"} }
    d["/project"] = { {"a.md", "file"} }
    f["/global/b.md"], f["/global/a.md"], f["/project/a.md"] = "B", "A", "A project"
    local by_name, ordered, errors = Catalog.discover(h.fs, decode, {
        {path="/global",scope="user"}, {path="/project",scope="project"},
    })
    equal(#errors, 0); equal(ordered[1].name, "a"); equal(by_name.a.body, "A project")
end)
test("duplicates and invalid overrides", function()
    local h, f, d = fake()
    d["/global"] = { {"a.md", "file"} }; f["/global/a.md"] = "A"
    d["/project"] = { {"a.md", "file"} }; f["/project/a.md"] = " "
    local by_name, _, errors = Catalog.discover(h.fs, decode, {
        {path="/global",scope="user"}, {path="/project",scope="project"},
    })
    equal(by_name.a, nil); equal(#errors, 1)
    d["/project"] = { {"x.md", "file"}, {"y.md", "file"} }
    f["/project/x.md"], f["/project/y.md"] = "---\na: b\n---\nX", "---\na: b\n---\nY"
    by_name = Catalog.discover(h.fs, decode, {{path="/project",scope="project"}})
    equal(by_name.reviewer, nil)
end)
test("native focused empty session, model and thinking", function()
    local h, _, _, sessions, events = fake()
    local agent = plain(); agent.model = "provider/model"; agent.thinking = "high"
    assert(Session.start(h, agent))
    equal(table.concat(events, ","), "new,save")
    equal(sessions[1].model, "provider/model"); equal(sessions[1].thinking, "high")
end)
test("session isolation and immutable snapshot", function()
    local h = fake()
    local a = plain()
    local id = assert(Session.start(h, a))
    a.body = "Changed"
    equal(State.load(h, id).name, "reviewer")
    assert(Session.hint(h, {session_id=id}):find("You are a reviewer.", 1, true))
    local normal = assert(Session.start(h, nil))
    equal(Session.hint(h, {session_id=normal}), "")
    equal(Session.hint(h, nil), "")
end)
test("failed write does not delete the visible new session", function()
    local h, _, _, _, events = fake()
    h.fs.atomic_write = function() return nil, "disk error" end
    local id, err, failed_id = Session.start(h, plain())
    equal(id, nil); assert(err:find("disk error", 1, true))
    assert(failed_id); equal(table.concat(events, ","), "new")
    assert(Session.hint(h, {session_id=failed_id}):find("activation failed", 1, true))
end)
test("corrupted snapshot reported", function()
    local h, f = fake()
    f["/state/s1/primary-agent-v1"] = "invalid"
    local record, err = State.load(h, "s1")
    equal(record, nil); assert(err)
end)

test("unreadable existing snapshot is not treated as normal", function()
    local h, f = fake()
    local id = assert(Session.start(h, plain()))
    h.fs.read = function() return nil, "permission denied" end
    local record, err = State.load(h, id)
    equal(record, nil); equal(err, "permission denied")
end)

local Picker = require("maki_agents.picker")
local function picker_host(keys)
    local closed, rows = false, {}
    local i = 0
    local win = {
        height = 8,
        recv = function()
            i = i + 1
            if keys[i] then return {type="key", key=keys[i]} end
        end,
        close = function() closed = true end,
    }
    local host = {
        ui = {
            buf = function() return { set_lines = function(_, lines) rows = lines end } end,
            open_win = function() return win end,
            flash = function() error("unexpected picker error") end,
        },
        async = { spawn = function(fn) fn() end },
        log = { error = function(err) error(err) end },
    }
    return host, function() return closed, rows end
end

test("picker selects agent, not a model turn", function()
    local host, info = picker_host({"<Down>", "<CR>"})
    local selected
    local a = plain(); a.scope = "user"
    Picker.open(host, {a}, {}, function(agent) selected = agent.name end)
    equal(selected, "reviewer")
    local closed = info(); equal(closed, true)
end)
test("picker cancellation has no selection", function()
    local host, info = picker_host({"<Esc>"})
    Picker.open(host, {}, {}, function() error("must not select") end)
    local closed = info(); equal(closed, true)
end)
test("picker supports native default", function()
    local host = picker_host({"<CR>"})
    local selected
    Picker.open(host, {}, {}, function(agent) selected = agent.name end)
    equal(selected, "default")
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
