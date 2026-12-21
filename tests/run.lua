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
        keymap = { set = function() end },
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
local function picker_host(keys, terminal, on_open)
    local closed, rows, options = false, {}, nil
    local i = 0
    local win = {
        recv = function()
            i = i + 1
            local item = keys[i]
            if type(item) == "table" then return item end
            if item then return {type="key", key=item} end
        end,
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
    return host, function() return closed, rows, options end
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
    local keys = {}
    h.keymap = { set=function(mode, lhs) keys[#keys+1] = mode .. lhs end }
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
        equal(table.concat(keys, ","), "i<Right>")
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

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
