-- SPDX-License-Identifier: MIT
local M = {}

-- Literal case-insensitive substring, ranked exact prefix before substring.
-- Ties keep catalogue order (default first, alphabetical).
function M.rank(items, query)
    local needle = query:lower()
    local prefix, rest = {}, {}
    for _, item in ipairs(items) do
        local name = item.name:lower()
        local pos = needle == "" and 1 or name:find(needle, 1, true)
        if pos then
            if pos == 1 then prefix[#prefix + 1] = item else rest[#rest + 1] = item end
        end
    end
    for _, item in ipairs(rest) do prefix[#prefix + 1] = item end
    return prefix
end

function M.resolve(items, query)
    if query == "" then return "picker", M.rank(items, "") end
    local needle = query:lower()
    local matches = M.rank(items, query)
    for _, item in ipairs(matches) do
        if item.name:lower() == needle then return "select", matches, item end
    end
    if #matches == 1 then return "select", matches, matches[1] end
    if #matches == 0 then return "none", matches end
    return "picker", matches
end

return M
