-- One list for browsing and assigning. Public and user-created topics share
-- the same coordinates. Their captions and text follow the current edition.
local N = require("navigation")
local T = require("domain.i18n").t
local Topics = require("domain.topics")
local B = require("domain.bookmarks")
local Personal = require("domain.personal")
local Bible = require("domain.bible")
local connected = require("domain.connection")
local Passages = require("bookmark_passages")
local M = {}

local function decorate(ctx, reader)
    Personal.decorate(reader)
    B.decorate(ctx,reader)
    ctx:invalidate()
end

-- Older records combined notes and stars by translation. Present a single
-- coordinate without rewriting anyone's notes or duplicating a shared star.
local function legacy(verse)
    local records, err = Personal.list()
    local entries,seen = {},{}
    for _,p in ipairs(records) do
        if p.marked and (not verse or (p.book==verse.book and p.ch==verse.ch and p.v==verse.v)) then
            local key = p.book.."/"..p.ch.."/"..p.v
            if not seen[key] then
                seen[key] = true
                entries[#entries+1] = {tonumber(p.book),p.ch,p.v}
            end
        end
    end
    if #entries > 0 then return {name=T("My bookmarks"),verses=entries,legacy=true} end
    return nil,err
end

function M.memberships(ctx,reader,verse)
    local names = B.names(ctx,Topics.current(ctx,reader.lang),verse)
    if legacy(verse) then table.insert(names,1,T("My bookmarks")) end
    if #names > 0 then return "★  " .. table.concat(names,"  •  ") end
end

local function change(ctx, reader, topic, p)
    local ok, err
    if topic.legacy then ok,err = Personal.unmark(ctx,p)
    else ok,err = B.toggle(ctx,topic,p) end
    if not ok then N.error(err); return false end
    decorate(ctx,reader)
    return true
end

-- Prefer names on the card. The Query API supplies edition-specific names
-- for missing chapters as each page arrives. Opening the list needs no HTTP.
local function bookNames(ctx,reader)
    local names = ctx.json:decode(ctx.package:read("book-names.json"))
    Bible.books(ctx,reader.tr,true,function(books)
        for _,book in ipairs(books or {}) do names[tonumber(book.id)] = book.name end
    end)
    names[tonumber(reader.book)] = reader.name
    return names
end

local function references(ctx,reader,jump,rows,topic)
    N.stopBackground()
    local names = bookNames(ctx,reader)
    local items = {}
    local page = N.menu(topic.name,reader.tr:upper() .. "  •  " .. #topic.verses,items)
    for i,v in ipairs(topic.verses) do
        local p = {book=tostring(v[1]),ch=v[2],v=v[3],name=names[v[1]] or "#"..v[1]}
        items[i] = {ref=p,label=p.name.." "..p.ch..":"..p.v,detail=T("Loading").."…",
            run=function() jump(p) end}
    end
    if #items>0 then Passages.new(ctx,reader,page) end
    -- Put verses first so OK on a button-only reader goes straight to the
    -- first passage. Management actions remain reachable on empty topics.
    if topic.personal then
        items[#items+1] = {label=T("Rename topic"),run=function()
            N.ask(T("Rename topic"),topic.name,128,function(name)
                local ok,err = B.rename(ctx,rows,topic,name)
                if not ok then return N.error(err) end
                page.title = name
                ctx:invalidate()
            end)
        end}
        items[#items+1] = {label=T("Delete topic"),run=function()
            N.confirm(T("Delete topic"),topic.name .. "  •  " .. #topic.verses,function()
                local ok,err = B.remove(ctx,topic)
                if not ok then return N.error(err) end
                decorate(ctx,reader)
                N.back()
            end)
        end}
    end
end

local function browse(ctx,reader,jump,source,verse,filter)
    local title = verse and (verse.name .. " " .. verse.ch .. ":" .. verse.v) or reader.tr:upper()
    local page = N.menu(verse and T("Bookmark verse") or T("Bookmarks"), "", {})
    -- Keep assignments in place when the first star is added or the last one is removed.
    if verse then page.detailLines = 1 end
    local function refresh(focus)
        if ctx.budget then ctx.budget:extend() end
        local rows,err = B.list(ctx,source)
        if not rows then
            page.onReturn = nil
            N.back()
            return N.error(err)
        end
        local old,warning = legacy(verse)
        if old then table.insert(rows,1,old) end
        local items = {}
        items[1] = {label=T("New topic"),run=function()
            N.ask(T("New topic"),"",128,function(name)
                local id,why = B.create(ctx,rows,name,verse)
                if not id then return N.error(why) end
                decorate(ctx,reader)
                filter = nil
                refresh(id)
            end)
        end}
        items[2] = {label=T("Search topics"),run=function()
            N.ask(T("Search"),filter or "",128,function(q)
                if filter then N.back() end
                browse(ctx,reader,jump,source,verse,q:lower())
            end)
        end}
        -- Keep assigned topics within reach. Do not reorder under the
        -- pointer as the reader selects more than one topic in succession.
        local other = {}
        for _,topic in ipairs(rows) do
            local words = topic.name .. " " .. (topic.english or "")
            if not filter or words:lower():find(filter,1,true) then
                local item = {id=topic.id}
                local function paint()
                    local selected = verse and (topic.legacy or B.contains(topic,verse))
                    local mark = verse and (selected and "★  " or "+  ") or ""
                    item.label = mark .. topic.name .. "  ·  " .. #topic.verses
                    item.detail = selected and T("Remove bookmark") or nil
                    return selected
                end
                item.run = function()
                    if not verse then return references(ctx,reader,jump,rows,topic) end
                    if change(ctx,reader,topic,verse) then
                        if topic.legacy then return refresh() end
                        paint()
                        page._details = nil
                    end
                end
                local selected = paint()
                local group = (selected or not verse and (topic.personal or topic.legacy)) and items or other
                group[#group+1] = item
            end
        end
        for _,item in ipairs(other) do items[#items+1] = item end
        local count = #items - 2
        if count == 0 and filter then items[3] = {label=T("No results")} end
        if focus then
            for i,item in ipairs(items) do if item.id == focus then page.index = i end end
        end
        page.items = items
        page.subtitle = title .. "  •  " .. T("Topics") .. "  " .. count
        if warning then items[#items+1] = {label=T("My bookmarks"),detail=T("Error"),run=function() N.error(warning) end} end
        ctx:invalidate()
    end
    page.onReturn = refresh
    refresh()
    return function(updated)
        local selected = page.items[page.index]
        source = updated
        refresh(selected and selected.id)
    end, page
end

function M.bookmarks(ctx,reader,jump,verse)
    N.stopBackground()
    local update,page = browse(ctx,reader,jump,Topics.current(ctx,reader.lang),verse)
    if ctx.state.offline or not connected(ctx) then return end
    -- Use the shared catalogue immediately. A failed revision check never
    -- blocks a reader from creating a topic or selecting a second one.
    local function stop()
        Topics.cancel()
        N.background,page.onHide = nil,nil
    end
    N.background,page.onHide = stop,stop
    Topics.get(ctx,reader.lang,false,function(rows,_,cached)
        if N.background ~= stop then return end
        N.background,page.onHide = nil,nil
        if rows and not cached then update(rows) end
    end)
end

function M.entry(ctx,reader,jump)
    local item = {label=T("Bookmark topics")}
    local function status() item.detail = Topics.cached(ctx) and T("Available offline") or T("Download") end
    status()
    item.run = function()
        local page = N.menu(item.label,reader.tr:upper(),{})
        local function refresh()
            status()
            local cached = Topics.cached(ctx)
            local items = {}
            if not ctx.state.offline and ctx.net then
                items[1] = {label=cached and T("Refresh") or T("Download"),run=function()
                    N.wait(item.label,function(done)
                        Topics.get(ctx,reader.lang,false,done,true)
                    end,function(rows)
                        status()
                        browse(ctx,reader,jump,rows)
                    end,Topics.cancel)
                end}
            end
            if cached then
                items[#items+1] = {label=T("Remove download"),detail=item.label,run=function()
                    N.confirm(T("Remove download"),item.label,function()
                        local ok,err = Topics.remove(ctx)
                        if not ok then return N.error(err) end
                        status()
                        N.back()
                    end)
                end}
            end
            page.items = items
            if #items == 0 then items[1] = {label=T("Unavailable offline")} end
        end
        page.onReturn = refresh
        refresh()
    end
    return item
end

return M
