local Bible = require("domain.bible")
local Edition = require("domain.edition")
local Fonts = require("domain.fonts")
local FontMenu = require("font_menu")
local connected = require("domain.connection")
local Jobs = require("domain.jobs")
local Personal = require("domain.personal")
local Bookmarks = require("domain.bookmarks")
local Study = require("study_menu")
local Topics = require("topic_menu")
local View = require("view")
local N = require("navigation")
local Buttons = require("buttons")

local Daily = require("domain.daily")
local Dashboard = require("domain.dashboard")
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
    Bookmarks.decorate(ctx,reader)
    N.show(reader)
end

local function selectLanguage(tr)
    state.translation = tr
    return I.select(ctx, tr)
end

local function display(tr, book, name, ch, verses, v, last, daily)
    N.stopBackground()
    local lang = selectLanguage(tr)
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
    if not Edition.readable(ctx,tr) then return FontMenu.help(ctx,tr) end
    local function show(verses)
        local changed = reader.tr ~= tr
        -- A bookmark can be selected before its translated caption arrives.
        local actual = verses[1] and verses[1].bookName or name
        display(tr, book, actual, ch, verses, v, last)
        if loaded then loaded() elseif changed then cacheSelectedNotice(tr) end
    end
    if tr == "kjv" and book == "43" and ch == 3 and not Bible.cached(ctx, tr, book, ch) then
        return show(starter())
    end
    -- A sleeping radio is not the Offline preference. The host joins a
    -- saved Wi-Fi network on request, after the card lookup has missed.
    N.reading(name .. " " .. ch, function(cb)
        Bible.verses(ctx, tr, book, ch, savedOnly or state.offline, cb)
    end, show, Bible.cancel, tr)
end

-- Bookmark rows already show the passage. Open its chapter directly in
-- the edition being read, regardless of where the bookmark was created.
local function jumpBookmark(p)
    open(reader.tr,p.book,p.name,p.ch,p.v)
end

