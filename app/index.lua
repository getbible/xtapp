local Bible = require("domain.bible")
local connected = require("domain.connection")
local Jobs = require("domain.jobs")
local Personal = require("domain.personal")
local Study = require("study_menu")
local Topics = require("topic_menu")
local View = require("view")
local N = require("navigation")

local Daily = require("domain.daily")
local I = require("domain.i18n")
local T = I.t
local ctx, state, reader, refreshing
local cacheSelectedNotice
local mainMenu, settings, search, navigate, verseMenu, open, adjacent, sleepMenu, setFavorite, refreshSleepScreen

local function starter()
    local bytes = ctx.package:read("john3.json")
    return bytes and ctx.json:decode(bytes)
end

local function find(items, id)
    for i, item in ipairs(items) do
        if item.id == id then return i end
    end
end

local function ref()
    return {tr=reader.tr, lang=reader.lang, book=reader.book, name=reader.name, ch=reader.ch, v=reader.verses[reader.index].id}
end

local function label(r)
    return r.name .. " " .. r.ch .. ":" .. r.v
end

local function resume()
    reader.size = state.size
    reader.paragraphs = state.paragraphs == true
    reader.subtitle = reader.tr:upper()
    Personal.decorate(reader)
    N.show(reader)
end

local function display(tr, book, name, ch, verses, v, last, daily)
    N.stopBackground()
    state.translation = tr
    local lang = I.select(ctx, tr)
    local target = v and find(verses, v)
    reader = {kind="reader", title=name .. " " .. ch, name=name, tr=tr, book=book,
              ch=ch, verses=verses, index=target or 1, lastPage=last, daily=daily, lang=lang}
    reader.handle = function(action)
        if action == "menu" then mainMenu()
        elseif action == "settings" then settings()
        elseif action == "search" then search()
        elseif action == "books" then navigate()
        elseif action == "select" then verseMenu(ref())
        elseif action == "prev" or action == "next" then adjacent(action == "next" and 1 or -1) end
    end
    resume()
    if v and not target then N.text(T("Verse {verse}",{verse=v}), reader.title, T("No results")) end
end

open = function(tr, book, name, ch, v, last, loaded, savedOnly)
    local function show(verses)
        local changed = reader.tr ~= tr
        display(tr, book, name, ch, verses, v, last)
        if loaded then loaded() elseif changed then cacheSelectedNotice(tr) end
    end
    if tr == "kjv" and book == "43" and ch == 3 and not Bible.cached(ctx, tr, book, ch) then
        return show(starter())
    end
    N.wait(name .. " " .. ch, function(cb)
        Bible.verses(ctx, tr, book, ch, savedOnly or state.offline or not connected(ctx), cb)
    end, show, Bible.cancel)
end

