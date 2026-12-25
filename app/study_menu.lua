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

-- Keep the complete, deduplicated reference list available even when the
-- source has no verbatim match. For overlaps prefer the longer citation.
local function inline(text, refs)
    local spans = {}
    for _, ref in ipairs(refs) do
        local positions = ref.spans or {}
        for i=1,#positions-1,2 do
            local first, last = positions[i], positions[i+1]
            if math.type(first) == "integer" and math.type(last) == "integer"
                and first > 0 and last >= first and last <= #text then
                spans[#spans+1] = {first=first, last=last, ref=ref, order=#spans+1}
            end
        end
    end
    if #spans == 0 then return end
    table.sort(spans, function(a,b)
        if a.first == b.first and a.last == b.last then return a.order < b.order end
        if a.first == b.first then return a.last > b.last end
        return a.first < b.first
    end)
    local links = {}
    for _, span in ipairs(spans) do
        local prior = links[#links]
        if not prior or span.first > prior.last then
            links[#links+1] = span
        elseif span.first == prior.first and span.last == prior.last and span.ref ~= prior.ref then
            if not prior.ref.choices then prior.ref = {label=T("References"), choices={prior.ref}} end
            local items = prior.ref.choices
            if items[#items] ~= span.ref then items[#items+1] = span.ref end
        end
    end
    return links
end

local function comment(ctx, ref, module, preview, part)
    N.reading(module.name, function(cb)
        S.comment(ctx,module.id,ref.book,ref.ch,ref.v,ctx.state.offline,cb,part)
    end, function(text, cached, links)
        ctx.state.commentary = module.id
        if links and links.parts and not part then
            local items = {}
            for i=1,links.parts do
                items[i] = {label=tostring(i),run=function() comment(ctx,ref,module,preview,i) end}
            end
            return N.grid(subject(ref),T("Page") .. "  •  " .. links.parts,items,1,true)
        end
        local action, open
        if preview and links and #links > 0 then
            local function list(refs)
                local items = {}
                for i, link in ipairs(refs) do
                    items[i] = {label=link.label, run=function() preview(link) end}
                end
                N.menu(T("References"), subject(ref) .. "  •  " .. ref.tr:upper(), items)
            end
            action = {label=T("References") .. "  •  " .. #links, run=function() list(links) end}
            open = function(link)
                if link.choices then return list(link.choices) end
                preview(link)
            end
        end
        local title = subject(ref)
        if part then title = title .. "  •  " .. part .. "/" .. links.parts end
        local screen = N.text(title, subtitle(module, cached), text, action)
        if action then screen.links, screen.preview = inline(text, links), open end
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

-- Load the download UI only when needed. A leave event can interrupt a
-- transfer without a Back event, including between two favorite modules.
local downloads
local function openDownloads(ctx,modules,editing)
    downloads = require("commentary_menu")
    downloads.open(ctx,modules,editing)
end

function M.cancelDownloads()
    if downloads then downloads.cancel() end
end

function M.downloads(ctx)
    N.wait(T("Commentary"),function(cb)
        S.commentaries(ctx,ctx.state.offline,cb)
    end,function(modules)
        openDownloads(ctx,modules)
    end,S.cancel)
end

function M.comment(ctx, ref, preview)
    N.wait(T("Commentary"), function(cb)
        S.commentaries(ctx,ctx.state.offline,cb)
    end, function(modules)
        local Store = require("domain.commentary_store")
        local page = N.menu(T("Commentary"),subject(ref),{},3)
        local function populate()
            ctx.budget:extend()
            local favorites = ctx.state.favoriteCommentaries or {}
            local selected = ctx.state.commentary or "tsk"
            local items = {
                {label=T("Downloads"),run=function() openDownloads(ctx,modules) end},
                {label=T("Favorites"),run=function() openDownloads(ctx,modules,true) end}
            }
            local function rank(module)
                if favorites[module.id] then return 1 end
                return module.id == selected and 2 or 3
            end
            -- Preserve catalogue order inside each group.
            for group=1,3 do
                for _, module in ipairs(modules) do
                    if rank(module) == group then
                        local saved = Store.status(ctx,module.id)
                        local detail = module.language .. " • " .. module.id
                        if saved and saved.complete then detail = T("Available offline") .. " • " .. detail end
                        items[#items+1] = {label=(group == 1 and "★  " or "") .. module.name,
                            detail=detail,run=function() comment(ctx,ref,module,preview) end}
                    end
                end
            end
            page.items = items
        end
        page.onReturn = function()
            if page.index > 2 then return end
            if page.index == 2 then page.index = 3 end
            populate()
        end
        populate()
    end, S.cancel)
end

return M
