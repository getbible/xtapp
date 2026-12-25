-- XTApp sends device directions as semantic keys, independent of rotation.
-- Translate at the input boundary so menus, grids and the reader stay in sync.
local N = require("navigation")
local T = require("domain.i18n").t
local Buttons = {}
local directions = {"up", "down", "left", "right"}
local arrows = {up="↑", down="↓", left="←", right="→"}
local defaults = {up="up", down="down", left="left", right="right"}

-- Accept only permutations. A damaged save must never turn a direction
-- into Back or OK, or leave a button-only reader without a way to move.
local function mapping(ctx)
    local profiles = ctx.state.buttonMap
    local model = ctx.device and ctx.device.model
    local map = type(profiles) == "table" and profiles[model]
    if type(map) ~= "table" then return defaults end
    local seen, keys = {}, ctx.input.keys
    for _, key in ipairs(directions) do
        local action = map[key]
        if not arrows[action] or seen[action] then return defaults end
        if not ctx.input.pointer and keys and keys[key] and not keys[action] then return defaults end
        seen[action] = true
    end
    return map
end

function Buttons.translate(ctx, event)
    if event.type ~= "key" or not arrows[event.key] or event.source then return event end
    local action = mapping(ctx)[event.key]
    if action == event.key then return event end
    local translated = {}
    for name, value in pairs(event) do translated[name] = value end
    translated.key = action
    return translated
end

-- The host preserves ctx.state on same-app upgrades. Save immediately so
-- losing power after a change doesn't discard it. Roll back a failed write.
local function save(ctx, map)
    local old = ctx.state.buttonMap
    local profiles = {}
    if type(old) == "table" then
        for model, saved in pairs(old) do profiles[model] = saved end
    end
    profiles[ctx.device.model] = map
    ctx.state.buttonMap = next(profiles) and profiles or nil
    if ctx:save_state() then return true end
    ctx.state.buttonMap = old
    N.error("Unable to save")
    return false
end

local function assign(ctx, key, action)
    local current = mapping(ctx)
    if current[key] == action then return N.back() end
    -- Exchange the two assignments in one write. On two-button touch
    -- models the unused directions remain available as page-turn actions.
    local updated, custom = {}, false
    for _, other in ipairs(directions) do
        local nextAction = current[other]
        if other == key then nextAction = action
        elseif nextAction == action then nextAction = current[key] end
        updated[other] = nextAction
        if nextAction ~= other then custom = true end
    end
    if save(ctx, custom and updated or nil) then N.back() end
end

local function motion(action)
    return T((action == "up" or action == "left") and "Previous" or "Next")
end

local function target(action)
    return T((action == "up" or action == "down") and "Select a verse" or "Page")
end

local function button(key)
    return T("Button") .. "  " .. arrows[key]
end

local function choose(ctx, key)
    local items, selected = {}, mapping(ctx)[key]
    local index = 1
    for _, action in ipairs(directions) do
        if ctx.input.pointer or ctx.input.keys[action] then
            items[#items+1] = {
                label=arrows[action] .. "   " .. motion(action),
                detail=target(action),
                run=function() assign(ctx, key, action) end
            }
            if selected == action then index = #items end
        end
    end
    N.menu(button(key), T("Reading controls"), items, index)
end

function Buttons.guide(ctx)
    local map, keys = mapping(ctx), ctx.input.keys
    local lines = {}
    for _, key in ipairs(directions) do
        if not keys or keys[key] then
            local action = map[key]
            lines[#lines+1] = arrows[key] .. "   " .. motion(action) .. "  •  " .. target(action)
        end
    end
    if not keys or keys.ok then
        lines[#lines+1] = "OK   " .. T("Study") .. "  •  " .. T("Bookmarks") .. "  •  " .. T("Notes")
    end
    lines[#lines+1] = T("Back") .. "   " .. T("Menu")
    return table.concat(lines, "\n")
end

function Buttons.open(ctx, help)
    local model = ctx.device and ctx.device.model
    local keys = ctx.input.keys
    if not model or not keys or not (keys.up or keys.down or keys.left or keys.right) then return help() end
    local page = N.menu(T("Reading controls"), model:upper():gsub("_", " "), {})
    local function refresh()
        local map, items = mapping(ctx), {}
        for _, key in ipairs(directions) do
            if ctx.input.keys[key] then
                local action = map[key]
                items[#items+1] = {
                    label=button(key),
                    detail=arrows[action] .. "   " .. motion(action) .. "  •  " .. target(action),
                    run=function() choose(ctx, key) end
                }
            end
        end
        if map ~= defaults then
            items[#items+1] = {label=T("Restore defaults"), run=function()
                if save(ctx, nil) then
                    refresh()
                    ctx:invalidate()
                end
            end}
        end
        items[#items+1] = {label=T("Help"), run=help}
        page.items = items
    end
    page.onReturn, page.onResume = refresh, refresh
    refresh()
end

return Buttons
