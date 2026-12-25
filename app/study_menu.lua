local N = require("navigation")
local S = require("domain.study")
local T = require("domain.i18n").t
local M = {}

local function subtitle(module, cached)
    return module.name .. (cached and " • " .. T("Saved locally") or "")
end

local function chooseDictionary(ctx, term)
    local pref = term:upper():match("^([GH])%d+$") or "word"
    local defaults = {G="strongsgreek", H="strongshebrew", word="easton"}
    local selected = ctx.state[pref] or defaults[pref]
    N.wait(T("Dictionary"), function(cb)
        S.dictionaries(ctx, ctx.state.offline, cb)
    end, function(modules)
        local items = {}
        for _, module in ipairs(modules) do
            local item = {label=module.name, detail=module.language .. " • " .. module.id, run=function()
                N.wait(module.name, function(cb)
                    S.lookup(ctx, module.id, term, ctx.state.offline, cb)
                end, function(text, cached)
                    ctx.state[pref] = module.id
                    N.text(term, subtitle(module, cached), text)
                end, S.cancel)
            end}
            if module.id == selected then table.insert(items, 1, item)
            else items[#items+1] = item end
        end
        N.menu(T("Dictionary"), term, items)
    end, S.cancel)
end

function M.dictionary(ctx, verse)
    local items = {{label=T("Search"), detail=T("Word") .. " • G… / H…", run=function()
        N.ask(T("Dictionary"), "", 192, function(term) chooseDictionary(ctx, term) end)
    end}}
    -- Old offline chapters may still contain Strong's identifiers.
    for _, code in ipairs(verse.strongs or {}) do
        items[#items+1] = {label=code, run=function() chooseDictionary(ctx, code) end}
    end
    local used = {}
    for word in verse.text:gmatch("[^%s%p]+") do
        if not used[word:lower()] and #word <= 192 then
            used[word:lower()] = true
            items[#items+1] = {label=word, run=function() chooseDictionary(ctx, word) end}
        end
        if #items >= 150 then break end
    end
    N.menu(T("Dictionary"), T("Verse {verse}", {verse=verse.id}), items)
end

local function subject(ref)
    return ref.name .. " " .. ref.ch .. ":" .. ref.v
end

local function comment(ctx, ref, module, preview)
    N.wait(module.name, function(cb)
        S.comment(ctx, module.id, ref.book, ref.ch, ref.v, ctx.state.offline, cb)
    end, function(text, cached, links)
        ctx.state.commentary = module.id
        local action
        if preview and links and #links > 0 then
            action = {label=T("References") .. "  •  " .. #links, run=function()
                local items = {}
                for i, link in ipairs(links) do
                    items[i] = {label=link.label, run=function() preview(link) end}
                end
                N.menu(T("References"), subject(ref) .. "  •  " .. ref.tr:upper(), items)
            end}
        end
        N.text(subject(ref), subtitle(module, cached), text, action)
    end, S.cancel)
end

-- Favorite modules are accessible from the verse itself, even offline.
function M.shortcuts(ctx, ref, items, preview)
    local shortcuts = {}
    for id, name in pairs(ctx.state.favoriteCommentaries or {}) do
        shortcuts[#shortcuts+1] = {id=id, name=name}
    end
    table.sort(shortcuts, function(a,b) return a.name < b.name end)
    for _, module in ipairs(shortcuts) do
        items[#items+1] = {label="★  " .. module.name, run=function() comment(ctx, ref, module, preview) end}
    end
end

function M.comment(ctx, ref, preview)
    N.wait(T("Commentary"), function(cb)
        S.commentaries(ctx, ctx.state.offline, cb)
    end, function(modules)
        local favorites = ctx.state.favoriteCommentaries or {}
        local selected = ctx.state.commentary or "tsk"
        local page, populate
        local function manage()
            local items = {}
            for _, module in ipairs(modules) do
                local item = {}
                local function update()
                    local saved = favorites[module.id]
                    item.label = (saved and "★  " or "") .. module.name
                    item.detail = saved and T("Remove from favorites") or T("Add to favorites")
                end
                item.run = function()
                    if favorites[module.id] then favorites[module.id] = nil
                    else favorites[module.id] = module.name end
                    ctx.state.favoriteCommentaries = favorites
                    update()
                    populate()
                    ctx:invalidate()
                end
                update()
                items[#items+1] = item
            end
            N.menu(T("Favorites"), T("Commentary"), items)
        end
        populate = function()
            local items = {{label=T("Favorites"), run=manage}}
            local function rank(module)
                if favorites[module.id] then return 1 end
                return module.id == selected and 2 or 3
            end
            -- Preserve catalogue order inside each group.
            for group=1,3 do
                for _, module in ipairs(modules) do
                    if rank(module) == group then
                        items[#items+1] = {label=(group == 1 and "★  " or "") .. module.name,
                            detail=module.language .. " • " .. module.id,
                            run=function() comment(ctx, ref, module, preview) end}
                    end
                end
            end
            page.items = items
            page.index = #items > 1 and 2 or 1
        end
        page = N.menu(T("Commentary"), subject(ref), {})
        populate()
    end, S.cancel)
end

return M
