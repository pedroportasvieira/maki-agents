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

local function fake_keymap()
    local keymap = {
        handlers = {},
        reservations = {}, -- mode .. "|" .. lhs -> owner plugin
    }
    function keymap.normalize(lhs)
        if type(lhs) ~= "string" or lhs == "" then return nil, "invalid key" end
        local aliases = {
            ["<Enter>"] = "<CR>", ["<Return>"] = "<CR>", ["<Escape>"] = "<Esc>",
            ["<Backspace>"] = "<BS>", [" "] = "<Space>",
        }
        if aliases[lhs] then return aliases[lhs] end
        if #lhs == 1 then return lhs end
        if lhs:match("^<C%-%u>$") then return "<C-" .. lhs:sub(4,4):lower() .. ">" end
        if lhs:match("^<C%-%a>$") or lhs:match("^<C%-%p>$") then return lhs end
        if lhs:match("^<F%d+>$") then return lhs end
        if lhs == "<Space>" or lhs == "<CR>" or lhs == "<Esc>" or lhs == "<BS>"
            or lhs == "<Tab>" or lhs == "<S-Tab>" or lhs == "<Paste>"
            or lhs == "<Right>" or lhs == "<Up>" or lhs == "<Down>" or lhs == "<Left>"
            or lhs == "<Home>" or lhs == "<End>" or lhs == "<Del>" or lhs == "<Insert>" then
            return lhs
        end
        if lhs:match("^<M%-.+>$") or lhs:match("^<C%-M%-.+>$") then return lhs end
        return nil, "invalid key: " .. tostring(lhs)
    end
    function keymap.set(mode, lhs, rhs, opts)
        opts = opts or {}
        local modes = type(mode) == "table" and mode or { mode }
        local key0 = modes[1] .. "|" .. lhs
        local owner = keymap.reservations[key0]
        if opts.unique and owner then
            error("key already bound by " .. owner)
        end
        for _, m in ipairs(modes) do
            keymap.handlers[m .. "|" .. lhs] = rhs
        end
    end
    function keymap.del(mode, lhs)
        local modes = type(mode) == "table" and mode or { mode }
        for _, m in ipairs(modes) do
            keymap.handlers[m .. "|" .. lhs] = nil
        end
    end
    return keymap
end

