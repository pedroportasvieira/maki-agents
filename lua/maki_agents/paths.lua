-- SPDX-License-Identifier: MIT
local M = {}

-- Lower precedence first. Shared definitions are deliberately independent
-- of the harness. Maki-specific definitions can override them.
function M.roots(host, opts)
    opts = opts or {}
    local fs = host.fs
    local roots, seen = {}, {}

    local function add(path, scope, optional)
        local normalized = fs.normalize(path)
        -- Keep the highest precedence occurrence when directories coincide.
        if seen[normalized] then
            for i, root in ipairs(roots) do
                if root.path == normalized then
                    table.remove(roots, i)
                    break
                end
            end
        end
        seen[normalized] = true
        roots[#roots + 1] = {
            path = normalized, scope = scope, optional = optional,
        }
    end

    local home = host.uv.os_homedir()
    if home then add(fs.joinpath(home, ".agents", "agents"), "shared-global", true) end
    local config = host.env.config_dir()
    if config then add(fs.joinpath(config, "agents"), "user", true) end

    for _, path in ipairs(opts.directories or {}) do
        add(path, "configured", false)
    end

    -- Preserve the existing Git-root project boundary. Outside Git the
    -- current directory is the project, except for the user's home.
    if opts.project_agents ~= false then
        local cwd = host.uv.cwd()
        if cwd then
            local root = fs.normalize(fs.root(cwd, ".git") or cwd)
            if not home or root ~= fs.normalize(home) then
                add(fs.joinpath(root, ".agents", "agents"), "shared-project", true)
                add(fs.joinpath(root, ".maki", "agents"), "project", true)
            end
        end
    end

    return roots
end

-- Presentation only: preserve the original path for filesystem operations.
-- Match a complete home-directory component, never a similarly named sibling.
function M.display(path, home)
    if type(home) ~= "string" or home == "" then return path end
    local prefix = home:gsub("[/\\\\]+$", "")
    if prefix == "" then return path end
    if path == prefix or path == home then return "~" end
    if path:sub(1, #prefix) == prefix then
        local separator = path:sub(#prefix + 1, #prefix + 1)
        if separator == "/" or separator == "\\" then
            return "~" .. path:sub(#prefix + 1)
        end
    end
    return path
end

return M