-- Commentary links can describe a range. Keep their preview and return
-- path to the commentary until the reader explicitly chooses to jump.
local function previewReference(link)
    local tr = Edition.readable(ctx,link.tr) and link.tr or reader.tr
    local ids = link.verses or {link.v}
    local function preview(verses, _, reason)
        local name = (verses[1] and verses[1].bookName) or link.name or link.label:match("^(.-) %d+:") or "#" .. link.book
        local function assign(id)
            Topics.bookmarks(ctx,reader,jumpBookmark,{tr=tr,book=link.book,ch=link.ch,v=id,name=name})
        end
        local alternate = {label=T("Bookmark verse"),run=function()
            if #ids == 1 then return assign(ids[1]) end
            local items = {}
            for i,id in ipairs(ids) do
                items[i] = {label=tostring(id),run=function() assign(id) end}
            end
            N.grid(T("Select a verse"),link.label,items,1,true)
        end}
        local lines = {}
        for _,id in ipairs(ids) do
            local i = find(verses,id)
            if not i then
                return N.text(link.label,tr:upper(),reason and I.error(reason) or T("No results"),alternate)
            end
            lines[#lines+1] = id .. "  " .. verses[i].text
        end
        N.text(link.label,tr:upper(),table.concat(lines, "\n"),{label=T("Go to verse"),alternate=alternate,run=function()
            display(tr,link.book,name,link.ch,verses,link.v)
        end}).bodyTr = tr
    end
    if tr == reader.tr and link.book == reader.book and link.ch == reader.ch then
        link.name = reader.name
        return preview(reader.verses)
    end
    if tr == "kjv" and link.book == "43" and link.ch == 3 and not Bible.cached(ctx,tr,"43",3) then
        link.name = "John"
        return preview(starter())
    end
    N.reading(link.label,function(cb)
        Bible.verses(ctx,tr,link.book,link.ch,state.offline,function(rows,err)
            cb(rows or {},nil,nil,err)
        end)
    end,preview,Bible.cancel)
end

local function books(tr, success, paging)
    N.reading(tr:upper() .. " • " .. T("Books"), function(cb)
        Bible.books(ctx, tr, state.offline or (not paging and not connected(ctx)), function(rows,err,cached)
            if rows or paging or err ~= "Unavailable offline" then return cb(rows,err,cached) end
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

local function chapters(tr, book, success, paging)
    N.reading(book.name, function(cb)
        Bible.chapters(ctx, tr, book.id, state.offline or (not paging and not connected(ctx)), function(rows,err,cached)
            if rows or paging or err ~= "Unavailable offline" then return cb(rows,err,cached) end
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
    end, Bible.cancel, tr)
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
        book.id == reader.book and find(rows,reader.ch) or 1, true).titleTr = tr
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
        N.grid(title, tr:upper() .. "  •  " .. #books, items, find(books,reader.book)).bodyTr = tr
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
        items[1] = {label=current.name, tr=tr, detail=T("Chapters"), run=function() selectBook(current) end}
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
    local tr, backwards = reader.tr, direction < 0
    local current = {id=reader.book, name=reader.name}
    local nextId = reader.ch + direction
    -- Direct search hits can be on disk without either catalogue. Only use
    -- an exact neighbor here. A sparse list could skip an unsaved chapter.
    if nextId > 0 and (Bible.cached(ctx,tr,current.id,nextId)
        or (tr == "kjv" and current.id == "43" and nextId == 3)) then
        return open(tr,current.id,current.name,nextId,nil,backwards)
    end
    chapters(tr, current, function(list)
        local ci = find(list, reader.ch)
        if not ci then return chooseChapter(tr, current, list) end
        local chapter = list[ci + direction]
        if chapter then return open(tr, current.id, current.name, chapter.id, nil, backwards) end
        books(tr, function(rows)
            local bi = find(rows, current.id)
            if not bi then return chooseBook(tr, rows) end
            local book = rows[bi + direction]
            if not book then return N.text("getBible", tr:upper(),
                (backwards and "◀  " or "▶  ") .. reader.title) end
            chapters(tr, book, function(other)
                open(tr, book.id, book.name, other[backwards and #other or 1].id, nil, backwards)
            end, true)
        end, true)
    end, true)
end

local function switch(tr, position)
    if not Edition.readable(ctx,tr) then return FontMenu.help(ctx,tr) end
    if tr == reader.tr then
        reader.fallback = nil
        resume()
        return cacheSelectedNotice(tr)
    end
    local p = position or ref()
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
        local page = N.text(t.name,version,table.concat(lines,"\n"))
        page.titleTr, page.bodyTr = t.id, t.id
    end,Bible.cancel)
end

local function selectEdition(t, desc)
    N.menu(t.name, desc, {
        {label=T("Open"),detail=label(ref()),run=function() switch(t.id) end},
        {label=T("Books"),run=function()
            books(t.id,function(list) chooseBook(t.id,list) end)
        end},
        {label=T("Translation details"), detail=T("License") .. "  •  " .. T("Source"),
            run=function() details(t) end}
    }).titleTr = t.id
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
    end,function(rows)
        I.register(ctx,rows)
        require("translation_menu").show(ctx,rows,selectEdition)
    end,Bible.cancel)
end

local function update(p, marked, note)
    local ok, err = Personal.save(ctx,p,marked,note)
    if not ok then
        N.error(err)
        return false
    end
    resume()
    return true
end

-- Reuse the same editor from the verse and the Notes list. Read the latest
-- record so editing text cannot bring back a star removed in a submenu.
local function editNote(p, title)
    local record = Personal.find(p) or {}
    local function save(value) return update(p,record.marked,value) end
    if record.note then
        return require("note_editor").open(ctx,title or label(p),record.note,save)
    end
    N.ask(T("Note"),"",256,save)
end

verseMenu = function(p)
    local v = reader.verses[reader.index]
    local record = Personal.find(p) or {}
    local items = {
        {label=T("Bookmark verse"),run=function()
            Topics.bookmarks(ctx,reader,jumpBookmark,p)
        end},
        {label=T(record.note and "Edit note" or "Add note"),run=function() editNote(p) end},
        {label=T("Share"), run=function() require("share_menu").open(ctx,reader) end},
        {label=T("Dictionary"), run=function() Study.dictionary(ctx,v) end},
        {label=T("Commentary"), run=function() Study.comment(ctx,p,previewReference) end},
        {label=T("Translations"), run=function() catalogue(false) end},
        {label=T("Set as favorite"),run=function() setFavorite(p,v) end}
    }
    local page = N.menu(label(p), p.tr:upper() .. "  •  " .. T("Study"),items)
    local count = #items
    page.onReturn = function()
        items[1].detail = Topics.memberships(ctx,reader,p)
        page._details = nil
        for i=#items,count+1,-1 do items[i] = nil end
        Study.shortcuts(ctx, p, items, previewReference)
    end
    page.onReturn()
end

local function notes()
    local rows, err = Personal.list()
    if err then return N.error(err) end
    local items, names = {}
    for _, p in ipairs(rows) do
        if p.note then
            -- Keep edits attached to the original note. If its Bible is
            -- hidden, only the jump uses the reader's current edition.
            local tr, name = p.tr, p.name
            if not Edition.readable(ctx,tr) then
                names = names or ctx.json:decode(ctx.package:read("book-names.json"))
                tr, name = reader.tr, names[tonumber(p.book)] or "#" .. p.book
            end
            local title = name .. " " .. p.ch .. ":" .. p.v
            items[#items+1] = {label=title .. "  •  " .. p.tr:upper(),tr=tr,detail=p.note,detailTr=tr,run=function()
                local function jump() open(tr,p.book,name,p.ch,p.v) end
                N.menu(title,p.tr:upper(),{
                    {label=T("Edit note"),run=function() editNote(p,title) end},
                    {label=T("Go to verse"),detail=tr ~= p.tr and tr:upper() or nil,run=jump}
                }).titleTr = tr
            end}
        end
    end
    local title = T("Notes")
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
    items[#items+1] = Topics.entry(ctx,reader,jumpBookmark)
    items[#items+1] = {label=T("Commentary"),run=function() Study.downloads(ctx) end}
    N.menu(T("Downloads"),tr:upper() .. "  •  " .. T("Saved chapters") .. "  " .. #list,items)
end

search = function()
    require("search_menu").open(ctx,reader,starter,open)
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

local function dailyReading(initial, restore)
    local pending = initial and reader.fallback and reader.fallback.dailyTr
    local tr = pending and Edition.readable(ctx,pending) and pending or reader.tr

    -- Localise the loading screen too. The bundled chapter underneath
    -- remains KJV if the user presses Back or the request fails.
    if tr ~= reader.tr then selectLanguage(tr) end
    N.wait(T("Open today’s Scripture"), function(done)
        -- The host can reconnect to saved Wi-Fi. Only explicit offline
        -- mode should prevent the request after a daily cache miss.
        Daily.fetch(ctx, state.offline, function(data, err)
            -- A failed first sync leaves the bundled KJV open and usable.
            if not data and initial then return done(false) end
            done(data, err)
        end, tr, initial)
    end, function(data)
        if data then
            display(data.tr,data.book,data.name,data.ch,data.verses,data.v,false,data.ids)
            reader.fallback = restore
        else
            selectLanguage(reader.tr)
        end
        if initial then Dashboard.publish(ctx,reader) end
    end, function()
        Daily.cancel()
        selectLanguage(reader.tr)
    end)
end

local function useFavorite()
    return state.sleepMode == "favorite" and Edition.favorite(ctx) ~= nil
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
    if not encoded or #encoded > 8192 or not Fonts.get(ctx,18,p.tr):measure(verse.text) then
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
        local favorite = Edition.favorite(ctx)
        N.menu(T("Show on sleep screen"),T("Sleep screen"),{
            {label=T("Daily verse"),detail=reader.tr:upper(),run=function() change("daily") end},
            {label=T("Favorite verse"),detailTr=favorite and favorite.tr,
                detail=favorite and (favorite.reference .. "  •  " .. favorite.tr:upper())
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
    N.text("getBible",T("Reading controls"),Buttons.guide(ctx) ..
        "\n\n" .. T("Downloads") .. "   Wi-Fi\n" .. T("Saved chapters") .. "   " .. T("Available offline"))
end

settings = function()
    local items = {
        {label=T("Text size"),run=function() FontMenu.size(ctx,reader,resume) end},
        FontMenu.entry(ctx),
        {label=T("Verse layout"),run=function()
            N.menu(T("Verse layout"),reader.title,{
                {label=T("One verse per line"),run=function() state.paragraphs=false; resume() end},
                {label=T("Paragraphs"),run=function() state.paragraphs=true; resume() end}
            },state.paragraphs and 2 or 1)
        end},
        {label=T("Sleep screen"),run=sleepMenu},
        {label=T("Downloads"),run=downloads},
        {label=T("Reading controls"),run=function() Buttons.open(ctx,controls) end},
    }
    if ctx.widget or (ctx.device and ctx.device.model == "x4_pro") then
        items[#items+1] = {label="Dynamic Desk",detail=T("Refresh"),run=function()
            local sizes, err = Dashboard.refresh(ctx,reader)
            local status = sizes and T("Saved locally") or T("Error")
            local detail = sizes or err or T("The passage could not be loaded.")
            N.text("Dynamic Desk","GetBible",status .. "\n" .. detail)
        end}
    end
    items[#items+1] = {label=T("About"),run=function() require("about").open() end}
    N.menu(T("Settings"),"getBible",items)
end

mainMenu = function()
    N.menu("getBible",label(ref()) .. "  •  " .. reader.tr:upper() .. (state.offline and "  •  " .. T("Offline") or ""),{
        {label=T("Books and chapters"),run=navigate},
        {label=T("Go to verse"),run=goToVerse},
        {label=T("Translations"),run=function() catalogue(false) end},
        {label=T("Search"),run=search},
        {label=T("Bookmarks"),run=function()
            Topics.bookmarks(ctx,reader,jumpBookmark)
        end},
        {label=T("Notes"),run=notes},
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
    Fonts.reset()
    N.init(ctx)
    Personal.load(ctx)
    Bookmarks.reset()
    View.prepare(ctx,state.size)
    local last, selected = state.last, state.translation
    local requested = state.fontRequest
    state.fontRequest = nil
    display("kjv","43","John",3,starter())
    if last and selected == last.tr and Edition.supported(selected) then
        -- Preserve the original position if a missing card interrupts restore.
        reader.fallback = last
        if last.lang then I.register(ctx, {{id=last.tr, lang=last.lang}}) end
        -- The system picker starts a new session, even on Cancel. Only
        -- switch if the selected font can now display the requested Bible.
        if requested ~= selected and Edition.readable(ctx,requested) then
            return switch(requested,last)
        end
        if last.pendingDaily then return dailyReading(true) end
        -- A removed font must not turn startup into a font setup screen.
        -- Keep the original reference until the reader navigates in KJV.
        if not Edition.readable(ctx,selected) then return dailyReading(true,last) end
        open(last.tr,last.book,last.name,last.ch,last.v,nil,function()
            reader.resumeOffset = last.offset
            Dashboard.publish(ctx,reader)
            refreshSleepScreen()
        end)
    else
        -- John 3 is a temporary starting point, not a reading choice.
        -- Retry on the next launch if the request fails or is cancelled.
        reader.fallback = ref()
        reader.fallback.pendingDaily = true
        -- Remember the initial choice across disconnected launches. A
        -- saved reader or an explicit translation always takes precedence.
        if not last then reader.fallback.dailyTr = selected or Edition.first(ctx) end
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
    local index, flow = reader.index, reader._flow
    local page = flow and flow.number
    local result = N.input(Buttons.translate(ctx,ev))
    -- Turning a page within a long verse also counts as navigation.
    if reader.index ~= index or (flow and flow.number ~= page) then reader.fallback = nil end
    return result
end

function on_leave()
    N.cancelReading()
    Study.cancelDownloads()
    N.stopBackground()
    Daily.cancel()
    refreshing = false
    local p = reader.fallback or ref()
    local flow = reader._flow
    local start = flow and flow.starts[flow.number]
    if not reader.fallback and start and start[1] == reader.index then p.offset = start[2] end
    state.last, state.translation = p, p.tr
    -- Publish the final selection once, after pagination resolves the page.
    -- Scrolling through a chapter should not write every verse to the card.
    Dashboard.publish(ctx,reader)
end
