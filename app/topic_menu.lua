-- A single topic list for browsing and assigning. Only the local edits are
-- writable. A failed catalogue request must never lock the reader out.
local N = require("navigation")
local T = require("domain.i18n").t
local Topics = require("domain.topics")
local B = require("domain.bookmarks")
local Personal = require("domain.personal")
local Bible = require("domain.bible")
local connected = require("domain.connection")
local M = {}

local function decorate(ctx, reader)
    Personal.decorate(reader)
    B.decorate(ctx,reader)
    ctx:invalidate()
end

-- A reader upgrading with existing stars can still open and remove each
-- one in its original edition. Removing a star preserves any attached note.
local function legacy(verse)
    local records, err = Personal.list()
    local target = verse and Personal.find(verse)
    local entries = {}
    for _, p in ipairs(records) do
        if p.marked and (not verse or p == target) then entries[#entries+1] = p end
    end
    if #entries > 0 then return {name=T("My bookmarks"),verses=entries,legacy=true} end
    return nil,err
end

local function change(ctx, reader, topic, p)
    local ok, err
    if topic.legacy then
        local item = Personal.find(p)
        if item and item.marked then ok,err = Personal.save(ctx,p,false,item.note) end
    else
        ok,err = B.toggle(ctx,topic,p)
    end
    if not ok then N.error(err); return false end
    decorate(ctx,reader)
    return true
end

local function references(ctx, reader, preview, rows, topic)
    local function show(names)
        local page = N.menu(topic.name, "", {})
        local function refresh()
            if topic.legacy then
                topic = legacy()
                if not topic then return N.back() end
            end
            local items = {}
            if topic.personal then
                items[1] = {label=T("Rename topic"), run=function()
                    N.ask(T("Rename topic"),topic.name,128,function(name)
                        local ok,err = B.rename(ctx,rows,topic,name)
                        if not ok then return N.error(err) end
                        refresh()
                    end)
                end}
                items[2] = {label=T("Delete topic"), run=function()
                    N.confirm(T("Delete topic"),topic.name .. "  •  " .. #topic.verses,function()
                        local ok,err = B.remove(ctx,topic)
                        if not ok then return N.error(err) end
                        decorate(ctx,reader)
                        N.back()
                    end)
                end}
            end
            for _, v in ipairs(topic.verses) do
                local p = topic.legacy and v or {book=tostring(v[1]),ch=v[2],v=v[3],tr=reader.tr}
                local name = p.name or names[p.book] or "#" .. p.book
                local label = name .. " " .. p.ch .. ":" .. p.v
                items[#items+1] = {label=label, detail=topic.legacy and p.tr:upper() or nil, run=function()
                    local remove = {label=T("Remove bookmark"),run=function()
                        N.confirm(T("Remove bookmark"),topic.name .. "  •  " .. label,function()
                            if change(ctx,reader,topic,p) then N.back() end
                        end)
                    end}
                    preview({book=p.book,ch=p.ch,v=p.v,tr=p.tr,label=label,name=name},remove)
                end}
            end
            page.title,page.items = topic.name,items
            page.subtitle = topic.legacy and T("Saved locally") or reader.tr:upper() .. "  •  " .. #topic.verses
            ctx:invalidate()
        end
        page.onReturn = refresh
        refresh()
    end
    if topic.legacy then return show({}) end
    N.wait(T("Books"),function(done)
        Bible.books(ctx,reader.tr,ctx.state.offline or not connected(ctx),function(books)
            local names = {}
            for i,name in ipairs(ctx.json:decode(ctx.package:read("book-names.json"))) do names[tostring(i)] = name end
            for _,book in ipairs(books or {}) do names[book.id] = book.name end
            names[reader.book] = reader.name
            done(names)
        end)
    end,show,Bible.cancel)
end

local function browse(ctx,reader,preview,source,verse,filter)
    local title = verse and (verse.name .. " " .. verse.ch .. ":" .. verse.v) or reader.tr:upper()
    local page = N.menu(verse and T("Bookmark verse") or T("Bookmarks"), "", {})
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
                browse(ctx,reader,preview,source,verse,q:lower())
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
                    if not verse then return references(ctx,reader,preview,rows,topic) end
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
end

function M.bookmarks(ctx,reader,preview,verse)
    N.wait(T("Bookmarks"),function(done)
        Topics.get(ctx,reader.lang,ctx.state.offline or not connected(ctx),function(rows,err)
            -- A catalogue is optional. Allow local creation immediately
            -- when offline, even on a first launch with an empty card.
            done(rows or {},rows and err or nil)
        end)
    end,function(rows) browse(ctx,reader,preview,rows,verse) end,Topics.cancel)
end

function M.entry(ctx,reader,preview)
    local item = {label=T("Bookmark topics")}
    local function status() item.detail = Topics.cached(ctx) and T("Available offline") or T("Download") end
    status()
    item.run = function()
        local page = N.menu(item.label,reader.tr:upper(),{})
        local function refresh()
            status()
            local cached = Topics.cached(ctx)
            local items = {}
            if not ctx.state.offline and connected(ctx) then
                items[1] = {label=cached and T("Refresh") or T("Download"),run=function()
                    N.wait(item.label,function(done)
                        Topics.get(ctx,reader.lang,false,done,true)
                    end,function(rows)
                        status()
                        browse(ctx,reader,preview,rows)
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