local fake_count = 0
local function fake()
    fake_count = fake_count + 1
    local prefix = "s" .. fake_count .. "-"
    local files, directories, sessions, events = {}, {}, {}, {}
    local timers = {}
    local host
    host = {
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
            current = function() return host.current_session end,
        },
        log = {
            warn = function() end, error = function() end,
            info = function() end, debug = function() end,
        },
        keymap = fake_keymap(),
        defer_fn = function(fn, ms)
            local timer = { stopped = false }
            timer.stop = function() timer.stopped = true end
            timers[#timers+1] = { fn = fn, ms = ms, timer = timer }
            return timer
        end,
    }
    host.timers = timers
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
local function picker_host(keys, terminal, on_open)
    local closed, rows, options, configs = false, {}, nil, {}
    local i = 0
    local win = {
        recv = function()
            i = i + 1
            local item = keys[i]
            if type(item) == "table" then return item end
            if item then return {type="key", key=item} end
        end,
        set_config = function(_, cfg) configs[#configs + 1] = cfg end,
        close = function() closed = true end,
    }
    local host = {
        uv = { os_homedir = function() return "/home/test" end },
        ui = {
            terminal_size = function() return terminal or { cols=160, rows=50 } end,
            display_width = function(text) return #text end,
            truncate_text = function(text, width) return {head=text:sub(1, width), tail=text:sub(width+1)} end,
            buf = function() return { set_lines = function(_, lines) rows = lines end } end,
            open_win = function(_, opts)
                options = opts
                if on_open then on_open(opts) end
                -- Simulate actual content dimensions, excluding the two border cells.
                win.width, win.height = math.max(1, opts.width - 2), math.max(1, opts.height - 2)
                return win
            end,
            flash = function() error("unexpected picker error") end,
        },
        async = { spawn = function(fn) fn() end },
        log = { error = function(err) error(err) end },
    }
    return host, function() return closed, rows, options, configs, i end
end

local function rendered(rows)
    local lines = {}
    for _, row in ipairs(rows) do
        local spans = {}
        for _, span in ipairs(row) do spans[#spans + 1] = span[1] end
        lines[#lines + 1] = table.concat(spans)
    end
    return table.concat(lines, "\n")
end

test("picker selects agent, not a model turn", function()
    local host, info = picker_host({"<Down>", "<CR>"})
    local selected
    local a = plain(); a.scope = "user"
    Picker.open(host, {a}, {}, {}, function(agent) selected = agent.name end)
    equal(selected, "reviewer")
    local closed = info(); equal(closed, true)
end)
test("picker cancellation has no selection", function()
    local host, info = picker_host({"<Esc>"})
    Picker.open(host, {}, {}, {}, function() error("must not select") end)
    local closed = info(); equal(closed, true)
end)
test("picker supports native default", function()
    local host = picker_host({"<CR>"})
    local selected
    Picker.open(host, {}, {}, {}, function(agent) selected = agent.name end)
    equal(selected, "default")
end)

test("search is case-insensitive; j/k/q are searchable", function()
    local host = picker_host({"R", "E", "V", "<CR>"})
    local selected
    local a = plain(); a.scope = "user"
    Picker.open(host, {a}, {}, {}, function(agent) selected = agent.name end)
    equal(selected, "reviewer")
    equal(#Picker.filter({ {name="qa"}, {name="job"}, {name="kotlin"} }, "q"), 1)
end)

test("no matching agent cannot open a session; backspace recovers", function()
    local a = plain(); a.scope = "user"
    local host = picker_host({"x", "<CR>", "<BS>", "<Down>", "<CR>"})
    local selected
    Picker.open(host, {a}, {}, {}, function(agent) selected = agent.name end)
    equal(selected, "reviewer")
end)

test("paste and clear search", function()
    local a = plain(); a.scope = "user"
    local host = picker_host({{type="paste",text="REV"}, "<C-u>", "<CR>"})
    local selected
    Picker.open(host, {a}, {}, {}, function(agent) selected = agent.name end)
    equal(selected, "default")
end)

test("empty catalogue shows directory paths and statuses", function()
    local host, info = picker_host({"<Esc>"})
    Picker.open(host, {}, {}, {
        {scope="user", path="/config/agents", status="missing"},
        {scope="project", path="/project/.maki/agents", status="scanned"},
    }, function() error("must not select") end)
    local closed, rows, opts = info()
    assert(closed); assert(opts.height < 18); equal(opts.width, 82)
    local text = rendered(rows)
    assert(text:find("/config/agents", 1, true))
    assert(text:find("/project/.maki/agents", 1, true))
    assert(text:find("not created", 1, true))
    assert(text:find("\n\nNo custom agents found", 1, true))
    assert(not text:find("Search:", 1, true))
    assert(not text:find("1/1", 1, true))
    assert(not text:find("Model:", 1, true))
    assert(not text:find("No custom persona", 1, true))
    assert(not text:find("More directories", 1, true))
end)

test("empty catalogue can scroll to every directory in a short terminal", function()
    local roots = {
        {scope="user", path="/config/agents", status="missing"},
        {scope="project", path="/project/agents", status="scanned"},
        {scope="configured", path="/external/agents", status="unreadable"},
    }
    local host, info = picker_host({"<End>", "<Esc>"}, {cols=80,rows=12})
    Picker.open(host, {}, {"cannot read external"}, roots, function() error("must not select") end)
    local _, rows = info()
    local text = rendered(rows)
    assert(text:find("/external/agents", 1, true))
    assert(text:find("unreadable", 1, true))
    assert(#rows <= 6)
    assert(not text:find("More directories", 1, true))
end)

test("empty catalogue wraps long paths without ellipsis", function()
    local path = "/home/user/a-very-long-agent-library/agents"
    local host, info = picker_host({"<Esc>"}, {cols=28,rows=40})
    Picker.open(host, {}, {}, {{scope="user",path=path,status="scanned"}}, function() error("must not select") end)
    local _, rows = info()
    local text = rendered(rows):gsub("\n", "")
    assert(text:find(path, 1, true))
end)

test("default selection has no irrelevant persona or model details", function()
    local host, info = picker_host({"<Esc>"})
    local a = plain(); a.scope = "user"
    Picker.open(host, {a}, {}, {}, function() error("must not select") end)
    local _, rows = info()
    local text = rendered(rows)
    assert(text:find("reviewer", 1, true))
    assert(not text:find("Model:", 1, true))
    assert(not text:find("No custom persona", 1, true))
    assert(not text:find("No custom agents found", 1, true))
end)

test("custom selection shows its model and source separately", function()
    local host, info = picker_host({"<Down>", "<Esc>"})
    local a = plain(); a.scope = "user"; a.model = "provider/model"; a.path = "/config/agents/reviewer.md"
    Picker.open(host, {a}, {}, {}, function() error("must not select") end)
    local _, rows = info()
    local text = rendered(rows)
    assert(text:find("\n\nModel: provider/model", 1, true))
    assert(text:find(a.path, 1, true))
end)

test("picker abbreviates home paths without mutating agent definitions", function()
    local host, info = picker_host({"<Down>", "<CR>"})
    local a = plain(); a.scope = "user"; a.path = "/home/test/.agents/agents/reviewer.md"
    local selected
    Picker.open(host, {a}, {}, {}, function(agent) selected = agent end)
    local _, rows = info()
    local text = rendered(rows)
    assert(text:find("~/.agents/agents/reviewer.md", 1, true))
    assert(not text:find("/home/test", 1, true))
    equal(selected.path, "/home/test/.agents/agents/reviewer.md")
end)

test("empty catalogue abbreviates home roots but preserves external paths", function()
    local host, info = picker_host({"<Esc>"})
    local roots = {
        {scope="user", path="/home/test/.config/maki/agents", status="missing"},
        {scope="configured", path="/home/test-other/agents", status="scanned"},
    }
    Picker.open(host, {}, {}, roots, function() error("must not select") end)
    local _, rows = info()
    local text = rendered(rows)
    assert(text:find("~/.config/maki/agents", 1, true))
    assert(text:find("/home/test-other/agents", 1, true))
    equal(roots[1].path, "/home/test/.config/maki/agents")
end)

test("small terminal bounds and resize", function()
    local host, info = picker_host({{type="resize",width=24,height=4}, "<Esc>"}, {cols=30,rows=12})
    local a = plain(); a.scope = "user"
    Picker.open(host, {a}, {}, {}, function() error("must not select") end)
    local _, rows, opts = info()
    assert(opts.width <= 26 and opts.height <= 8)
    assert(#rows <= 4)
end)

test("large catalog scrolls to last item", function()
    local agents = {}
    for i = 1, 60 do
        agents[i] = {name="agent-" .. i, description="Test", scope="user"}
    end
    local host, info = picker_host({"<End>", "<CR>"})
    local selected
    Picker.open(host, agents, {}, {}, function(agent) selected=agent.name end)
    equal(selected, "agent-60")
    local _, rows, opts = info()
    assert(opts.height <= 18); assert(#rows <= opts.height)
    assert(rendered(rows):find("agent-60", 1, true))
end)

test("catalog reports missing roots and inaccessible locations", function()
    local h, _, directories = fake()
    directories["/empty"] = {}
    local original = h.fs.metadata
    h.fs.metadata = function(path)
        if path == "/denied" then return nil, "permission denied" end
        return original(path)
    end
    local _, ordered, errors, locations = Catalog.discover(h.fs, decode, {
        {path="/missing",scope="user",optional=true},
        {path="/empty",scope="configured"},
        {path="/denied",scope="project",optional=true},
    })
    equal(#ordered, 0); equal(#errors, 1)
    equal(locations[1].status, "missing")
    equal(locations[2].status, "scanned")
    equal(locations[3].status, "unreadable")
end)

test("registered command discovers, activates and resumes a custom agent", function()
    local h, files, directories, sessions = fake()
    local commands, hint, focus, statuses, flashes = {}, nil, nil, {}, {}
    h.env = {config_dir=function() return "/config" end}
    h.uv = {cwd=function() return "/product" end, os_homedir=function() return "/home/test" end}
    h.fs.root = function() return "/product" end
    h.fs.normalize = function(path) return path end
    h.yaml = {decode=decode}
    h.log.info = function() end
    h.async = { spawn = function(fn) fn() end }
    h.api = {
        register_command=function(spec) commands[spec.name]=spec end,
        register_prompt_hint=function(spec) hint=spec.content end,
        create_autocmd=function(_, spec) focus=spec.callback end,
    }
    h.ui = {
        status_segment=function(spec) statuses[spec.session]=spec end,
        flash=function(msg) flashes[#flashes+1]=msg end,
    }
    directories["/home/test/.agents/agents"] = {{"reviewer.md","link"}}
    files["/home/test/.agents/agents/reviewer.md"] = "CUSTOM-REVIEWER: investigate defects."
    _G.maki = h
    local ok, err = pcall(function()
        package.loaded["maki_agents"] = nil
        require("maki_agents").setup()
        assert(commands["/agent"]); equal(commands["/agents"], nil)
        commands["/agent"].handler({fargs={"reviewer"}})
        equal(#sessions, 1); equal(sessions[1].title, "Agent: reviewer")
        local sid
        for id, status in pairs(statuses) do if status.text == "agent:reviewer" then sid=id end end
        assert(sid); assert(hint({session_id=sid}):find("CUSTOM-REVIEWER", 1, true))
        files["/home/test/.agents/agents/reviewer.md"] = nil
        -- A fresh module instance reads saved state, not the removed source.
        package.loaded["maki_agents.session"] = nil
        local resumed = require("maki_agents.session")
        assert(resumed.hint(h,{session_id=sid}):find("CUSTOM-REVIEWER",1,true))
        focus({data={session_id=sid}})
        equal(statuses[sid].text, "agent:reviewer")
        commands["/agent"].handler({fargs={"default"}})
        equal(#sessions, 2)
        for id, status in pairs(statuses) do
            if status.remove then equal(hint({session_id=id}), "") end
        end
        commands["/agent"].handler({fargs={"nonexistent"}})
        equal(#sessions, 2)
        assert(flashes[#flashes]:find("Unknown",1,true))
    end)
    _G.maki = nil
    package.loaded["maki_agents"] = nil
    assert(ok, err)
end)

local Paths = require("maki_agents.paths")
local function path_host(home, config, cwd, root)
    local h, files, directories = fake()
    h.uv = {os_homedir=function() return home end, cwd=function() return cwd end}
    h.env = {config_dir=function() return config end}
    h.fs.root = function() return root end
    h.fs.normalize = function(path)
        if home and path:sub(1,2) == "~/" then return home .. path:sub(2) end
        return path
    end
    return h, files, directories
end

test("display paths only abbreviate the actual home component", function()
    equal(Paths.display("/home/test", "/home/test/"), "~")
    equal(Paths.display("/home/test/.agents", "/home/test/"), "~/.agents")
    equal(Paths.display("/home/test-other/.agents", "/home/test"), "/home/test-other/.agents")
    equal(Paths.display("/external/agents", nil), "/external/agents")
    equal(Paths.display("/external/agents", "/"), "/external/agents")
    equal(Paths.display("C:\\\\Users\\\\test\\\\agents", "C:\\\\Users\\\\test"), "~\\\\agents")
end)

test("automatic shared and Maki paths use dynamic home and config", function()
    local h = path_host("/home/other", "/custom/config/maki", "/repo/src", "/repo")
    local roots = Paths.roots(h, {directories={"~/library/agents"}})
    local expected = {
        "/home/other/.agents/agents", "/custom/config/maki/agents",
        "/home/other/library/agents", "/repo/.agents/agents", "/repo/.maki/agents",
    }
    equal(#roots, #expected)
    for i, path in ipairs(expected) do equal(roots[i].path, path) end
    equal(roots[1].scope, "shared-global"); equal(roots[4].scope, "shared-project")
    equal(roots[3].optional, false)
end)

test("project discovery disabled and non-Git project handling", function()
    local h = path_host("/home/other", "/config", "/work", nil)
    local roots = Paths.roots(h, {project_agents=false})
    equal(#roots, 2)
    roots = Paths.roots(h, {})
    equal(roots[3].path, "/work/.agents/agents")
    equal(roots[4].path, "/work/.maki/agents")
end)

test("home is not a project and paths are deduplicated", function()
    local h = path_host("/home/other", "/config", "/home/other", nil)
    local roots = Paths.roots(h, {directories={"/home/other/.agents/agents"}})
    equal(#roots, 2)
    equal(roots[2].scope, "configured")
    equal(roots[2].path, "/home/other/.agents/agents")
end)

test("missing home or config does not invent a directory", function()
    local h = path_host(nil, nil, nil, nil)
    equal(#Paths.roots(h, {}), 0)
end)

test("all four standard scopes discover agents and project Maki wins", function()
    local h, files, directories = path_host("/home/other", "/config", "/repo", "/repo")
    local roots = Paths.roots(h, {})
    local names = {"shared-global", "maki-global", "shared-project", "maki-project"}
    for i, root in ipairs(roots) do
        directories[root.path] = {{names[i]..".md", "file"}, {"common.md", "link"}}
        files[root.path.."/"..names[i]..".md"] = "Persona " .. names[i]
        files[root.path.."/common.md"] = "Persona " .. names[i]
    end
    local by_name, ordered, errors = Catalog.discover(h.fs, decode, roots)
    equal(#ordered, 5); equal(#errors, 0)
    for _, name in ipairs(names) do assert(by_name[name]) end
    equal(by_name.common.body, "Persona maki-project")
    -- Removing the highest-priority definition falls back to the shared project.
    directories[roots[4].path] = {{"maki-project.md", "file"}}
    by_name = Catalog.discover(h.fs, decode, roots)
    equal(by_name.common.body, "Persona shared-project")
    -- Global-only operation still loads shared and Maki global definitions.
    by_name = Catalog.discover(h.fs, decode, Paths.roots(h, {project_agents=false}))
    equal(by_name.common.body, "Persona maki-global")
    equal(by_name["shared-project"], nil)
end)

test("missing shared directories are optional and visible in diagnostics", function()
    local h = path_host("/home/other", "/config", "/repo", "/repo")
    local _, ordered, errors, locations = Catalog.discover(h.fs, decode, Paths.roots(h, {}))
    equal(#ordered, 0); equal(#errors, 0); equal(#locations, 4)
    for _, location in ipairs(locations) do equal(location.status, "missing") end
end)

local Preferences = require("maki_agents.preferences")

-- Fake native JSON boundary. Tags distinguish arrays and null from objects;
-- the real native decoder/schema validator is exercised by the smoke test.
local json_array = {}
local json_null = {}
local function fake_json(decode, encode)
    local function object(value)
        return type(value) == "table" and value ~= json_null
            and getmetatable(value) ~= json_array
    end
    return {
        decode = decode,
        encode = encode,
        schema_validator = function(schema)
            equal(schema.type, "object")
            equal(schema.additionalProperties.type, "object")
            equal(schema.additionalProperties.additionalProperties, false)
            return {validate = function(_, value)
                if not object(value) then return {"root must be object"} end
                for _, profile in pairs(value) do
                    if not object(profile) then return {"profile must be object"} end
                    for key, setting in pairs(profile) do
                        local rule = schema.additionalProperties.properties[key]
                        if not rule or type(setting) ~= rule.type then return {"invalid setting"} end
                    end
                end
            end}
        end,
    }
end

test("local preferences override individual settings without changing persona", function()
    local a = plain(); a.model = "original/model"; a.thinking = "high"
    local b = plain(); b.name = "other"; b.thinking = "high"
    local profiles = assert(Preferences.parse("profile", fake_json(function()
        return {reviewer={model="custom/model"}, other={thinking="inherit"}}
    end)))
    Preferences.apply({a,b}, profiles)
    equal(a.model,"custom/model"); equal(a.thinking,"high")
    equal(a.body,"You are a reviewer.")
    equal(b.thinking,nil)
end)

test("preferences reject malformed or unsupported values", function()
    for _, value in ipairs({
        {default={model="a"}},
        {["bad/name"]={model="a"}},
        {reviewer={tools={}}},
        {reviewer={thinking=3}},
        {reviewer={model=""}},
        {reviewer={model="a\nb"}},
        {reviewer="model"},
    }) do
        local result = Preferences.parse("data", fake_json(function() return value end))
        equal(result,nil)
    end
    equal(Preferences.parse("data",fake_json(function() error("bad json") end)),nil)
end)

test("optional preferences load dynamically from native config", function()
    local h, files = fake()
    h.env = {config_dir=function() return "/custom/config" end}
    h.json = fake_json(function(text)
        if text == "first" then return {reviewer={model="provider/first"}} end
        if text == "second" then return {reviewer={model="provider/second"}} end
        return nil,"bad json"
    end)
    equal(next(assert(Preferences.load(h))),nil)
    local path = "/custom/config/agent-models.json"
    files[path]="first"
    equal(assert(Preferences.load(h)).reviewer.model,"provider/first")
    files[path]="second"
    equal(assert(Preferences.load(h)).reviewer.model,"provider/second")
    files[path]="bad"
    local result, err = Preferences.load(h)
    equal(result,nil); assert(err:find(path,1,true))
end)

test("preferences apply to native session creation and not existing sessions", function()
    local h, files, directories, sessions = fake()
    local commands, flashes = {}, {}
    h.env={config_dir=function() return "/config" end}
    h.uv={os_homedir=function() return "/home/test" end,cwd=function() return "/product" end}
    h.fs.root=function() return "/product" end
    h.fs.normalize=function(path) return path end
    h.yaml={decode=decode}
    h.json=fake_json(function(text)
        if text == "one" then return {reviewer={model="provider/one",thinking="medium"}} end
        if text == "two" then return {reviewer={model="provider/two",thinking="high"}} end
        return nil,"bad json"
    end)
    h.log.info=function() end
    h.api={
        register_command=function(spec) commands[spec.name]=spec end,
        register_prompt_hint=function() end,
        create_autocmd=function() end,
    }
    h.ui={
        status_segment=function() end,
        flash=function(msg) flashes[#flashes+1]=msg end,
    }
    local source="/home/test/.agents/agents/reviewer.md"
    directories["/home/test/.agents/agents"]={{"reviewer.md","link"}}
    files[source]="Canonical persona"
    local path="/config/agent-models.json"
    files[path]="one"
    _G.maki=h
    local ok,err=pcall(function()
        package.loaded["maki_agents"]=nil
        require("maki_agents").setup()
        local command=commands["/agent"].handler
        command({fargs={"reviewer"}})
        equal(sessions[1].model,"provider/one")
        equal(sessions[1].thinking,"medium")
        files[path]="two"
        command({fargs={"reviewer"}})
        equal(sessions[2].model,"provider/two")
        equal(sessions[2].thinking,"high")
        equal(sessions[1].model,"provider/one")
        equal(files[source],"Canonical persona")
        files[path]="bad"
        command({fargs={"reviewer"}})
        equal(#sessions,2)
        assert(flashes[#flashes]:find("Invalid agent model preferences",1,true))
        command({fargs={"revi"}})
        equal(#sessions,2)
        assert(flashes[#flashes]:find("Invalid agent model preferences",1,true))
        command({fargs={"default"}})
        equal(#sessions,3); equal(sessions[3].model,nil)
        command({fargs={"DEFAULT"}})
        equal(#sessions,4); equal(sessions[4].model,nil)
    end)
    _G.maki=nil
    package.loaded["maki_agents"]=nil
    assert(ok,err)
end)

local ModelPicker = require("maki_agents.model_picker")
local function native_models()
    return {
        available=function() return {"provider/z", "cx/gpt-6.2-sol", "provider/z", "provider/no-thinking"} end,
        info=function(spec) return {supports_thinking=spec ~= "provider/no-thinking"} end,
    }
end

test("model editor filters native catalogue and saves requested effort", function()
    local h = {model=native_models()}
    local e = assert(ModelPicker.begin(h, plain()))
    equal(#e.items, 5)
    ModelPicker.event(h,e,{type="paste",text="CX/GPT-6.2"})
    equal(#e.matches,1)
    ModelPicker.event(h,e,{type="key",key="<CR>"})
    equal(e.stage,"thinking")
    for _=1,5 do ModelPicker.event(h,e,{type="key",key="<Down>"}) end
    local action, profile = ModelPicker.event(h,e,{type="key",key="<CR>"})
    equal(action,"save"); equal(profile.model,"cx/gpt-6.2-sol"); equal(profile.thinking,"medium")
end)

test("model editor uses focused native effort options and skips unsupported thinking", function()
    local h = {model=native_models()}
    h.model.get=function()
        return {spec="provider/z",thinking_options={{name="low"},{name="high"}}}
    end
    local e=assert(ModelPicker.begin(h,plain()))
    ModelPicker.event(h,e,{type="paste",text="provider/z"})
    ModelPicker.event(h,e,{type="key",key="<CR>"})
    equal(#e.items,3)
    equal(e.items[3].value,"high")
    e=assert(ModelPicker.begin(h,plain()))
    ModelPicker.event(h,e,{type="paste",text="no-thinking"})
    local action,profile=ModelPicker.event(h,e,{type="key",key="<CR>"})
    equal(action,"save"); equal(profile.thinking,"inherit")
end)

test("model editor empty list and unavailable API", function()
    local e=assert(ModelPicker.begin({model={available=function() return {} end}},plain()))
    equal(#e.items,2); assert(e.notice:find("No models",1,true))
    equal(ModelPicker.begin({},plain()),nil)
end)

test("Tab configures selected agent without starting a session", function()
    local h,info=picker_host({"<Down>","<Tab>",{type="paste",text="cx/gpt-6.2"},"<CR>",
        "<Down>","<Down>","<Down>","<Down>","<Down>","<CR>","<Esc>"})
    h.model=native_models()
    h.ui.flash=function() end
    local a=plain(); a.scope="user"
    local saves=0
    Picker.open(h,{a},{},{},function() error("must not start session") end,function(agent,profile)
        saves=saves+1; equal(agent.name,"reviewer")
        Preferences.apply({agent},{reviewer=profile})
        return true
    end)
    equal(saves,1); equal(a.model,"cx/gpt-6.2-sol"); equal(a.thinking,"medium")
    local _,rows=info()
    assert(rendered(rows):find("cx/gpt-6.2-sol",1,true))
end)

test("Tab ignores default and Escape cancels an in-progress edit", function()
    local h=picker_host({"<Tab>","<Down>","<Tab>",{type="paste",text="provider/z"},"<CR>","<Esc>","<Esc>"})
    h.model=native_models()
    local a=plain(); a.scope="user"
    Picker.open(h,{a},{},{},function() error("must not start session") end,function() error("must not save") end)
    equal(a.model,nil)
end)

test("saved profiles preserve other agents and reset restores manifest", function()
    local h,files= fake()
    local path="/config/agent-models.json"
    h.env={config_dir=function() return "/config" end}
    local stored={other={model="provider/other"}}
    h.json=fake_json(function() return stored end,
        function(value) stored=value; return "encoded" end)
    files[path]="existing"
    local a=plain(); a.model="original/model"; a.thinking="high"
    Preferences.apply({a},{})
    local updated=assert(Preferences.update(h,"reviewer",{model="provider/z",thinking="medium"}))
    equal(updated.other.model,"provider/other"); equal(files[path],"encoded")
    Preferences.apply({a},updated)
    equal(a.model,"provider/z")
    updated=assert(Preferences.update(h,"reviewer",{}))
    equal(updated.reviewer,nil); equal(updated.other.model,"provider/other")
    Preferences.apply({a},updated)
    equal(a.model,"original/model"); equal(a.thinking,"high")
end)

test("failed writes and malformed existing config do not overwrite file", function()
    local h,files=fake()
    local path="/config/agent-models.json"
    h.env={config_dir=function() return "/config" end}
    files[path]="existing"
    h.json=fake_json(function() return {other={model="provider/other"}} end,function() return "new" end)
    h.fs.atomic_write=function() return nil,"disk full" end
    local result,err=Preferences.update(h,"reviewer",{model="provider/z"})
    equal(result,nil); equal(err,"disk full"); equal(files[path],"existing")
    h.json.decode=function() return nil,"invalid" end
    result=Preferences.update(h,"reviewer",{model="provider/z"})
    equal(result,nil); equal(files[path],"existing")
end)

test("JSON schema rejects null settings and empty arrays at either level", function()
    local fixtures = {
        ["[]"] = setmetatable({}, json_array),
        ['{"reviewer":[]}'] = {reviewer=setmetatable({},json_array)},
        ['{"reviewer":{"model":null}}'] = {reviewer={model=json_null}},
        ['{"reviewer":{"thinking":null}}'] = {reviewer={thinking=json_null}},
        ['{"reviewer":null}'] = {reviewer=json_null},
        ["{}"] = {},
        ['{"reviewer":{}}'] = {reviewer={}},
    }
    local json = fake_json(function(text)
        if fixtures[text] then return fixtures[text] end
        return nil,"invalid JSON"
    end)
    for _, text in ipairs({"[]",'{"reviewer":[]}','{"reviewer":{"model":null}}',
        '{"reviewer":{"thinking":null}}','{"reviewer":null}',"", "{"}) do
        local result = Preferences.parse(text,json)
        equal(result,nil)
    end
    assert(Preferences.parse("{}",json))
    assert(Preferences.parse('{"reviewer":{}}',json))
end)

test("preview YAML is preserved and cannot be silently ignored", function()
    local h,files=fake()
    h.env={config_dir=function() return "/config" end}
    local old="/config/agent-models.yaml"
    files[old]="reviewer:\n  model: provider/old"
    local result,err=Preferences.load(h)
    equal(result,nil); assert(err:find("preview YAML",1,true))
    result=Preferences.update(h,"reviewer",{model="provider/new"})
    equal(result,nil); equal(files[old],"reviewer:\n  model: provider/old")
    equal(files["/config/agent-models.json"],nil)
end)

test("invalid serialized JSON never replaces valid preferences", function()
    local h,files=fake()
    h.env={config_dir=function() return "/config" end}
    local path="/config/agent-models.json"
    files[path]="{}"
    h.json=fake_json(function(text)
        if text=="{}" then return {} end
        return setmetatable({},json_array)
    end,function() return "[]" end)
    equal(Preferences.update(h,"reviewer",{model="provider/model"}),nil)
    equal(files[path],"{}")
end)

local Matcher = require("maki_agents.matcher")
local Completion = require("maki_agents.completion")
local function names(list)
    local out = {}
    for i, item in ipairs(list) do out[i] = item.name end
    return table.concat(out, ",")
end
local function items_of(...)
    local out = {}
    for i, name in ipairs({...}) do out[i] = { name = name } end
    return out
end

test("matcher ranks prefix over substring, case-insensitive and stable", function()
    local items = { {name="default"}, {name="devops"}, {name="developer"}, {name="alpha-dev"} }
    equal(names(Matcher.rank(items, "")), "default,devops,developer,alpha-dev")
    equal(names(Matcher.rank(items, "DEV")), "devops,developer,alpha-dev")
    equal(names(Matcher.rank(items, "op")), "devops,developer")
    local kind, matches, agent = Matcher.resolve(items, "DEV")
    equal(kind, "picker"); equal(#matches, 3); equal(agent, nil)
    equal(select(1, Matcher.resolve(items, "op")), "picker")
    equal(select(1, Matcher.resolve(items, "devops")), "select")
    equal(select(1, Matcher.resolve(items, "ALPHA")), "select")
    equal(select(1, Matcher.resolve(items, "zzz")), "none")
    equal(select(1, Matcher.resolve(items, "")), "picker")
end)

test("matcher treats pattern characters literally and prefers exact", function()
    local items = { {name="a.b"}, {name="axb"}, {name="c[a]"}, {name="dev-ops"}, {name="dev"} }
    equal(names(Matcher.rank(items, "a.b")), "a.b")
    equal(names(Matcher.rank(items, "a%b")), "")
    equal(names(Matcher.rank(items, "c[a]")), "c[a]")
    equal(names(Matcher.rank(items, ".")), "a.b")
    local kind, _, agent = Matcher.resolve(items, "dev")
    equal(kind, "select"); equal(agent.name, "dev")
    local k, _, alpha = Matcher.resolve({ {name="alpha-dev"} }, "ALPHA")
    equal(k, "select"); equal(alpha.name, "alpha-dev")
end)

test("picker rank order and initial query", function()
    local host, info = picker_host({ "<CR>" })
    local sel
    Picker.open(host, { {name="sub-x",scope="user",description="Sub"}, {name="xray",scope="user",description="Ray"} }, {}, {}, function(a) sel = a.name end, nil, { query = "x" })
    equal(sel, "xray")
    local _, rows = info()
    assert(rendered(rows):find("Search: x_", 1, true))
end)
test("picker sanitises and caps initial query", function()
    local host, info = picker_host({ "<Esc>" })
    Picker.open(host, { {name="reviewer",scope="user"} }, {}, {}, function() end, nil, { query = string.rep("a b", 50) })
    local _, rows = info()
    local text = rendered(rows)
    assert(text:find("Search: " .. string.rep("ab", 32) .. "_", 1, true))
end)

test("command resolves unique partial, ambiguous opens picker, unknown flashes", function()
    local h, files, directories, sessions = fake()
    local commands, autocmds, flashes, opens, lines = {}, {}, {}, {}, {}
    h.env = {config_dir=function() return "/config" end}
    h.uv = {cwd=function() return "/product" end, os_homedir=function() return "/home/test" end}
    h.fs.root = function() return "/product" end
    h.fs.normalize = function(path) return path end
    h.yaml = {decode=function() return {name="reviewer"} end}
    h.log.info = function() end
    h.log.debug = function() end
    h.log.warn = function() end
    h.log.error = function() end
    h.async = { spawn = function(fn) fn() end }
    h.api = {
        register_command=function(spec) commands[spec.name]=spec end,
        register_prompt_hint=function() end,
        create_autocmd=function(ev, spec) autocmds[ev] = spec.callback; return ev end,
    }
    h.keymap = fake_keymap()
    h.ui = {
        status_segment=function() end,
        input_decorate=function() return { version = 1 } end,
        display_width=function(t) return #t end,
        truncate_text=function(text, w) return {head=text:sub(1,w), tail=text:sub(w+1)} end,
        terminal_size=function() return {cols=160, rows=50} end,
        flash=function(msg) flashes[#flashes+1]=msg end,
        buf=function() return {set_lines=function(_, l) lines = l end} end,
        open_win=function(_, opts) opens[#opens+1]=opts
            return { recv=function() return nil end, close=function() end, width=80, height=10 } end,
    }
    directories["/home/test/.agents/agents"] = {{"reviewer.md","file"},{"researcher.md","file"},{"solo.md","file"}}
    files["/home/test/.agents/agents/reviewer.md"] = "R"
    files["/home/test/.agents/agents/researcher.md"] = "S"
    files["/home/test/.agents/agents/solo.md"] = "X"
    _G.maki = h
    local ok, err = pcall(function()
        package.loaded["maki_agents"] = nil
        require("maki_agents").setup()
        commands["/agent"].handler({fargs={"revi"}})
        equal(#sessions, 1); equal(sessions[1].title, "Agent: reviewer")
        commands["/agent"].handler({fargs={"sol"}})
        equal(#sessions, 2); equal(sessions[2].title, "Agent: solo")
        commands["/agent"].handler({fargs={"re"}})
        equal(#sessions, 2); equal(#opens, 1); equal(opens[1].title, "Agents")
        local text = {}
        for _, row in ipairs(lines) do for _, span in ipairs(row) do text[#text+1] = span[1] end end
        text = table.concat(text, "\n")
        assert(text:find("Search: re_", 1, true))
        assert(text:find("researcher", 1, true) and text:find("reviewer", 1, true))
        assert(text:find("researcher", 1, true) < text:find("reviewer", 1, true))
        commands["/agent"].handler({fargs={"zzz"}})
        equal(#sessions, 2); assert(flashes[#flashes]:find("Unknown", 1, true))
        commands["/agent"].handler({fargs={"a","b"}})
        assert(flashes[#flashes]:find("Usage", 1, true))
        assert(autocmds["InputChanged"] and autocmds["ModeChanged"])
        assert(h.keymap.handlers["i|<Right>"])
        assert(h.keymap.handlers["i|<C-n>"] and h.keymap.handlers["n|<C-n>"])
    end)
    _G.maki = nil
    package.loaded["maki_agents"] = nil
    assert(ok, err)
end)

test("completion.parse recognises /agent query", function()
    equal(Completion.parse("/agent", 6), nil)
    equal(Completion.parse("/agent ", 7), "")
    equal(Completion.parse("/agent dev", 10), "dev")
    equal(Completion.parse("/agent dev x", 12), nil)
    equal(Completion.parse("/agent  dev"), "dev")
    equal(Completion.parse("/agent dev.", 11), "dev.")
    equal(Completion.parse("/agentx", 7), nil)
    equal(Completion.parse(" /agent d", 9), "d")
    equal(Completion.parse("hello\n/agent d", 14), nil)
    equal(Completion.parse("/agent dev", 7), nil)
    equal(Completion.parse("x/agent d", 9), nil)
    equal(Completion.parse("/agent de-1", 11), "de-1")
end)

test("completion.marks describe Enter outcome", function()
    local ui = { truncate_text = function(text, w) return {head=text:sub(1,w), tail=text:sub(w+1)} end, display_width = function(t) return #t end }
    local items = items_of("zdefault", "developer", "devops", "design", "devtool")
    local m = Completion.marks(items, "d", 10, 200, ui)
    equal(#m, 1); equal(m[1].virt_text_pos, "eol"); equal(m[1].start, 10)
    equal(m[1].virt_text[1][1], "developer · devops · design · +2 · Enter")
    m = Completion.marks(items_of("default", "developer"), "dev", 10, 40, ui)
    equal(m[1].virt_text_pos, "inline"); equal(m[1].virt_text[1][1], "eloper · → to autocomplete")
    m = Completion.marks(items_of("default", "developer"), "DEV", 10, 40, ui)
    equal(m[1].virt_text_pos, "inline"); equal(m[1].virt_text[1][1], "eloper · → to autocomplete")
    m = Completion.marks(items_of("default", "developer"), "dev", 10, 20, ui)
    equal(m[1].virt_text[1][1], "eloper")
    m = Completion.marks(items, "loper", 10, 40, ui)
    equal(m[1].virt_text_pos, "eol"); equal(m[1].virt_text[1][1], "→ developer · → to autocomplete")
    m = Completion.marks(items, "loper", 10, 20, ui)
    equal(m[1].virt_text[1][1], "→ developer")
    for _, q in ipairs({ "d", "", "zzz" }) do
        for _, mark in ipairs(Completion.marks(items, q, 10, 200, ui)) do
            assert(not mark.virt_text[1][1]:find("autocomplete", 1, true))
        end
    end
    m = Completion.marks(items, "developer", 10, 40, ui)
    equal(#m, 0)
    m = Completion.marks(items, "", 10, 200, ui)
    equal(m[1].virt_text_pos, "eol")
    equal(m[1].virt_text[1][1], "zdefault · developer · devops · +2 · Enter")
    assert(m[1].virt_text[1][1]:find("+2 · Enter", 1, true))
    m = Completion.marks(items, "zzz", 10, 40, ui)
    equal(m[1].virt_text[1][1], "no matching agent")
    m = Completion.marks(items, "dev", 10, 12, ui)
    assert(#m[1].virt_text[1][1] <= 12)
    for _, mark in ipairs(Completion.marks(items, "d", 10, 40, ui)) do
        assert(not mark.virt_text[1][1]:find("[\n\r%c]"))
    end
end)

local function completion_host()
    local handlers, calls, fs_calls, log = {}, {}, 0, {}
    local mode = "n"
    local h = {
        fn = { mode = function() return mode end },
        keymap = { set = function(m, lhs, rhs) handlers[m .. lhs] = rhs end },
        ui = {
            input_decorate = function() error("not set") end,
            display_width = function(t) return #t end,
            truncate_text = function(text, w) return {head=text:sub(1,w), tail=text:sub(w+1)} end,
        },
        api = { create_autocmd = function(ev, spec) handlers[ev] = spec.callback end },
        log = {};
    }
    h.log.debug = function(m) log[#log+1] = m end
    h.log.info = function(m) log[#log+1] = m end
    h.log_msgs = log
    h.log.warn = function(m) log[#log+1] = m end
    h.log.error = function(m) log[#log+1] = m end
    return h, handlers, calls, function() fs_calls = fs_calls + 1 end, function() return fs_calls end, function(m) mode = m end
end

test("completion.attach decorates per query and caches discovery", function()
    local h, handlers, calls, discovered, count, set_mode = completion_host()
    h.ui.input_decorate = function(opts) calls[#calls+1] = opts; return { version = opts.version } end
    Completion.attach(h, function() discovered(); return {"default","developer","devops"} end, 40)
    local function ev(text, cursor, version, sid)
        handlers.InputChanged({data={text=text, cursor=cursor or #text, version=version, session_id=sid}})
    end
    set_mode("i")
    handlers.ModeChanged({data={old_mode="n", new_mode="i"}})
    ev("hello", 5, 1, "s1")            -- plain text: no discovery, no decorate
    equal(#calls, 0); equal(count(), 0)
    ev("/agent ", 7, 2, "s1")
    equal(count(), 1); equal(#calls, 1)
    equal(calls[1].ns, "agent-completion"); equal(calls[1].version, 2); equal(calls[1].session_id, "s1")
    ev("/agent de", 9, 3, "s1")
    ev("/agent dev", 10, 4, "s1")
    ev("/agent deve", 11, 5, "s1")
    equal(count(), 1)
    equal(calls[2].marks[1].virt_text_pos, "eol")
    equal(calls[4].marks[1].virt_text_pos, "inline")
    equal(calls[4].marks[1].virt_text[1][1], "loper · → to autocomplete")
    equal(calls[4].marks[1].start, 11)
    ev("hello", 5, 6, "s1")
    equal(#calls[#calls].marks, 0)
    equal(#calls, 5)
    ev("/agent deve", 11, 7, "s1")
    set_mode("n")
    handlers.ModeChanged({data={old_mode="i", new_mode="n"}})
    equal(#calls[#calls].marks, 0)
    equal(calls[#calls].version, 7)
    local n = #calls
    handlers.ModeChanged({data={old_mode="i", new_mode="n"}})
    equal(#calls, n)
    -- different session independent discovery
    set_mode("i")
    handlers.ModeChanged({data={old_mode="n", new_mode="i"}})
    ev("/agent de", 9, 1, "s2")
    equal(count(), 2)
end)

test("completion.attach handles nil text, decorate errors and throws", function()
    local h, handlers, calls = completion_host()
    h.ui.input_decorate = function(opts) calls[#calls+1] = opts; return nil, "stale version" end
    Completion.attach(h, function() return {"developer"} end, 40)
    handlers.InputChanged({data={cursor=0, version=1, session_id="s"}})
    equal(#calls, 0)
    equal(#h.log_msgs, 1)
    handlers.InputChanged({data={text="/agent d", cursor=8, version=1, session_id="s"}})
    equal(#calls, 1)
    h.ui.input_decorate = function() error("boom") end
    handlers.InputChanged({data={text="/agent d", cursor=8, version=2, session_id="s"}})
    handlers.ModeChanged({data={old_mode="i", new_mode="n"}})
end)

test("completion.accept completes only a single differing suggestion", function()
    local items = items_of("default", "developer", "devops", "alpha-dev")
    local e = Completion.accept(items, "deve", 11)
    equal(e.start, 7); equal(e.stop, 11); equal(e.text, "developer")
    e = Completion.accept(items, "DEVE", 11)
    equal(e.start, 7); equal(e.text, "developer")
    e = Completion.accept(items, "alph", 11)
    equal(e.start, 7); equal(e.text, "alpha-dev")
    e = Completion.accept(items, "loper", 12)
    equal(e.start, 7); equal(e.stop, 12); equal(e.text, "developer")
    equal(Completion.accept(items, "dev", 10), nil)
    equal(Completion.accept(items, "", 7), nil)
    equal(Completion.accept(items, nil, 7), nil)
    equal(Completion.accept(items, "zzz", 10), nil)
    equal(Completion.accept(items, "developer", 16), nil)
    equal(Completion.accept(items, "Developer", 16).text, "developer")
end)

test("completion accept keys edit the input or fall back", function()
    local h, handlers, calls, discovered, count = completion_host()
    local edits, falls = {}, 0
    h.ui.input_edit = function(opts) edits[#edits+1] = opts; return { version = opts.version + 1 } end
    Completion.attach(h, function() discovered(); return {"default","developer","devops"} end, 40)
    assert(handlers["i<Right>"] and not handlers["i<Tab>"])
    local function press(key, text, cursor, version, sid)
        handlers["i" .. key]({ key = key, fallback = function() falls = falls + 1; return true end,
            input = text and { text = text, cursor = cursor or #text, version = version or 1, session_id = sid or "s" } })
    end
    press("<Right>", "/agent deve", 11, 4)
    equal(#edits, 1); equal(falls, 0)
    equal(edits[1].start, 7); equal(edits[1].stop, 11); equal(edits[1].text, "developer")
    equal(edits[1].version, 4); equal(edits[1].session_id, "s"); equal(edits[1].strict, true)
    press("<Right>", "/agent devo", 11, 5)
    equal(#edits, 2); equal(edits[2].text, "devops"); equal(count(), 1)
    press("<Right>", "/agent dev", 10); equal(falls, 1)
    press("<Right>", "/agent ", 7); equal(falls, 2)
    press("<Right>", "/agent developer", 16); equal(falls, 3)
    press("<Right>", "/agent deve", 9); equal(falls, 4)
    press("<Right>", "hello", 5); equal(falls, 5)
    press("<Right>", nil); equal(falls, 6)
    equal(#edits, 2)
    h.ui.input_edit = function() return nil, "stale" end
    press("<Right>", "/agent deve", 11); equal(falls, 7)
    h.ui.input_edit = function() error("permission denied: 'input' not granted") end
    press("<Right>", "/agent deve", 11); equal(falls, 8)
    equal(#calls, 0)
end)

local Settings = require("maki_agents.settings")
local Shortcut = require("maki_agents.shortcut")
local SettingsPicker = require("maki_agents.settings_picker")

local function settings_json(map)
  map = map or {}
  return {
    decode = function(text)
      local value = map[text]
      if value == nil then return nil, "invalid JSON" end
      return value
    end,
    encode = function(value)
      if value.repeat_agent == false then return '{"repeat_agent":false}\n' end
      return "{}\n"
    end,
    schema_validator = function()
      return { validate = function(_, value)
        if type(value) ~= "table" then return { "root must be object" } end
        for key, item in pairs(value) do
          if key ~= "repeat_agent" then return { "unknown field" } end
          if type(item) ~= "boolean" then return { "repeat_agent must be boolean" } end
        end
      end }
    end,
  }
end

local function leader_host(opts)
  opts = opts or {}
  local h, files, directories, sessions, events = fake()
  h.env = { config_dir = function() return "/config" end }
  h.json = opts.json or settings_json({})
  h.log_msgs = {}
  h.log.warn = function(msg) h.log_msgs[#h.log_msgs + 1] = { "warn", msg } end
  h.log.error = function(msg) h.log_msgs[#h.log_msgs + 1] = { "error", msg } end
  h.mode_now = opts.mode or "n"
  h.fn = { mode = function() return h.mode_now end }
  return h, files, directories, sessions, events
end

local function press(keymap, mode, lhs, opts)
  opts = opts or {}
  local falls = 0
  local ev = {
    key = lhs,
    input = opts.input,
    fallback = function() falls = falls + 1; return true end,
  }
  local handler = keymap.handlers[mode .. "|" .. lhs]
  assert(handler, "missing binding for " .. mode .. "|" .. lhs)
  handler(ev)
  return falls
end

test("settings default enabled, read false, toggle independently", function()
  local h, files = leader_host()
  local value, err = Settings.load(h)
  equal(value.repeat_agent, true); equal(err, nil)
  -- agent-models.json is untouched by settings writes.
  files["/config/agent-models.json"] = '{"reviewer":{"model":"provider/x"}}'
  h.json = settings_json({ ['{"repeat_agent":false}'] = { repeat_agent = false } })
  files["/config/agent-settings.json"] = '{"repeat_agent":false}'
  value = assert(Settings.load(h))
  equal(value.repeat_agent, false)
  assert(Settings.save(h, false))
  assert(files["/config/agent-settings.json"]:find('"repeat_agent":false', 1, true))
  equal(files["/config/agent-models.json"], '{"reviewer":{"model":"provider/x"}}')
  assert(Settings.save(h, true))
  equal(files["/config/agent-settings.json"], "{}\n")
  equal(files["/config/agent-models.json"], '{"reviewer":{"model":"provider/x"}}')
end)

test("settings reject invalid files and unknown or non-boolean fields", function()
  local h, files = leader_host()
  files["/config/agent-settings.json"] = "bad"
  local value, err = Settings.load(h)
  equal(value.repeat_agent, true)
  assert(err:find("/config/agent-settings.json", 1, true))
  local cases = {
    { text = "{}", value = {}, valid = true, expected = true },
    { text = '{"repeat_agent":false}', value = { repeat_agent = false }, valid = true, expected = false },
    { text = '{"repeat_agent":true}', value = { repeat_agent = true }, valid = true, expected = true },
    { text = '{"repeat_agent":"no"}', value = { repeat_agent = "no" } },
    { text = '{"repeat_agent":0}', value = { repeat_agent = 0 } },
    { text = '{"leader":"<Space>"}', value = { leader = "<Space>" } },
    { text = '{"extra":true}', value = { extra = true } },
  }
  for _, case in ipairs(cases) do
    local json = settings_json({ [case.text] = case.value })
    local parsed = Settings.parse(case.text, json)
    if case.valid then
      equal(parsed.repeat_agent, case.expected)
    else
      equal(parsed, nil)
    end
  end
  equal(Settings.save(h, "yes"), nil)
  equal(Settings.save(h, nil), nil)
end)

test("shortcut binds one chord in both modes with any draft", function()
  local h, files = leader_host()
  local actions = 0
  local c = Shortcut.attach(h, function() actions = actions + 1 end, true)
  equal(c.enabled, true); equal(c.chord, "<C-n>"); equal(c.error, nil)
  assert(h.keymap.handlers["i|<C-n>"] and h.keymap.handlers["n|<C-n>"])
  equal(c.active, true)
  local falls = press(h.keymap, "i", "<C-n>", { input = { text = "working draft" } })
  equal(falls, 0); equal(actions, 1)
  assert(h.keymap.handlers["i|<C-n>"], "binding must persist after firing")
  -- Disable removes the binding and persists the choice.
  assert(c.set_enabled(false))
  equal(c.enabled, false); equal(c.active, false)
  equal(files["/config/agent-settings.json"], '{"repeat_agent":false}\n')
  equal(h.keymap.handlers["i|<C-n>"], nil)
  equal(h.keymap.handlers["n|<C-n>"], nil)
  -- Re-enable binds again and writes the default document.
  assert(c.set_enabled(true))
  equal(c.enabled, true); equal(c.active, true)
  equal(files["/config/agent-settings.json"], "{}\n")
  assert(h.keymap.handlers["i|<C-n>"] and h.keymap.handlers["n|<C-n>"])
  -- Attaching disabled creates no binding.
  local h2 = leader_host()
  local c2 = Shortcut.attach(h2, function() end, false)
  equal(c2.enabled, false)
  equal(h2.keymap.handlers["i|<C-n>"], nil)
end)

test("shortcut bind and save failures keep or restore safe state", function()
  -- Startup bind failure is recorded and does not raise.
  local h = leader_host()
  h.keymap.set = function() error("permission denied: 'session_read' not granted") end
  local logged = false
  h.log.error = function(msg)
    if msg:find("session_read", 1, true) then logged = true end
  end
  local c = Shortcut.attach(h, function() end, true)
  assert(c.error); assert(logged)
  equal(h.keymap.handlers["i|<C-n>"], nil)
  local lines = SettingsPicker.lines(SettingsPicker.begin(h, c), 80, 14,
    function(text, width) return text:sub(1, width) end)
  local text = rendered(lines)
  assert(text:find("Error:", 1, true))
  -- Failed save while enabling removes the new binding and leaves disabled.
  local h2, files2 = leader_host()
  local c2 = Shortcut.attach(h2, function() end, false)
  h2.fs.atomic_write = function() return nil, "disk error" end
  local ok, err = c2.set_enabled(true)
  equal(ok, nil); assert(err:find("disk error", 1, true))
  equal(c2.enabled, false)
  equal(h2.keymap.handlers["i|<C-n>"], nil)
  equal(files2["/config/agent-settings.json"], nil)
  -- Failed save while disabling keeps the old binding active.
  local h3, files3 = leader_host()
  local c3 = Shortcut.attach(h3, function() end, true)
  h3.fs.atomic_write = function() return nil, "disk error" end
  ok, err = c3.set_enabled(false)
  equal(ok, nil); assert(err:find("disk error", 1, true))
  equal(c3.enabled, true)
  assert(h3.keymap.handlers["i|<C-n>"] and h3.keymap.handlers["n|<C-n>"])
  equal(files3["/config/agent-settings.json"], nil)
  -- A thrown save is handled like a failed save: enabling rolls back the binding.
  local h4 = leader_host()
  local c4 = Shortcut.attach(h4, function() end, false)
  h4.fs.atomic_write = function() error("write exploded") end
  ok, err = c4.set_enabled(true)
  equal(ok, nil); assert(err:find("write exploded", 1, true))
  equal(c4.enabled, false)
  equal(h4.keymap.handlers["i|<C-n>"], nil)
  -- Disabling keeps the binding when the save throws.
  local h5 = leader_host()
  local c5 = Shortcut.attach(h5, function() end, true)
  h5.fs.atomic_write = function() error("write exploded") end
  ok, err = c5.set_enabled(false)
  equal(ok, nil); assert(err:find("write exploded", 1, true))
  equal(c5.enabled, true)
  assert(h5.keymap.handlers["i|<C-n>"] and h5.keymap.handlers["n|<C-n>"])
end)

test("shortcut conflict reports owner and leaves existing binding untouched", function()
  local h = leader_host()
  h.keymap.reservations["n|<C-n>"] = "other-plugin"
  local c = Shortcut.attach(h, function() end, true)
  assert(c.error and c.error:find("other-plugin", 1, true))
  equal(c.enabled, true); equal(c.active, false)
  equal(h.keymap.handlers["i|<C-n>"], nil)
  equal(h.keymap.handlers["n|<C-n>"], nil)
  local conflict_text = rendered(SettingsPicker.lines(
      SettingsPicker.begin(h, c), 80, 14,
      function(text, width) return text:sub(1, width) end))
  assert(conflict_text:find("Unavailable", 1, true))
  local logged = false
  for _, item in ipairs(h.log_msgs) do
    if item[1] == "error" and item[2]:find("other-plugin", 1, true) then logged = true end
  end
  assert(logged)
  -- Disabling with no installed binding still persists and clears the error.
  assert(c.set_enabled(false))
  equal(c.enabled, false); equal(c.error, nil)
  equal(h.keymap.reservations["n|<C-n>"], "other-plugin")
end)

test("settings picker shows organized rows, toggles and status area", function()
  local h, files = leader_host()
  local c = Shortcut.attach(h, function() end, true)
  local editor = SettingsPicker.begin(h, c)
  local function render(height)
    return rendered(SettingsPicker.lines(editor, 80, height or 14,
      function(text, width) return text:sub(1, width) end))
  end
  local text = render()
  assert(text:find("maki-agents settings", 1, true))
  assert(text:find("Agent shortcuts", 1, true))
  assert(text:find("Repeat agent shortcut", 1, true))
  assert(text:find("Enabled", 1, true))
  assert(text:find("focused session's agent", 1, true))
  assert(text:find("Key: Ctrl+n in normal and insert mode", 1, true))
  assert(text:find("\n\n", 1, true), "settings sections need blank line separation")
  -- Navigation is safe with one row.
  equal(SettingsPicker.event(h, editor, { type = "key", key = "<Down>" }), nil)
  equal(SettingsPicker.event(h, editor, { type = "key", key = "<Up>" }), nil)
  equal(editor.index, 1)
  -- Toggle off.
  equal(SettingsPicker.event(h, editor, { type = "key", key = "<CR>" }), nil)
  equal(c.enabled, false)
  assert(files["/config/agent-settings.json"]:find('"repeat_agent":false', 1, true))
  text = render()
  assert(text:find("Disabled", 1, true))
  assert(text:find("Saved: Repeat agent shortcut disabled.", 1, true))
  -- At the tight height of 10 the status block still fits.
  local tight = render(10)
  assert(tight:find("Saved: Repeat agent shortcut disabled.", 1, true))
  assert(tight:find("Disabled", 1, true))
  -- Status sits after a blank line and a divider, separate from settings.
  local saved_pos = text:find("Saved: Repeat agent shortcut disabled.", 1, true)
  local before = text:sub(1, saved_pos - 1)
  assert(before:find("\n\n", 1, true))
  -- Toggle back on.
  equal(SettingsPicker.event(h, editor, { type = "key", key = "<CR>" }), nil)
  equal(c.enabled, true)
  equal(files["/config/agent-settings.json"], "{}\n")
  assert(render():find("Saved: Repeat agent shortcut enabled.", 1, true))
  equal(SettingsPicker.event(h, editor, { type = "key", key = "<Esc>" }), "close")
end)

test("settings picker shows invalid file warning and bind errors distinctly", function()
  local h, files = leader_host()
  files["/config/agent-settings.json"] = "bad"
  local c = Shortcut.attach(h, function() end, true)
  local editor = SettingsPicker.begin(h, c)
  local function render()
    return rendered(SettingsPicker.lines(editor, 80, 14,
      function(text, width) return text:sub(1, width) end))
  end
  local text = render()
  assert(text:find("Warning:", 1, true))
  assert(text:find("agent-settings.json", 1, true))
  -- Explicit toggle replaces the invalid file and clears the warning.
  SettingsPicker.event(h, editor, { type = "key", key = "<CR>" })
  equal(c.enabled, false)
  assert(files["/config/agent-settings.json"]:find('"repeat_agent":false', 1, true))
  text = render()
  assert(not text:find("Warning:", 1, true))
  assert(text:find("Saved:", 1, true))
  -- Startup bind failure is an Error line, separate from the setting row.
  local h2 = leader_host()
  h2.keymap.set = function() error("permission denied") end
  local c2 = Shortcut.attach(h2, function() end, true)
  local e2 = SettingsPicker.begin(h2, c2)
  local t2 = rendered(SettingsPicker.lines(e2, 80, 14,
    function(text, width) return text:sub(1, width) end))
  assert(t2:find("Error:", 1, true))
  assert(t2:find("Shortcut unavailable", 1, true))
end)

test("picker S-Tab settings preserves query and selection", function()
  local host, info = picker_host({ "<S-Tab>", "<Esc>", "<CR>" })
  host.env = { config_dir = function() return "/config" end }
  host.fs = {
    joinpath = function(...) return table.concat({ ... }, "/") end,
    metadata = function() end,
  }
  host.json = settings_json({})
  host.keymap = fake_keymap()
  local c = Shortcut.attach(host, function() end, true)
  local selected
  local a = plain(); a.scope = "user"
  Picker.open(host, { a }, {}, {}, function(agent) selected = agent.name end, nil,
    { query = "rev", shortcut = c })
  equal(selected, "reviewer")
  local closed, rows, opts = info()
  equal(closed, true)
  -- Footer advertises the settings entry.
  local found = false
  for _, item in ipairs(opts.footer or {}) do
    if item[1] == "Shift+Tab" and item[2] == "settings" then found = true end
  end
  assert(found)
  equal(opts.footer[#opts.footer][1], "Esc")
  equal(opts.footer[#opts.footer][2], "close")
end)

test("picker S-Tab settings works with an empty catalogue", function()
  local host, info = picker_host({ "<S-Tab>", "<Esc>", "<Esc>" })
  host.env = { config_dir = function() return "/config" end }
  host.fs = {
    joinpath = function(...) return table.concat({ ... }, "/") end,
    metadata = function() end,
  }
  host.json = settings_json({})
  host.keymap = fake_keymap()
  local c = Shortcut.attach(host, function() end, true)
  Picker.open(host, {}, {}, {}, function() error("must not select") end, nil,
    { shortcut = c })
  local closed, rows, opts, configs = info()
  equal(closed, true)
  assert(#configs >= 2)
  equal(configs[1].title, "Settings")
  equal(configs[2].title, "Agents")
end)

test("picker Settings resize restores the resized picker height", function()
  local host, info = picker_host({
    "<S-Tab>", { type = "resize", width = 40, height = 10 }, "<Esc>", "<Esc>",
  })
  host.env = { config_dir = function() return "/config" end }
  host.fs = {
    joinpath = function(...) return table.concat({ ... }, "/") end,
    metadata = function() end,
  }
  host.json = settings_json({})
  host.keymap = fake_keymap()
  local c = Shortcut.attach(host, function() end, true)
  local a = plain(); a.scope = "user"
  Picker.open(host, { a }, {}, {}, function() error("must not select") end, nil,
    { shortcut = c })
  local closed, rows, opts, configs = info()
  equal(closed, true)
  equal(configs[1].title, "Settings")
  equal(configs[1].height, 14)
  equal(configs[2].title, "Agents")
  equal(configs[2].height, 8)
end)

local function setup_host(opts)
  opts = opts or {}
  local h, files, directories, sessions, events = fake()
  local commands, flashes, statuses, opens = {}, {}, {}, {}
  h.env = { config_dir = function() return opts.config or "/config" end }
  h.uv = { cwd = function() return "/product" end, os_homedir = function() return "/home/test" end }
  h.fs.root = function() return "/product" end
  h.fs.normalize = function(path) return path end
  h.yaml = { decode = decode }
  if opts.json then h.json = opts.json end
  h.mode_now = opts.mode or "i"
  h.fn = { mode = function() return h.mode_now end }
  h.api = {
    register_command = function(spec) commands[spec.name] = spec end,
    register_prompt_hint = function() end,
    create_autocmd = function() end,
  }
  h.ui = {
    status_segment = function(spec) if spec.session then statuses[spec.session] = spec end end,
    flash = function(msg) flashes[#flashes + 1] = msg end,
    input_decorate = function() return { version = 1 } end,
    display_width = function(text) return #text end,
    truncate_text = function(text, width) return { head = text:sub(1, width), tail = text:sub(width + 1) } end,
    terminal_size = function() return { cols = 160, rows = 50 } end,
    buf = function() return { set_lines = function() end } end,
    open_win = function(_, options)
      opens[#opens + 1] = options
      return { recv = function() return nil end, close = function() end, width = 80, height = 10 }
    end,
  }
  h.async = { spawn = function(fn) fn() end }
  return h, files, directories, sessions, events,
    { commands = commands, flashes = flashes, statuses = statuses, opens = opens }
end

local function with_maki(h, fn)
  _G.maki = h
  local ok, err = pcall(function()
    package.loaded["maki_agents"] = nil
    require("maki_agents").setup()
    fn()
  end)
  _G.maki = nil
  package.loaded["maki_agents"] = nil
  assert(ok, err)
end

local function session_with_status(statuses, text)
  for id, segment in pairs(statuses) do
    if segment.text == text then return id end
  end
end

test("repeat agent opens the agent of each focused session; native opens picker", function()
  local h, files, directories, sessions, events, f = setup_host()
  directories["/home/test/.agents/agents"] = { { "reviewer.md", "file" }, { "researcher.md", "file" } }
  files["/home/test/.agents/agents/reviewer.md"] = "R"
  files["/home/test/.agents/agents/researcher.md"] = "S"
  with_maki(h, function()
    f.commands["/agent"].handler({ fargs = { "reviewer" } })
    f.commands["/agent"].handler({ fargs = { "researcher" } })
    equal(#sessions, 2)
    local reviewer_sid, researcher_sid
    for id in pairs(f.statuses) do
      local record = State.load(h, id)
      if record and record.name == "reviewer" then reviewer_sid = id end
      if record and record.name == "researcher" then researcher_sid = id end
    end
    assert(reviewer_sid and researcher_sid)
    h.current_session = reviewer_sid
    press(h.keymap, "i", "<C-n>", { input = { text = "" } })
    equal(#sessions, 3); equal(sessions[3].title, "Agent: reviewer")
    h.current_session = researcher_sid
    press(h.keymap, "i", "<C-n>", { input = { text = "" } })
    equal(#sessions, 4); equal(sessions[4].title, "Agent: researcher")
    -- Native session has no snapshot: it opens the picker, creating no session.
    f.commands["/agent"].handler({ fargs = { "default" } })
    equal(#sessions, 5)
    local native_sid
    for id in pairs(f.statuses) do
      if not State.load(h, id) then native_sid = id end
    end
    assert(native_sid)
    h.current_session = native_sid
    press(h.keymap, "i", "<C-n>", { input = { text = "" } })
    equal(#sessions, 5)
    equal(#f.opens, 1)
    equal(f.opens[1].title, "Agents")
  end)
end)

test("agent-new command repeats focused agent even when shortcut is disabled", function()
  local h, files, directories, sessions, _, f = setup_host({
    json = settings_json({ ['{"repeat_agent":false}'] = { repeat_agent = false } }),
  })
  directories["/home/test/.agents/agents"] = { { "reviewer.md", "file" } }
  files["/home/test/.agents/agents/reviewer.md"] = "R"
  files["/config/agent-settings.json"] = '{"repeat_agent":false}'
  with_maki(h, function()
    assert(f.commands["/agent-new"])
    equal(h.keymap.handlers["i|<C-n>"], nil)
    f.commands["/agent"].handler({ fargs = { "reviewer" } })
    equal(#sessions, 1)
    local sid
    for id in pairs(f.statuses) do
      if State.load(h, id) then sid = id end
    end
    assert(sid)
    h.current_session = sid
    f.commands["/agent-new"].handler({ fargs = {} })
    equal(#sessions, 2)
    equal(sessions[2].title, "Agent: reviewer")
  end)
end)

test("repeat agent errors: removed partial name, corrupted snapshot, invalid preferences", function()
  local h, files, directories, sessions, events, f = setup_host()
  directories["/home/test/.agents/agents"] = {
    { "review.md", "file" }, { "reviewer.md", "file" }, { "researcher.md", "file" },
  }
  files["/home/test/.agents/agents/review.md"] = "REVIEW"
  files["/home/test/.agents/agents/reviewer.md"] = "REVIEWER"
  files["/home/test/.agents/agents/researcher.md"] = "RESEARCHER"
  with_maki(h, function()
    f.commands["/agent"].handler({ fargs = { "review" } })
    equal(#sessions, 1)
    local sid = session_with_status(f.statuses, "agent:review")
    assert(sid)
    -- Remove review; reviewer remains but must not match by partial name.
    files["/home/test/.agents/agents/review.md"] = nil
    directories["/home/test/.agents/agents"] = {
      { "reviewer.md", "file" }, { "researcher.md", "file" },
    }
    h.current_session = sid
    press(h.keymap, "i", "<C-n>", { input = { text = "" } })
    equal(#sessions, 1)
    assert(f.flashes[#f.flashes]:find("Unknown or invalid agent: review", 1, true))
    -- Corrupted snapshot.
    local state_path = "/state/" .. sid .. "/primary-agent-v1"
    files[state_path] = "broken"
    press(h.keymap, "i", "<C-n>", { input = { text = "" } })
    equal(#sessions, 1)
    assert(f.flashes[#f.flashes]:find("Invalid agent state", 1, true))
    files[state_path] = "review\nREVIEW"
    -- Invalid preferences.
    files["/config/agent-models.json"] = "bad"
    h.json = fake_json(function() return nil, "invalid JSON" end)
    press(h.keymap, "i", "<C-n>", { input = { text = "" } })
    equal(#sessions, 1)
    assert(f.flashes[#f.flashes]:find("Invalid agent model preferences", 1, true))
  end)
end)

test("setup startup invalid settings, disabled setting and bind failure keep /agent working", function()
  local h, files, directories, sessions, events, f = setup_host({
    json = settings_json({}),
  })
  directories["/home/test/.agents/agents"] = { { "reviewer.md", "file" } }
  files["/home/test/.agents/agents/reviewer.md"] = "R"
  files["/config/agent-settings.json"] = "bad"
  local warned = false
  h.log.warn = function(msg) if msg:find("agent-settings.json", 1, true) then warned = true end end
  with_maki(h, function()
    assert(warned)
    assert(h.keymap.handlers["i|<C-n>"])
    f.commands["/agent"].handler({ fargs = { "reviewer" } })
    equal(#sessions, 1)
  end)
  -- Disabled setting creates no shortcut; /agent still works.
  local h3, files3, directories3, sessions3, _, f3 = setup_host({
    json = settings_json({ ['{"repeat_agent":false}'] = { repeat_agent = false } }),
  })
  directories3["/home/test/.agents/agents"] = { { "reviewer.md", "file" } }
  files3["/home/test/.agents/agents/reviewer.md"] = "R"
  files3["/config/agent-settings.json"] = '{"repeat_agent":false}'
  with_maki(h3, function()
    equal(h3.keymap.handlers["i|<C-n>"], nil)
    equal(h3.keymap.handlers["n|<C-n>"], nil)
    f3.commands["/agent"].handler({ fargs = { "reviewer" } })
    equal(#sessions3, 1)
  end)
  -- A bind failure is logged; /agent still works.
  local h2, files2, directories2, sessions2, _, f2 = setup_host()
  directories2["/home/test/.agents/agents"] = { { "reviewer.md", "file" } }
  files2["/home/test/.agents/agents/reviewer.md"] = "R"
  local original_set = h2.keymap.set
  h2.keymap.set = function(mode, lhs, ...)
    if type(mode) == "table" or lhs == "<Space>" then
      error("permission denied: 'session_read' not granted")
    end
    return original_set(mode, lhs, ...)
  end
  local logged = false
  h2.log.error = function(msg) if msg:find("session_read", 1, true) then logged = true end end
  with_maki(h2, function()
    assert(logged)
    f2.commands["/agent"].handler({ fargs = { "reviewer" } })
    equal(#sessions2, 1)
  end)
end)

test("persona trim preserves UTF-8 and avoids quadratic whitespace scan", function()
    local agent = assert(Manifest.parse("  a\tb  \n  é  \n", "x.md", decode))
    equal(agent.body, "a\tb  \n  é")
    equal(Manifest.parse(string.rep(" \t\r\n", 10), "x.md", decode), nil)
    local function elapsed(size)
        local text = "a" .. string.rep(" ", size) .. "b"
        local best = math.huge
        for _ = 1, 2 do
            local start = os.clock()
            assert(Manifest.parse(text, "perf.md", decode))
            local duration = os.clock() - start
            if duration < best then best = duration end
        end
        return best
    end
    local small = elapsed(16000)
    local large = elapsed(32000)
    assert(large <= small * 3 + 0.01,
        string.format("trim scan grew superlinearly: %.6f -> %.6f", small, large))
end)

test("skills require a dense validated sequence up to 64", function()
    local function parse_skills(skills)
        return Manifest.parse("---\na: b\n---\nbody", "x.md", function()
            return { name = "reviewer", skills = skills }
        end)
    end
    assert(parse_skills({ [2] = "b", [3] = "c", [100] = "d" }) == nil)
    assert(parse_skills({ foo = "a" }) == nil)
    assert(parse_skills({ [0] = "a" }) == nil)
    assert(parse_skills({ [1.5] = "a" }) == nil)
    assert(parse_skills({ [1] = "a", [2] = "b", [3] = "c" }) ~= nil)
    local names = {}
    for i = 1, 64 do names[i] = "skill-" .. i end
    local valid = assert(parse_skills(names))
    equal(#valid.skills, 64)
    names[65] = "skill-65"
    assert(parse_skills(names) == nil)
    names[65] = nil
    names[2] = names[1]
    assert(parse_skills(names) == nil)
end)

test("setup validates directories as a dense array and rejects false", function()
    local h = setup_host()
    local original = _G.maki
    local ok, err = pcall(function()
        _G.maki = h
        package.loaded["maki_agents"] = nil
        local Module = require("maki_agents")
        for _, case in ipairs({
            { { directories = false }, "directories must be an array" },
            { { directories = { x = "/x" } }, "directories must be an array" },
            { { directories = { [2] = "/x" } }, "dense array" },
            { { directories = { [1] = "/x", [3] = "/y" } }, "dense array" },
            { { directories = { [1] = 3 } }, "invalid agent directory" },
        }) do
            local called, setup_err = pcall(Module.setup, case[1])
            equal(called, false)
            assert(tostring(setup_err):find(case[2], 1, true), tostring(setup_err))
        end
    end)
    _G.maki = original
    package.loaded["maki_agents"] = nil
    assert(ok, err)
end)

test("session snapshot validates names and distinguishes absence from corruption", function()
    local h, files = fake()
    local record, err = State.load(h, "s1")
    equal(record, nil); equal(err, nil)
    for _, name in ipairs({ "default", "a--b", "a-", "Upper" }) do
        files["/state/s1/primary-agent-v1"] = name .. "\nPrompt"
        local loaded, load_err = State.load(h, "s1")
        equal(loaded, nil); assert(load_err)
    end
    files["/state/s1/primary-agent-v1"] = "reviewer\nPrompt"
    local loaded = assert(State.load(h, "s1"))
    equal(loaded.name, "reviewer"); equal(loaded.prompt, "Prompt")
    files["/state/s1/primary-agent-v1"] = "reviewer\n"
    loaded = State.load(h, "s1"); equal(loaded, nil)
end)

test("failed activation remains marked on focus and repeat", function()
    local h, files, directories, sessions, _, f = setup_host()
    directories["/home/test/.agents/agents"] = { { "reviewer.md", "file" } }
    files["/home/test/.agents/agents/reviewer.md"] = "R"
    local focus
    local original_autocmd = h.api.create_autocmd
    h.api.create_autocmd = function(ev, spec)
        if ev == "SessionFocusChanged" then focus = spec.callback end
        return original_autocmd(ev, spec)
    end
    h.fs.atomic_write = function() return nil, "disk error" end
    with_maki(h, function()
        f.commands["/agent"].handler({ fargs = { "reviewer" } })
        equal(#sessions, 1)
        local failed_id = session_with_status(f.statuses, "agent:failed")
        assert(failed_id)
        f.statuses[failed_id] = nil
        focus({ data = { session_id = failed_id } })
        assert(f.statuses[failed_id]); equal(f.statuses[failed_id].text, "agent:failed")
        h.current_session = failed_id
        press(h.keymap, "i", "<C-n>", { input = { text = "" } })
        equal(#sessions, 1); equal(#f.opens, 0)
        assert(f.flashes[#f.flashes]:find("activation failed", 1, true))
    end)
end)

test("focus keeps an error indicator for a corrupt snapshot", function()
    local h, files, directories, _, _, f = setup_host()
    directories["/home/test/.agents/agents"] = { { "reviewer.md", "file" } }
    files["/home/test/.agents/agents/reviewer.md"] = "R"
    local focus
    local original_autocmd = h.api.create_autocmd
    h.api.create_autocmd = function(ev, spec)
        if ev == "SessionFocusChanged" then focus = spec.callback end
        return original_autocmd(ev, spec)
    end
    with_maki(h, function()
        f.commands["/agent"].handler({ fargs = { "reviewer" } })
        local sid = session_with_status(f.statuses, "agent:reviewer")
        assert(sid)
        files["/state/" .. sid .. "/primary-agent-v1"] = "broken"
        f.statuses[sid] = { text = "agent:failed" }
        focus({ data = { session_id = sid } })
        assert(f.statuses[sid]); equal(f.statuses[sid].text, "agent:failed")
        f.statuses[sid] = nil
        focus({ data = { session_id = sid } })
        assert(f.statuses[sid]); equal(f.statuses[sid].text, "agent:failed")
    end)
end)

test("model search keeps UTF-8 valid on paste, delete and byte limit", function()
    local h = { model = native_models() }
    local e = assert(ModelPicker.begin(h, plain()))
    ModelPicker.event(h, e, { type = "paste", text = "é" })
    equal(e.query, "é"); assert(utf8.len(e.query))
    ModelPicker.event(h, e, { type = "key", key = "<BS>" })
    equal(e.query, "")
    ModelPicker.event(h, e, { type = "paste", text = "東京" })
    ModelPicker.event(h, e, { type = "key", key = "<BS>" })
    equal(e.query, "東")
    ModelPicker.event(h, e, { type = "key", key = "<C-u>" })
    ModelPicker.event(h, e, { type = "paste", text = string.rep("é", 64) })
    equal(#e.query, 128); equal(e.query, string.rep("é", 64))
    assert(utf8.len(e.query) == 64)
    ModelPicker.event(h, e, { type = "paste", text = "x" })
    equal(#e.query, 128)
    ModelPicker.event(h, e, { type = "key", key = "<C-u>" })
    ModelPicker.event(h, e, { type = "paste", text = "a" .. string.rep("é", 64) })
    equal(e.query, "a" .. string.rep("é", 63)); equal(#e.query, 127)
    assert(utf8.len(e.query))
    ModelPicker.event(h, e, { type = "key", key = "<C-u>" })
    ModelPicker.event(h, e, { type = "paste", text = string.rep("東", 43) })
    equal(e.query, string.rep("東", 42)); equal(#e.query, 126)
    ModelPicker.event(h, e, { type = "key", key = "<BS>" })
    equal(e.query, string.rep("東", 41)); assert(utf8.len(e.query))
end)

local function cell_width(text)
    local width = 0
    for _, cp in utf8.codes(text) do
        width = width + ((cp >= 0x4E00 and cp <= 0x9FFF) and 2 or 1)
    end
    return width
end

local function cell_truncate(text, max_width)
    local width, cut = 0, 0
    for pos, cp in utf8.codes(text) do
        local glyph = (cp >= 0x4E00 and cp <= 0x9FFF) and 2 or 1
        if width + glyph > max_width then break end
        width = width + glyph
        cut = pos + #utf8.char(cp) - 1
    end
    return { head = text:sub(1, cut), tail = text:sub(cut + 1) }
end

local function cell_fit(text, width)
    if cell_width(text) <= width then return text end
    if width <= 1 then return cell_truncate(text, width).head end
    return cell_truncate(text, width - 1).head .. "…"
end

test("settings rows align and keep values visible by display width", function()
    local h = leader_host()
    local c = Shortcut.attach(h, function() end, true)
    local editor = SettingsPicker.begin(h, c)
    local ui = { display_width = cell_width, truncate_text = cell_truncate }
    local function row_at(width)
        local lines = SettingsPicker.lines(editor, width, 14,
            function(text, w) return cell_fit(text, w) end, ui)
        for _, row in ipairs(lines) do
            local text = row[1] and row[1][1] or ""
            if text:find("Repeat agent shortcut", 1, true) or text:find("Enabled", 1, true) then
                return text
            end
        end
    end
    local wide = row_at(80)
    assert(wide); equal(cell_width(wide), 80)
    assert(wide:find("Enabled", 1, true))
    for _, width in ipairs({ 20, 12, 8, 7 }) do
        local line = row_at(width)
        assert(line, "row missing at width " .. width)
        assert(cell_width(line) <= width, "row too wide at " .. width)
        assert(line:find("Enabled", 1, true), "value hidden at " .. width .. ": " .. line)
    end
end)

test("completion.parse rejects missing text without throwing", function()
    equal(Completion.parse(nil, nil), nil)
    equal(Completion.parse(nil, 0), nil)
    equal(Completion.parse("/agent d", nil), "d")
end)

test("completion Right falls back once on missing input, throws and discovery errors", function()
    local h, handlers, _, _, _, set_mode = completion_host()
    set_mode("i")
    Completion.attach(h, function() return { "default", "developer" } end, 40)
    local falls = 0
    local function event(input)
        handlers["i<Right>"]({
            key = "<Right>",
            fallback = function() falls = falls + 1 end,
            input = input,
        })
    end
    event({})
    equal(falls, 1)
    event({ text = "/agent deve", cursor = 11, version = 1 })
    equal(falls, 2)
    local attempts = 0
    handlers["i<Right>"]({
        key = "<Right>",
        fallback = function() attempts = attempts + 1; error("native failed") end,
        input = { text = "/agent deve", cursor = 11, version = 1, session_id = "s" },
    })
    equal(attempts, 1)

    local h2, handlers2, _, _, _, set_mode2 = completion_host()
    set_mode2("i")
    Completion.attach(h2, function() error("discovery failed") end, 40)
    local falls2 = 0
    handlers2["i<Right>"]({
        key = "<Right>",
        fallback = function() falls2 = falls2 + 1 end,
        input = { text = "/agent deve", cursor = 11, version = 1, session_id = "s" },
    })
    equal(falls2, 1)
    local warned = false
    for _, message in ipairs(h2.log_msgs) do
        if message:find("could not discover", 1, true) then warned = true end
    end
    assert(warned)

    local h3, handlers3, _, _, _, set_mode3 = completion_host()
    set_mode3("i")
    local edits = {}
    h3.ui.input_edit = function(opts) edits[#edits + 1] = opts; return { version = opts.version + 1 } end
    Completion.attach(h3, function() return { "developer" } end, 40)
    handlers3["i<Right>"]({
        key = "<Right>",
        fallback = function() error("must not fall back") end,
        input = { text = "/agent deve", version = 1, session_id = "s" },
    })
    equal(#edits, 1); equal(edits[1].text, "developer")
end)

test("completion caches items per session and invalidates on mode leave", function()
    local h, handlers, calls, discovered, count, set_mode = completion_host()
    h.ui.input_decorate = function(opts)
        calls[#calls + 1] = opts
        return { version = opts.version }
    end
    Completion.attach(h, function()
        discovered()
        if count() == 2 then return { "default", "researcher" } end
        return { "default", "developer" }
    end, 40)
    set_mode("i")
    handlers.ModeChanged({ data = { old_mode = "n", new_mode = "i" } })
    handlers.InputChanged({ data = { text = "/agent de", cursor = 9, version = 1, session_id = "s" } })
    equal(count(), 1)
    handlers.InputChanged({ data = { text = "/agent dev", cursor = 10, version = 2, session_id = "s" } })
    equal(count(), 1)
    -- A second session gets its own candidates rather than sharing the cache.
    handlers.InputChanged({ data = { text = "/agent re", cursor = 9, version = 1, session_id = "t" } })
    equal(count(), 2)
    assert(calls[#calls].marks[1].virt_text[1][1]:find("searcher", 1, true))
    set_mode("n")
    handlers.ModeChanged({ data = { old_mode = "i", new_mode = "n" } })
    set_mode("i")
    handlers.ModeChanged({ data = { old_mode = "n", new_mode = "i" } })
    handlers.InputChanged({ data = { text = "/agent de", cursor = 9, version = 3, session_id = "s" } })
    equal(count(), 3)
end)

test("matcher ranks 1000 agents in stable order", function()
    local items = {}
    for i = 1, 1000 do items[i] = { name = string.format("agent-%04d", i) } end
    local ranked = Matcher.rank(items, "AGENT-09")
    equal(#ranked, 100)
    for i, item in ipairs(ranked) do
        equal(item.name, string.format("agent-%04d", 899 + i))
    end
    local kind, matches, agent = Matcher.resolve(items, "agent-0500")
    equal(kind, "select"); equal(#matches, 1); equal(agent.name, "agent-0500")
    local all = Matcher.rank(items, "")
    equal(#all, 1000); equal(all[1].name, "agent-0001"); equal(all[1000].name, "agent-1000")
end)

test("Tab save failure flashes an error and stays in the picker", function()
    local h, info = picker_host({
        "<Down>", "<Tab>", { type = "paste", text = "provider/z" },
        "<CR>", "<CR>", "<Esc>",
    })
    h.model = native_models()
    h.flash = nil
    h.ui.flash = function(message) h.flash = message end
    local a = plain(); a.scope = "user"
    local selected = false
    Picker.open(h, { a }, {}, {}, function() selected = true end, function()
        return nil, "disk full"
    end)
    equal(selected, false)
    assert(h.flash and h.flash:find("Cannot save model preferences", 1, true))
    assert(h.flash:find("disk full", 1, true))
    local closed, rows, _, _, receives = info()
    equal(closed, true)
    equal(receives, 6) -- Esc still had to be received after the failed save
    assert(rendered(rows):find("Cannot save model preferences", 1, true))
end)

test("picker closes its window before selecting", function()
    local host, info = picker_host({ "<Down>", "<CR>" })
    local a = plain(); a.scope = "user"
    local closed_at_selection
    Picker.open(host, { a }, {}, {}, function()
        closed_at_selection = info()
    end)
    equal(closed_at_selection, true)
end)

test("blocked agent name stays blocked in later roots", function()
    local h, files, directories = fake()
    directories["/low"] = { { "reviewer.md", "file" } }
    files["/low/reviewer.md"] = " "
    directories["/high"] = { { "reviewer.md", "file" } }
    files["/high/reviewer.md"] = "Valid persona"
    local by_name, ordered, errors = Catalog.discover(h.fs, decode, {
        { path = "/low", scope = "user" },
        { path = "/high", scope = "project" },
    })
    equal(by_name.reviewer, nil); equal(#ordered, 0); equal(#errors, 1)
    assert(errors[1]:find("/low/reviewer.md", 1, true))

    local h2, files2, directories2 = fake()
    directories2["/low"] = { { "a.md", "file" }, { "b.md", "file" } }
    files2["/low/a.md"], files2["/low/b.md"] = "A", "B"
    directories2["/high"] = { { "c.md", "file" } }
    files2["/high/c.md"] = "C"
    by_name = Catalog.discover(h2.fs, decode, {
        { path = "/low", scope = "user" },
        { path = "/high", scope = "project" },
    })
    equal(by_name.reviewer, nil)
end)

test("persistence rejects unavailable JSON schema validation", function()
    local json = { decode = function() return {} end }
    equal(Preferences.parse("{}", json), nil)
    equal(Settings.parse("{}", json), nil)
    json.schema_validator = function() error("no schema") end
    equal(Preferences.parse("{}", json), nil)
    equal(Settings.parse("{}", json), nil)
end)

test("shortcut disable does not confirm success when unbinding fails", function()
    local h, files = leader_host()
    local c = Shortcut.attach(h, function() end, true)
    local original_del = h.keymap.del
    h.keymap.del = function() error("remove exploded") end
    local ok, err = c.set_enabled(false)
    equal(ok, nil)
    assert(err:find("cannot remove key binding", 1, true))
    assert(err:find("remains active until reload", 1, true))
    equal(c.enabled, true); equal(c.active, true)
    equal(c.error, err)
    assert(h.keymap.handlers["i|<C-n>"] and h.keymap.handlers["n|<C-n>"])
    equal(files["/config/agent-settings.json"], '{"repeat_agent":false}\n')
    h.keymap.del = original_del
    assert(c.set_enabled(false))
    equal(c.enabled, false); equal(c.active, false); equal(c.error, nil)
    equal(h.keymap.handlers["i|<C-n>"], nil)
    equal(h.keymap.handlers["n|<C-n>"], nil)
end)

test("shortcut exposes rollback failure when enabling cannot be saved", function()
    local h = leader_host()
    local c = Shortcut.attach(h, function() end, false)
    h.fs.atomic_write = function() return nil, "disk error" end
    h.keymap.del = function() error("rollback exploded") end
    local ok, err = c.set_enabled(true)
    equal(ok, nil)
    assert(err:find("disk error", 1, true))
    assert(err:find("cannot remove key binding", 1, true))
    assert(err:find("remains active until reload", 1, true))
    equal(c.enabled, false)
    equal(c.active, true)
    equal(c.error, err)
    assert(h.keymap.handlers["i|<C-n>"] and h.keymap.handlers["n|<C-n>"])
    local settings_text = rendered(SettingsPicker.lines(
        SettingsPicker.begin(h, c), 80, 14,
        function(text, width) return text:sub(1, width) end))
    assert(settings_text:find("Active (not saved)", 1, true))
end)

test("manifest rejects oversized text, invalid yaml and scalar fields", function()
    equal(Manifest.parse(nil, "x.md", decode), nil)
    equal(Manifest.parse(string.rep("a", 65537), "x.md", decode), nil)
    equal(Manifest.parse("---\nname: x\n---\nbody", "x.md", function() return nil, "bad yaml" end), nil)
    equal(Manifest.parse("---\nname: x\n---\nbody", "x.md", function() return "text" end), nil)
    for _, key in ipairs({ "description", "model", "thinking" }) do
        local value = { name = "reviewer" }
        value[key] = ""
        equal(Manifest.parse("---\na: b\n---\nbody", "x.md", function() return value end), nil)
        value[key] = "a\nb"
        equal(Manifest.parse("---\na: b\n---\nbody", "x.md", function() return value end), nil)
    end
end)

test("preferences validate, update and load reject bad input and non-regular files", function()
    local h, files, directories = fake()
    h.env = { config_dir = function() return "/config" end }
    local invalid, invalid_err = Preferences.validate({ reviewer = { tools = {} } })
    equal(invalid, nil); equal(invalid_err, "unsupported agent preference field")
    local raw = fake_json(function() return {} end, function() return "encoded" end)
    local oversized, size_err = Preferences.parse(string.rep("x", 65537), raw)
    equal(oversized, nil); equal(size_err, "preferences must be a text file of at most 64 KiB")
    directories["/config/agent-models.json"] = {}
    local missing, file_err = Preferences.load(h)
    equal(missing, nil); assert(file_err:find("expected a regular file of at most 64 KiB", 1, true))
    directories["/config/agent-models.json"] = nil
    files["/config/agent-models.json"] = string.rep("x", 65537)
    missing, file_err = Preferences.load(h)
    equal(missing, nil); assert(file_err:find("expected a regular file", 1, true))
    files["/config/agent-models.json"] = nil
    local bad_name, bad_name_err = Preferences.update(h, "bad/name", { model = "provider/x" })
    equal(bad_name, nil); equal(bad_name_err, "invalid agent profile")
    local bad_profile, bad_profile_err = Preferences.update(h, "reviewer", "model")
    equal(bad_profile, nil); equal(bad_profile_err, "invalid agent profile")
    local encode_fail_host = {
        env = h.env, fs = h.fs,
        json = fake_json(function() return {} end, function() return nil, "encode failed" end),
    }
    local failed, encode_err = Preferences.update(encode_fail_host, "reviewer", { model = "provider/x" })
    equal(failed, nil); equal(encode_err, "encode failed")
    local huge_host = {
        env = h.env, fs = h.fs,
        json = fake_json(function() return {} end, function() return string.rep("x", 65537) end),
    }
    local too_big, too_big_err = Preferences.update(huge_host, "reviewer", { model = "provider/x" })
    equal(too_big, nil); equal(too_big_err, "preferences exceed size limit")
end)

test("settings validate manual boolean, load and save failures", function()
    local h, files, directories = leader_host()
    local permissive = settings_json({ ['{"repeat_agent":"yes"}'] = { repeat_agent = "yes" } })
    permissive.schema_validator = function() return { validate = function() end } end
    local parsed, parse_err = Settings.parse('{"repeat_agent":"yes"}', permissive)
    equal(parsed, nil); equal(parse_err, "repeat_agent must be a boolean")
    directories["/config/agent-settings.json"] = {}
    local fallback, load_err = Settings.load(h)
    equal(fallback.repeat_agent, true)
    assert(load_err:find("expected a regular file of at most 64 KiB", 1, true))
    directories["/config/agent-settings.json"] = nil
    files["/config/agent-settings.json"] = string.rep("x", 65537)
    fallback, load_err = Settings.load(h)
    equal(fallback.repeat_agent, true); assert(load_err:find("expected a regular file", 1, true))
    files["/config/agent-settings.json"] = nil
    local encode_fail_host = leader_host()
    encode_fail_host.json.encode = function() return nil, "encode failed" end
    local saved, save_err = Settings.save(encode_fail_host, false)
    equal(saved, nil); equal(save_err, "encode failed")
    local huge_host = leader_host()
    huge_host.json.encode = function() return string.rep("x", 65537) end
    saved, save_err = Settings.save(huge_host, false)
    equal(saved, nil); equal(save_err, "settings exceed size limit")
end)

test("session hint reports unreadable snapshot", function()
    local h, files = fake()
    local id = assert(Session.start(h, plain()))
    files["/state/" .. id .. "/primary-agent-v1"] = "broken"
    local logged
    h.log.error = function(msg) logged = msg end
    local hint = Session.hint(h, { session_id = id })
    assert(hint:find("could not be read", 1, true))
    assert(logged and logged:find("maki-agents: ", 1, true))
end)

test("state snapshot rejects non-regular and oversized payloads", function()
    local h, files, directories = fake()
    directories["/state/s1/primary-agent-v1"] = {}
    local record, err = State.load(h, "s1")
    equal(record, nil); assert(err:find("invalid agent session snapshot file", 1, true))
    directories["/state/s1/primary-agent-v1"] = nil
    files["/state/s1/primary-agent-v1"] = "x"
    h.fs.read = function() return string.rep("a", 131073) end
    record, err = State.load(h, "s1")
    equal(record, nil); equal(err, "invalid agent session snapshot")
end)

test("model editor handles single keys, ignores control keys and navigates up", function()
    local h = { model = native_models() }
    local e = assert(ModelPicker.begin(h, plain()))
    ModelPicker.event(h, e, { type = "key", key = "p" })
    equal(e.query, "p")
    ModelPicker.event(h, e, { type = "key", key = "\1" })
    equal(e.query, "p")
    ModelPicker.event(h, e, { type = "key", key = "<Down>" })
    equal(e.index, 2)
    ModelPicker.event(h, e, { type = "key", key = "<Up>" })
    equal(e.index, 1)
end)

test("shortcut logs action failures and enable bind or save failures", function()
    local h = leader_host()
    local errors = {}
    h.log.error = function(msg) errors[#errors + 1] = msg end
    Shortcut.attach(h, function() error("repeat boom") end, true)
    local falls = press(h.keymap, "i", "<C-n>", { input = { text = "" } })
    equal(falls, 0)
    assert(#errors == 1 and errors[1]:find("repeat agent failed", 1, true)
        and errors[1]:find("repeat boom", 1, true))
    local h2 = leader_host()
    local errors2 = {}
    h2.log.error = function(msg) errors2[#errors2 + 1] = msg end
    local c2 = Shortcut.attach(h2, function() end, false)
    h2.keymap.set = function() error("conflict") end
    local ok, err = c2.set_enabled(true)
    equal(ok, nil)
    assert(err:find("Cannot bind <C-n>", 1, true) and err:find("conflict", 1, true))
    equal(c2.error, err); equal(c2.enabled, false); equal(c2.active, false)
    assert(#errors2 == 1 and errors2[1]:find("Cannot bind <C-n>", 1, true))
    equal(h2.keymap.handlers["i|<C-n>"], nil)
    local h3 = leader_host()
    local c3 = Shortcut.attach(h3, function() end, true)
    h3.fs.atomic_write = function() return nil, "disk error" end
    ok, err = c3.set_enabled(true)
    equal(ok, nil)
    assert(err:find("Cannot save settings: disk error", 1, true))
    assert(err:find("binding remains active until reload", 1, true))
    equal(c3.enabled, true); equal(c3.active, true); equal(c3.error, err)
    assert(h3.keymap.handlers["i|<C-n>"] and h3.keymap.handlers["n|<C-n>"])
end)

test("settings picker Home End, toggle failure and compact detail layouts", function()
    local h = leader_host()
    local c = Shortcut.attach(h, function() end, true)
    local editor = SettingsPicker.begin(h, c)
    SettingsPicker.event(h, editor, { type = "key", key = "<CR>" })
    assert(editor.notice)
    SettingsPicker.event(h, editor, { type = "key", key = "<Home>" })
    equal(editor.index, 1); equal(editor.notice, nil)
    SettingsPicker.event(h, editor, { type = "key", key = "<CR>" })
    assert(editor.notice)
    SettingsPicker.event(h, editor, { type = "key", key = "<End>" })
    equal(editor.index, 1); equal(editor.notice, nil)
    c.set_enabled = function() return nil, "disk full" end
    SettingsPicker.event(h, editor, { type = "key", key = "<CR>" })
    equal(editor.notice.kind, "Error"); equal(editor.notice.text, "disk full")
    local error_text = rendered(SettingsPicker.lines(editor, 80, 14,
        function(text, width) return text:sub(1, width) end))
    assert(error_text:find("Error: disk full", 1, true))

    local h2 = leader_host()
    local c2 = Shortcut.attach(h2, function() end, true)
    local e2 = SettingsPicker.begin(h2, c2)
    local function render_height(height)
        return rendered(SettingsPicker.lines(e2, 80, height,
            function(text, width) return text:sub(1, width) end))
    end
    local six = render_height(6)
    assert(six:find("Start a new conversation", 1, true))
    assert(six:find("Key: Ctrl+n", 1, true))
    local five = render_height(5)
    assert(five:find("Start a new conversation", 1, true))
    assert(not five:find("Key: Ctrl+n", 1, true))
end)

test("picker reports missing interactive window and one-line empty catalogue", function()
    local host = picker_host({ "<Esc>" })
    host.ui.open_win = function() return nil end
    local flashed
    host.ui.flash = function(msg) flashed = msg end
    Picker.open(host, {}, {}, {}, function() error("must not select") end)
    assert(flashed and flashed:find("requires an interactive Maki window", 1, true))

    local tiny, info = picker_host({ "<Esc>" }, { cols = 20, rows = 2 })
    Picker.open(tiny, {}, {}, {}, function() error("must not select") end)
    local closed = info()
    equal(closed, true)
    local _, rows = info()
    equal(#rows, 1)
    assert(rendered(rows):find("default", 1, true))
end)

test("picker wraps wide glyphs at one column and navigates up", function()
    local host, info = picker_host({ "<End>", "<Esc>" }, { cols = 6, rows = 10 })
    host.ui.truncate_text = cell_truncate
    host.ui.display_width = cell_width
    Picker.open(host, {}, {}, {
        { scope = "user", path = "/東/agents", status = "scanned" },
    }, function() error("must not select") end)
    local closed, rows = info()
    equal(closed, true)
    assert(rendered(rows):find("東", 1, true))

    local up_host = picker_host({ "<Down>", "<Up>", "<C-p>", "<CR>" })
    local a = plain(); a.scope = "user"
    local selected
    Picker.open(up_host, { a }, {}, {}, function(agent) selected = agent.name end)
    equal(selected, "default")
end)

test("picker flashes configure and async failures", function()
    local host = picker_host({ "<Down>", "<Tab>", "<Esc>" })
    local flashed
    host.ui.flash = function(msg) flashed = msg end
    local a = plain(); a.scope = "user"
    Picker.open(host, { a }, {}, {}, function() error("must not select") end,
        function() return true end)
    assert(flashed and flashed:find("Cannot configure model", 1, true))
    assert(flashed:find("unavailable", 1, true))

    local broken, info = picker_host({ "<Esc>" })
    local flash2, logged
    broken.ui.flash = function(msg) flash2 = msg end
    broken.log.error = function(err) logged = err end
    broken.ui.display_width = function() error("draw boom") end
    Picker.open(broken, { a }, {}, {}, function() error("must not select") end)
    equal(info(), true)
    assert(flash2 and flash2:find("Agent picker failed; see Maki log", 1, true))
    assert(logged and logged:find("draw boom", 1, true))
end)

test("plugin entrypoint installs commands through Maki global", function()
    local h, files, directories, sessions, events, f = setup_host()
    local ok, err = pcall(function()
        _G.maki = h
        package.loaded["maki_agents"] = nil
        local chunk = assert(loadfile("plugin/maki-agents.lua"))
        chunk()
        assert(f.commands["/agent"] and f.commands["/agent-new"])
        assert(h.keymap.handlers["i|<C-n>"] and h.keymap.handlers["n|<C-n>"])
    end)
    _G.maki = nil
    package.loaded["maki_agents"] = nil
    assert(ok, err)
end)

test("plugin completion suggests discovered agents", function()
    local h, files, directories = setup_host()
    directories["/home/test/.agents/agents"] = { { "reviewer.md", "file" } }
    files["/home/test/.agents/agents/reviewer.md"] = "R"
    local autocmds, decorated = {}, nil
    local original = h.api.create_autocmd
    h.api.create_autocmd = function(ev, spec)
        autocmds[ev] = spec.callback
        return original(ev, spec)
    end
    h.ui.input_decorate = function(opts) decorated = opts; return { version = opts.version } end
    with_maki(h, function()
        assert(autocmds.InputChanged)
        autocmds.InputChanged({ data = {
            text = "/agent rev", cursor = 10, version = 1, session_id = "s",
        } })
        assert(decorated and #decorated.marks > 0)
        assert(decorated.marks[1].virt_text[1][1]:find("iewer", 1, true))
    end)
end)

test("agent-new without a focused session flashes", function()
    local h, files, directories, sessions, events, f = setup_host()
    with_maki(h, function()
        f.commands["/agent-new"].handler({ fargs = {} })
        equal(#sessions, 0)
        assert(f.flashes[#f.flashes]:find("No focused session", 1, true))
    end)
end)

test("registered picker configures model preferences and reports save failures", function()
    local function configured_host(fail_write)
        local h, files, directories, sessions, _, f = setup_host()
        directories["/home/test/.agents/agents"] = { { "reviewer.md", "file" } }
        files["/home/test/.agents/agents/reviewer.md"] = "R"
        local stored = {}
        h.json = fake_json(function(text)
            if text == "encoded" then return stored end
            return nil, "invalid preferences JSON"
        end, function(value)
            stored = value
            return "encoded"
        end)
        if fail_write then
            h.fs.atomic_write = function() return nil, "disk error" end
        end
        local keys = {
            "<Down>", "<Tab>", { type = "paste", text = "provider/z" }, "<CR>", "<CR>", "<Esc>",
        }
        local index, closed, rows = 0, false, {}
        h.ui.buf = function()
            return { set_lines = function(_, lines) rows = lines end }
        end
        h.ui.open_win = function(_, options)
            return {
                width = math.max(1, options.width - 2),
                height = math.max(1, options.height - 2),
                recv = function()
                    index = index + 1
                    local item = keys[index]
                    if type(item) == "table" then return item end
                    if item then return { type = "key", key = item } end
                end,
                close = function() closed = true end,
            }
        end
        h.model = native_models()
        return h, files, sessions, f, function() return closed, rows, stored end
    end

    local h, files, sessions, f, inspect = configured_host(false)
    with_maki(h, function()
        f.commands["/agent"].handler({ fargs = {} })
        local closed, rows, stored = inspect()
        equal(closed, true); equal(#sessions, 0)
        equal(stored.reviewer.model, "provider/z"); equal(stored.reviewer.thinking, "inherit")
        equal(files["/config/agent-models.json"], "encoded")
        assert(f.flashes[#f.flashes]:find("Model preferences saved", 1, true))
        assert(rendered(rows):find("provider/z", 1, true))
    end)

    local h2, files2, sessions2, f2, inspect2 = configured_host(true)
    with_maki(h2, function()
        f2.commands["/agent"].handler({ fargs = {} })
        local closed, rows, stored = inspect2()
        equal(closed, true); equal(#sessions2, 0)
        equal(files2["/config/agent-models.json"], nil)
        assert(f2.flashes[#f2.flashes]:find("Cannot save model preferences", 1, true))
        assert(f2.flashes[#f2.flashes]:find("disk error", 1, true))
        assert(rendered(rows):find("Cannot save model preferences", 1, true))
    end)
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