-- A reference opens over the source list. Back restores its selection and
-- the prior reading position. Only an explicit jump changes that position.
local function previewReference(link)
    local tr = reader.tr
    local function preview(verses)
        local name = verses[1].bookName or link.name or link.label:match("^(.-) %d+:") or "#" .. link.book
        local lines = {}
        for _, id in ipairs(link.verses or {link.v}) do
            local i = find(verses, id)
            if not i then return N.text(link.label, tr:upper(), T("No results")) end
            lines[#lines+1] = id .. "  " .. verses[i].text
        end
        N.text(link.label, tr:upper(), table.concat(lines, "\n"), {label=T("Go to verse"), run=function()
            display(tr, link.book, name, link.ch, verses, link.v)
        end})
    end
    if link.book == reader.book and link.ch == reader.ch then
        link.name = reader.name
        return preview(reader.verses)
    end
    if tr == "kjv" and link.book == "43" and link.ch == 3 and not Bible.cached(ctx,tr,"43",3) then
        link.name = "John"
        return preview(starter())
    end
    N.wait(link.label, function(cb)
        Bible.verses(ctx, tr, link.book, link.ch, state.offline, cb)
    end, preview, Bible.cancel)
end

local function books(tr, success)
    N.wait(tr:upper() .. " • " .. T("Books"), function(cb)
        Bible.books(ctx, tr, state.offline or not connected(ctx), function(rows,err,cached)
            if rows or err ~= "Unavailable offline" then return cb(rows,err,cached) end
            local saved = {}
            for _, r in ipairs(Jobs.saved(ctx,tr)) do
                if not saved[1] or saved[#saved].id ~= r.book then
                    saved[#saved+1] = {id=r.book, name=r.name}
                end
            end
            if #saved == 0 then return cb(nil,err) end
            cb(saved,nil,true)
        end)
    end, success, Bible.cancel)
end

local function chapters(tr, book, success)
    N.wait(book.name, function(cb)
        Bible.chapters(ctx, tr, book.id, state.offline or not connected(ctx), function(rows,err,cached)
            if rows or err ~= "Unavailable offline" then return cb(rows,err,cached) end
            local saved = {}
            for _, r in ipairs(Jobs.saved(ctx,tr)) do
                if r.book == book.id then saved[#saved+1] = {id=r.ch} end
            end
            if #saved == 0 then return cb(nil,err) end
            cb(saved,nil,true)
        end)
    end, function(rows)
        if #rows == 0 then return N.error("This book has no chapters.") end
        success(rows)
    end, Bible.cancel)
end

local function chooseChapter(tr, book, rows)
    local items = {}
    for _, row in ipairs(rows) do
        local cached = Bible.cached(ctx, tr, book.id, row.id)
            or (tr == "kjv" and book.id == "43" and row.id == 3)
        items[#items+1] = {label=tostring(row.id), saved=cached,
            run=function() open(tr, book.id, book.name, row.id) end}
    end
    N.grid(book.name, tr:upper() .. "  •  " .. T("Chapters"), items,
        book.id == reader.book and find(rows,reader.ch) or 1, true)
end

local function chooseBook(tr, rows)
    local function selectBook(book)
        chapters(tr, book, function(list) chooseChapter(tr,book,list) end)
    end
    local function grid(title, books)
        if #books == 0 then return N.error("No results") end
        local items = {}
        for i, book in ipairs(books) do
            items[i] = {label=book.name, run=function() selectBook(book) end}
        end
        N.grid(title, tr:upper() .. "  •  " .. #books, items, find(books,reader.book))
    end
    local groups = {{},{},{}}
    for _, book in ipairs(rows) do
        local n = tonumber(book.id)
        local group = groups[n <= 39 and 1 or n <= 66 and 2 or 3]
        group[#group+1] = book
    end
    local items = {}
    local current = rows[find(rows,reader.book)]
    if current then
        items[1] = {label=current.name .. "  •  " .. T("Chapters"), run=function() selectBook(current) end}
    end
    for i, title in ipairs({T("Old Testament"), T("New Testament"), T("Other books")}) do
        local group = groups[i]
        if #group > 0 then
            items[#items+1] = {label=title .. "  •  " .. #group, run=function() grid(title,group) end}
        end
    end
    items[#items+1] = {label=T("Find a book"), run=function()
        N.ask(T("Find a book"), "", 64, function(q)
            local results = {}
            for _, book in ipairs(rows) do
                if book.name:lower():find(q:lower(),1,true) then results[#results+1] = book end
            end
            grid(T("Books"),results)
        end)
    end}
    N.menu(T("Books and chapters"), tr:upper(), items)
end

navigate = function()
    books(reader.tr, function(rows) chooseBook(reader.tr, rows) end)
end

adjacent = function(direction)
    local tr = reader.tr
    books(tr, function(rows)
        local bi = find(rows, reader.book)
        if not bi then return chooseBook(tr, rows) end
        chapters(tr, rows[bi], function(list)
            local ci = find(list, reader.ch)
            if not ci then return chooseChapter(tr, rows[bi], list) end
            local chapter = list[ci + direction]
            local backwards = direction < 0
            if chapter then return open(tr, reader.book, reader.name, chapter.id, nil, backwards) end
            local book = rows[bi + direction]
            if not book then return N.text("getBible", tr:upper(),
                (backwards and "◀  " or "▶  ") .. reader.title) end
            chapters(tr, book, function(other)
                open(tr, book.id, book.name, other[backwards and #other or 1].id, nil, backwards)
            end)
        end)
    end)
end

local function switch(tr)
    if tr == reader.tr then
        resume()
        return cacheSelectedNotice(tr)
    end
    local p = ref()
    books(tr, function(rows)
        local b = rows[find(rows,p.book)]
        if not b then return chooseBook(tr, rows) end
        chapters(tr, b, function(list)
            if not find(list,p.ch) then return chooseChapter(tr,b,list) end
            open(tr, b.id, b.name, p.ch, p.v)
        end)
    end)
end

local function notice(t, cb)
    -- John 3 is the only bundled chapter. Its attribution travels with it.
    if t.id ~= "kjv" then return Bible.notice(ctx,t,state.offline,cb) end
    local bundled = ctx.json:decode(ctx.package:read("john3-notice.json"))
    if t.sha == bundled.sha then return cb(bundled,nil,true) end
    Bible.notice(ctx,t,state.offline or not t.sha,function(row,err,cached,previous)
        if row then return cb(row,err,cached,previous) end
        cb(bundled,nil,true,t.sha ~= nil)
    end)
end

-- Cache only the selected edition, after the chapter has appeared.
-- The catalogue lookup here is local, including after an explicit download.
local function editionNotice(tr, cb)
    Bible.translations(ctx,true,function(rows)
        local edition = rows and rows[find(rows,tr)]
        notice(edition or {id=tr}, cb)
    end)
end

cacheSelectedNotice = function(tr)
    if state.offline or not connected(ctx) then return refreshSleepScreen() end
    N.background = Bible.cancel
    editionNotice(tr,function()
        N.background = nil
        refreshSleepScreen()
    end)
end

local function details(t)
    N.wait(T("License"), function(cb) notice(t,cb) end,function(row, _, previous)
        local function field(s)
            if type(s) == "string" and s:find("%S") then
                return (s:gsub("\\par%s*", "\n"):gsub("^%s+",""):gsub("%s+$",""))
            end
        end
        local heading = T("License") .. (previous and "  •  " .. T("Saved locally") or "")
        local lines = {heading, field(row.license) or T("License not specified")}
        for _, key in ipairs({"about","source"}) do
            local value = field(row[key])
            if value then
                lines[#lines+1] = ""
                if key == "source" then lines[#lines+1] = T("Source") end
                lines[#lines+1] = value
            end
        end
        local version = t.id:upper() .. "  •  SWORD"
        if field(row.version) then version = version .. " " .. row.version end
        if field(row.date) then version = version .. "  •  " .. row.date end
        N.text(t.name,version,table.concat(lines,"\n"))
    end,Bible.cancel)
end

local function translations(rows, filter)
    local items = {{label=T("Search translations"), detail=T("Language") .. "  •  KJV, AOV, …", run=function()
        N.ask(T("Search"), "", 64, function(q)
            if filter then N.back() end
            translations(rows,q:lower())
        end)
    end}}
    for _, t in ipairs(rows) do
        local desc = t.id:upper() .. (t.language ~= "" and "  •  " .. t.language or "")
        if not filter or (t.name .. " " .. desc):lower():find(filter,1,true) then
            items[#items+1] = {label=t.name, detail=desc, run=function()
                N.menu(t.name, desc, {
                    {label=T("Open"),detail=label(ref()),run=function() switch(t.id) end},
                    {label=T("Books"),run=function()
                        books(t.id,function(list) chooseBook(t.id,list) end)
                    end},
                    {label=T("Translation details"), detail=T("License") .. "  •  " .. T("Source"),
                        run=function() details(t) end}
                })
            end}
        end
    end
    if #items == 1 then return N.error("No results") end
    N.menu(T("Translations"), (#items-1) .. "  •  " .. reader.tr:upper(),items)
end

local function catalogue(refresh)
    N.wait(T("Translations"),function(cb)
        local offline = state.offline or (not refresh and not connected(ctx))
        Bible.translations(ctx,offline,function(rows,err,cached)
            if not rows and offline then
                rows = {{id="kjv", name="King James Version", language="English"}}
                if reader.tr ~= "kjv" then rows[2] = {id=reader.tr, name=reader.tr:upper(), language=""} end
                return cb(rows,nil,true)
            end
            cb(rows,err,cached)
        end,refresh)
    end,function(rows) I.register(ctx, rows); translations(rows) end,Bible.cancel)
end

local function update(p, marked, note)
    local ok, err = Personal.save(ctx,p,marked,note)
    if not ok then return N.error(err) end
    resume()
end

verseMenu = function(p)
    local v = reader.verses[reader.index]
    local record = Personal.find(p) or {}
    local items = {
        {label=record.marked and T("Remove bookmark") or T("Bookmark verse"), run=function()
            update(p, not record.marked,record.note)
        end},
        {label=record.note and T("Read note") or T("Add note"), run=function()
            if record.note then return N.text(T("Note"),label(p),record.note) end
            N.ask(T("Note"),"",256,function(value) update(p,record.marked,value) end)
        end},
        {label=T("Dictionary"), run=function() Study.dictionary(ctx,v) end},
        {label=T("Commentary"), run=function() Study.comment(ctx,p,previewReference) end},
        {label=T("Translations"), run=function() catalogue(false) end},
        {label=T("Set as favorite"),run=function() setFavorite(p,v) end}
    }
    items[#items+1] = {label=T("Global bookmarks"), run=function()
        Topics.open(ctx, reader, previewReference, p)
    end}
    if record.note then
        items[#items+1] = {label=T("Edit note"),run=function()
            N.ask(T("Edit note"),record.note,256,function(value) update(p,record.marked,value) end)
        end}
        items[#items+1] = {label=T("Delete note"),run=function()
            N.confirm(T("Delete note"),label(p),function() update(p,record.marked,nil) end)
        end}
    end
    local page = N.menu(label(p), p.tr:upper() .. "  •  " .. T("Study"),items)
    local count = #items
    page.onReturn = function()
        for i=#items,count+1,-1 do items[i] = nil end
        Study.shortcuts(ctx, p, items, previewReference)
    end
    page.onReturn()
end

local function saved(notes)
    local rows, err = Personal.list()
    if err then return N.error(err) end
    local items = {}
    for _, p in ipairs(rows) do
        if (notes and p.note) or (not notes and p.marked) then
            items[#items+1] = {label=label(p) .. "  •  " .. p.tr:upper(),detail=p.note,run=function()
                local function jump() open(p.tr,p.book,p.name,p.ch,p.v) end
                if not notes then return jump() end
                N.menu(label(p),p.tr:upper(),{
                    {label=T("Read note"),run=function() N.text(T("Note"),label(p),p.note) end},
                    {label=T("Go to verse"),run=jump},
                    {label=T("Edit note"),run=function()
                        N.ask(T("Edit note"), p.note,256,function(value) update(p,p.marked,value) end)
                    end},
                    {label=T("Delete note"),run=function()
                        N.confirm(T("Delete note"),label(p),function() update(p,p.marked,nil) end)
                    end}
                })
            end}
        end
    end
    local title = notes and T("Notes") or T("My bookmarks")
    if #items == 0 then return N.text(title,T("Nothing saved yet"),T("Select a verse")) end
    N.menu(title, #items .. "  •  " .. T("Saved locally"),items)
end

local function download(currentBook)
    local tr = reader.tr
    local title = currentBook and reader.name or tr:upper()
    N.confirm(T("Download") .. "  •  " .. title, T("Keep the app open") .. "  •  Wi-Fi",function()
        N.wait(T("Download") .. "  •  " .. title, function(cb,progress)
            Jobs.download(ctx,tr,currentBook and reader.book,function(count,err)
                if not count then return cb(nil,err) end
                editionNotice(tr,function(row,warning)
                    cb(count,nil,row ~= nil and not warning)
                end)
            end,progress)
        end, function(count,hasNotice)
            resume()
            local message = T("Chapters") .. "  " .. count .. "\n" .. T("Available offline")
            if not hasNotice then message = message .. "\n\n" .. T("License") .. "  •  " .. T("Unavailable offline") end
            N.text(title,T("Download complete"),message)
        end, Jobs.cancel)
    end)
end

-- A search result may have cached a chapter without downloading its book
-- index. Group the actual on-card entries so those chapters stay reachable.
local function savedChapters(tr, list)
    if #list == 0 then return N.text(T("Saved chapters"),tr:upper(),T("Nothing saved yet")) end
    local items, current = {}, nil
    for _, row in ipairs(list) do
        if not current or current.id ~= row.book then
            local book = {id=row.book, name=row.name, chapters={}}
            items[#items+1] = {label=book.name, run=function()
                chooseChapter(tr,book,book.chapters)
            end}
            current = book
        end
        current.chapters[#current.chapters+1] = {id=row.ch}
    end
    N.menu(T("Saved chapters"),tr:upper(),items)
end

local function downloads()
    local tr = reader.tr
    ctx.budget:extend()
    local list = Jobs.saved(ctx,tr)
    local items = {{label=state.offline and T("Online") or T("Offline"),
        run=function() N.stopBackground(); state.offline=not state.offline; resume() end}}
    if not state.offline then
        items[#items+1] = {label=T("Download book"),detail=reader.name,run=function() download(true) end}
        items[#items+1] = {label=T("Download translation"),detail=tr:upper(),run=function() download(false) end}
        items[#items+1] = {label=T("Refresh") .. "  •  " .. T("Translations"),run=function() catalogue(true) end}
    end
    items[#items+1] = {label=T("Saved chapters"), detail=tr:upper() .. "  •  " .. #list,run=function()
        savedChapters(tr,list)
    end}
    if Bible.downloaded(ctx,tr) > 0 then
        items[#items+1] = {label=T("Remove download"), detail=tr:upper(),run=function()
            N.confirm(T("Remove download"), tr:upper(),function()
                N.stopBackground()
                local ok, err = Bible.remove(ctx,tr)
                if not ok then return N.error(err) end
                resume()
            end)
        end}
    end
    items[#items+1] = Topics.entry(ctx,reader,previewReference)
    N.menu(T("Downloads"),tr:upper() .. "  •  " .. T("Saved chapters") .. "  " .. #list,items)
end

local function searchResult(query, rows, online, offset, more)
    local tr, items = reader.tr, {}
    for _, r in ipairs(rows) do
        items[#items+1] = {label=label(r), detail=r.text,run=function()
            open(tr,r.book,r.name,r.ch,r.v,nil,nil,not online)
        end}
    end
    if #items == 0 then return N.text(T("Search"),query,T("No results")) end
    if more then
        items[#items+1] = {label=T("Load more results"),run=function()
            N.wait(T("Search"),function(cb) Jobs.online(ctx,tr,query,offset+10,cb) end,
                function(page)
                    N.back()
                    searchResult(query,page.rows,true,offset+10,page.more)
                end,Jobs.cancel)
        end}
    end
    local scope = online and (T("Online") .. " • " .. (offset+1) .. "–" .. (offset+#rows))
        or (T("Results") .. "  " .. #rows .. (#rows == 100 and "+" or ""))
    N.menu(query, tr:upper() .. "  •  " .. scope,items)
end

search = function()
    local tr = reader.tr
    local items = {{label=T("Search saved chapters"),detail=T("Available offline"),run=function()
        N.ask(T("Search"),"",128,function(query)
            N.wait(T("Search saved chapters"),function(cb,progress)
                Jobs.search(ctx,tr,query,starter,cb,progress)
            end,function(rows) searchResult(query,rows,false,0) end,Jobs.cancel)
        end)
    end}}
    if not state.offline then
        items[#items+1] = {label=T("Online search"),detail="getBible Search",run=function()
            N.ask(T("Search"),"",128,function(query)
                N.wait(T("Search"),function(cb) Jobs.online(ctx,tr,query,0,cb) end,
                    function(page) searchResult(query,page.rows,true,0,page.more) end,Jobs.cancel)
            end)
        end}
    end
    N.menu(T("Search"),tr:upper(),items)
end

local function sizeMenu()
    local options = {}
    for i, name in ipairs({T("Small"),T("Medium"),T("Large"),T("Very large")}) do
        local px = ({20,24,30,36})[i]
        options[i] = {label=name,run=function() state.size=px; resume() end}
    end
    N.menu(T("Text size"),reader.title,options)
end

local function goToVerse()
    local items = {}
    for i,v in ipairs(reader.verses) do
        items[i] = {label=tostring(v.id), saved=v.marked,run=function()
            reader.index, reader.fallback = i, nil
            reader._flow=nil
            resume()
        end}
    end
    N.grid(T("Go to verse"),reader.title,items,reader.index,true)
end

local function dailyReading(initial)
    local tr = reader.tr
    N.wait(T("Open today’s Scripture"), function(done)
        Daily.fetch(ctx, state.offline or (initial and not connected(ctx)), function(data, err)
            -- A failed first sync leaves the bundled KJV open and usable.
            if not data and initial then return done(false) end
            done(data, err)
        end, tr)
    end, function(data)
        if data then display(tr,data.book,data.name,data.ch,data.verses,data.v,false,data.ids) end
    end, Daily.cancel)
end

local function useFavorite()
    return state.sleepMode == "favorite" and state.favorite ~= nil
end

refreshSleepScreen = function()
    if refreshing or N.background or useFavorite() then return end
    if not ctx.lockscreen or not ctx.lockscreen:is_default() then return end
    refreshing = true
    Daily.fetch(ctx, state.offline or not connected(ctx), function() refreshing = false end, reader.tr)
end

-- Persist just the public verse, never the decorated reader row or a note.
-- Keep the chosen text available even after removing the downloaded book.
setFavorite = function(p, verse, activate)
    local selection = {text=verse.text, reference=label(p), tr=p.tr}
    local encoded = ctx.json:encode(selection)
    if not encoded or #encoded > 8192 or not ctx.fonts:size(18):measure(verse.text) then
        return N.error("Unable to save")
    end
    local function save()
        state.favorite = selection
        if activate then state.sleepMode = "favorite" end
        N.back()
        sleepMenu()
    end
    local old = state.favorite
    if old and (old.reference ~= selection.reference or old.tr ~= p.tr) then
        N.confirm(T("Set as favorite"), selection.reference .. "  •  " .. p.tr:upper(), save)
    else
        save()
    end
end

sleepMenu = function()
    local function preview()
        if useFavorite() then return N.preview(require("domain.wallpaper").read(ctx)) end
        N.wait(T("Preview"), function(done)
            Daily.fetch(ctx, state.offline, function(data)
                done(data or require("domain.wallpaper").read(ctx))
            end, reader.tr)
        end, N.preview, Daily.cancel)
    end
    local function change(mode)
        state.sleepMode = mode
        N.back()
        N.back()
        sleepMenu()
        refreshSleepScreen()
    end
    local function chooseSource()
        local favorite = state.favorite
        N.menu(T("Show on sleep screen"),T("Sleep screen"),{
            {label=T("Daily verse"),detail=reader.tr:upper(),run=function() change("daily") end},
            {label=T("Favorite verse"),detail=favorite and (favorite.reference .. "  •  " .. favorite.tr:upper())
                or T("No favorite yet"),run=function()
                if favorite then return change("favorite") end
                N.confirm(T("Set as favorite"),label(ref()) .. "  •  " .. reader.tr:upper(),function()
                    N.back()
                    setFavorite(ref(), reader.verses[reader.index], true)
                end)
            end}
        },useFavorite() and 2 or 1)
    end
    local items = {{label=T("Preview"),run=preview}}
    local function refresh()
        if ctx.lockscreen then
            items[2].label = ctx.lockscreen:is_default() and T("Disable") or T("Enable")
        end
    end
    if ctx.lockscreen then
        items[2] = {run=function()
            if ctx.lockscreen:is_default() then
                ctx.lockscreen:clear_default()
                refresh()
                ctx:invalidate()
            else
                ctx.lockscreen:set_default()
            end
        end}
        refresh()
    end
    local source = useFavorite() and T("Favorite verse") or T("Daily verse")
    local edition = useFavorite() and state.favorite.tr or reader.tr
    items[#items+1] = {label=T("Show on sleep screen"), detail=source, run=chooseSource}
    items[#items+1] = {label=T("Set as favorite"), detail=label(ref()) .. "  •  " .. reader.tr:upper(),
        run=function() setFavorite(ref(), reader.verses[reader.index]) end}
    N.menu(T("Sleep screen"),source .. "  •  " .. edition:upper(),items).onResume = function()
        refresh()
        refreshSleepScreen()
    end
end

local function controls()
    N.text("getBible",T("Reading controls"),
        "← →   " .. T("Page") .. "\n↑ ↓   " .. T("Select a verse") ..
        "\nOK   " .. T("Study") .. "  •  " .. T("Bookmarks") .. "  •  " .. T("Notes") ..
        "\n" .. T("Back") .. "   " .. T("Menu") ..
        "\n\n" .. T("Downloads") .. "   Wi-Fi\n" .. T("Saved chapters") .. "   " .. T("Available offline"))
end

local function about()
    local repo = "https://github.com/getbible/xtapp"
    local function link(title, url, detail)
        return {label=title, detail=detail or url, run=function() N.link(title, url) end}
    end
    local page = N.menu("getBible", T("About") .. "  •  XTApp", {
        link(T("Website"), "https://getbible.net/"),
        link("getBible  •  SWORD", "https://getbible.net/project/builders/"),
        link("CrossWire Bible Society", "https://wiki.crosswire.org/Frontends:getBible", "The SWORD Project"),
        link(T("App support"), "https://git.vdm.dev/getBible/support"),
        link(T("Source code"), repo),
        link("Apache License 2.0", repo .. "?tab=Apache-2.0-1-ov-file", "getBible XTApp"),
        link("© 2026 True Christian Church", "https://truechristian.church/")
    })
    page.intro = table.concat({
        T("The CrossWire Bible Society lists getBible as a SWORD front end."),
        T("The getBible builders keep every Bible translation in sync with its CrossWire SWORD module."),
        T("Each translation has its own distribution terms.")
    }, " ")
end

settings = function()
    N.menu(T("Settings"),"getBible",{
        {label=T("Text size"),run=sizeMenu},
        {label=T("Verse layout"),run=function()
            N.menu(T("Verse layout"),reader.title,{
                {label=T("One verse per line"),run=function() state.paragraphs=false; resume() end},
                {label=T("Paragraphs"),run=function() state.paragraphs=true; resume() end}
            },state.paragraphs and 2 or 1)
        end},
        {label=T("Sleep screen"),run=sleepMenu},
        {label=T("Downloads"),run=downloads},
        {label=T("Reading controls"),run=controls},
        {label=T("About"),run=about},
    })
end

mainMenu = function()
    N.menu("getBible",label(ref()) .. "  •  " .. reader.tr:upper() .. (state.offline and "  •  " .. T("Offline") or ""),{
        {label=T("Books and chapters"),run=navigate},
        {label=T("Go to verse"),run=goToVerse},
        {label=T("Translations"),run=function() catalogue(false) end},
        {label=T("Search"),run=search},
        {label=T("Bookmarks"),run=function()
            Topics.bookmarks(ctx,reader,previewReference,function() saved(false) end)
        end},
        {label=T("Notes"),run=function() saved(true) end},
        {label=T("Downloads"),run=downloads},
        {label=T("Open today’s Scripture"),run=function() dailyReading(false) end},
        {label=T("Settings"),run=settings},
        {label=T("Exit"),run=function() ctx:quit() end}
    })
end

function on_load(context)
    ctx, state, refreshing = context, context.state, false
    if ctx.budget then ctx.budget:extend() end
    state.size = state.size or 24
    N.init(ctx)
    Personal.load(ctx)
    View.prepare(ctx,state.size)
    local last, selected = state.last, state.translation
    display("kjv","43","John",3,starter())
    if last and selected == last.tr then
        -- Preserve the original position if a missing card interrupts restore.
        reader.fallback = last
        if last.lang then I.register(ctx, {{id=last.tr, lang=last.lang}}) end
        open(last.tr,last.book,last.name,last.ch,last.v,nil,function()
            reader.resumeOffset = last.offset
            refreshSleepScreen()
        end)
    else
        dailyReading(true)
    end
end

function on_draw(_, g)
    N.draw(g)
end

function on_resume()
    N.resume()
end

function on_input(_, ev)
    if refreshing then Daily.cancel(); refreshing = false end
    local index = reader.index
    local result = N.input(ev)
    if reader.index ~= index then reader.fallback = nil end
    return result
end

function on_leave()
    N.stopBackground()
    if refreshing then Daily.cancel(); refreshing = false end
    local p = reader.fallback or ref()
    local flow = reader._flow
    local start = flow and flow.starts[flow.number]
    if not reader.fallback and start and start[1] == reader.index then p.offset = start[2] end
    state.last, state.translation = p, p.tr
end
