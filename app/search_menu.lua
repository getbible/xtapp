-- The controls always use the same criteria, whether the service answers
-- or the selected Bible is searched on the card.
local N = require("navigation")
local Jobs = require("domain.jobs")
local Bible = require("domain.bible")
local T = require("domain.i18n").t
local Session = require("domain.search_session")
local View = require("view")
local Search = {}
local PREVIEW_LINES = 2

local scopes = {{"bible","Whole Bible"}, {"old_testament","Old Testament"},
    {"new_testament","New Testament"}, {"deuterocanon","Deuterocanon"}}
local words = {{"all","All words"}, {"any","Any word"}, {"phrase","Exact phrase"}}
local matching = {{"whole_word","Exact word"}, {"substring","Partial word"}}
local order = {{"canonical","Bible order"}, {"relevance","Best match"}}

local function caption(list, selected)
    for _, row in ipairs(list) do
        if row[1] == selected then return T(row[2]) end
    end
    return T(list[1][2])
end

local function choice(title, subtitle, choices, value, apply)
    local items, index = {}, 1
    for i, row in ipairs(choices) do
        if value == row[1] then index = i end
        items[i] = {label=T(row[2]), run=function() apply(row[1]); N.back() end}
    end
    N.menu(title, subtitle, items, index)
end

local function bookNames(ctx, reader, success)
    -- The edition catalogue is on the card after browsing or downloading.
    -- Before the first download, KJV can still search its bundled chapter.
    N.wait(T("Books"), function(done)
        Bible.books(ctx,reader.tr,true,function(rows)
            if rows then return done(rows) end
            local names, list = {}, {}
            if reader.tr == "kjv" then
                for i, name in ipairs(ctx.json:decode(ctx.package:read("book-names.json"))) do
                    names[tostring(i)] = name
                end
            end
            for _, row in ipairs(Jobs.saved(ctx,reader.tr)) do names[row.book] = row.name end
            names[reader.book] = reader.name
            for id,name in pairs(names) do list[#list+1] = {id=id,name=name} end
            table.sort(list,function(a,b) return tonumber(a.id)<tonumber(b.id) end)
            done(list)
        end)
    end,success,Bible.cancel)
end

local function selectBooks(ctx, reader, options, apply)
    bookNames(ctx,reader,function(books)
        local selected, items, start = {}, {}, 1
        for _, id in ipairs(options.books or {}) do selected[id] = true end
        local grid, count = nil, #(options.books or {})
        local function update()
            local detail = count == 0 and T("All books") or T("{count} selected books",{count=count})
            if count == 1 then
                for _, item in ipairs(items) do if item.checked then detail = item.label; break end end
            end
            grid.action.label = T("Apply") .. "  •  " .. detail
            ctx:invalidate()
        end
        for _, book in ipairs(books) do
            if Jobs.inScope(book.id,options.scope) then
                local item = {id=book.id,label=book.name,checked=selected[book.id]}
                item.run = function()
                    if not item.checked and count >= 83 then return N.text(T("Books"),"83",T("Search selected books")) end
                    item.checked = not item.checked
                    count = count + (item.checked and 1 or -1)
                    update()
                end
                items[#items+1] = item
                if book.id == reader.book then start = #items end
            end
        end
        local scope = caption(scopes,options.scope)
        if #items == 0 then return N.text(T("Books"),scope,T("No results")) end
        grid = N.grid(T("Search selected books"),scope,items,start)
        grid.action = {run=function()
            local ids, names = {}, {}
            for _, item in ipairs(items) do
                if item.checked then
                    ids[#ids+1], names[#names+1] = item.id, item.label
                end
            end
            apply(ids,names)
            N.back()
        end}
        update()
    end)
end

local function advanced(ctx, session)
    local o, tr = session.options, session.tr
    local function set(key,value)
        session:invalidate()
        o[key] = value
        session:save()
    end
    local page = N.menu(T("More filters"),tr:upper(),{})
    local function refresh()
        local items = {}
        local function add(label, detail, action)
            items[#items+1] = {label=label,detail=detail,run=action}
        end
        add(T("Case"),T(o.case_sensitive and "Match letter case" or "Ignore letter case"),function()
            set("case_sensitive",not o.case_sensitive)
            refresh()
        end)
        add(T("Accents"),T(o.diacritics == "exact" and "Match accents" or "Ignore accents"),function()
            set("diacritics",o.diacritics == "exact" and "fold" or "exact")
            refresh()
        end)
        local excluded = table.concat(o.exclude or {}," ")
        add(T("Exclude words"),excluded ~= "" and excluded or T("None"),function()
            N.ask(T("Exclude words"),excluded,256,function(input)
                local terms = {}
                for term in input:gmatch("[^,%s]+") do
                    if #terms >= 32 or utf8.len(term) > 100 then
                        return N.text(T("Exclude words"),"1–32",T("Word") .. "  1–100")
                    end
                    terms[#terms+1] = term
                end
                set("exclude",terms)
                refresh()
            end,true)
        end)
        if not o.words or o.words == "all" then
            add(T("Words apart"),o.proximity and tostring(o.proximity) or T("Any distance"),function()
                N.ask("0–100",tostring(o.proximity or ""),3,function(input)
                    local n = tonumber(input)
                    if input ~= "" and (not input:match("^%d+$") or n > 100) then
                        return N.text(T("Words apart"),T("All words"),"0–100")
                    end
                    set("proximity",n)
                    refresh()
                end,true)
            end)
        end
        add(T("Result order"),caption(order,o.sort),function()
            choice(T("Result order"),tr:upper(),order,o.sort,function(value) set("sort",value) end)
        end)
        local limit = tostring(o.limit or View.menuCapacity(ctx,PREVIEW_LINES))
        add(T("Results") .. " / " .. T("Page"),limit,function()
            N.ask(T("Results"),limit,3,function(input)
                local n = tonumber(input)
                if not input:match("^%d+$") or n < 1 or n > 100 then
                    return N.text(T("Results"),T("Page"),"1–100")
                end
                set("limit",n)
                refresh()
            end)
        end)
        page.items = items
        ctx:invalidate()
    end
    page.onReturn = refresh
    refresh()
end

-- Reuse one result menu across API pages. A single Back always returns to
-- the editable query and filters, even after many page turns.
local function results(ctx, session, starter, open)
    local tr, screen = session.tr
    local load
    local function render(page)
        local rows, items = page.rows, {}
        local info = page.localOnly and T("Offline") or T("Results")
        if page.total then info = info .. "  " .. page.total end
        local subtitle = tr:upper() .. "  •  " .. info
        for i,row in ipairs(rows) do
            local function visit()
                session:select(i)
                open(tr,row.book,row.name,row.ch,row.v,{savedOnly=page.localOnly})
            end
            items[i] = {label=row.name .. " " .. row.ch .. ":" .. row.v,detail=row.text,run=visit}
        end
        if not screen then screen = N.menu(session.query,subtitle,items,page.index) end
        screen.subtitle, screen.items, screen.index = subtitle, items, page.index
        screen.detailLines = PREVIEW_LINES
        screen.resultOffset, screen.resultTotal = page.offset, page.total
        screen._layout = nil
        screen.previous = page.offset > 0 and function() load(-1) end or nil
        screen.following = page.more and function() load(1) end or nil
        screen.cancel = function()
            session.reopen = false
            session:save()
        end
        if #rows == 0 then
            screen.kind,screen.text,screen.size = "text",T("No verses match these filters."),ctx.state.size
        end
        ctx:invalidate()
    end
    load = function(direction)
        N.reading(session.query,function(done,progress)
            session:load(direction,View.menuCapacity(ctx,PREVIEW_LINES),starter,done,progress)
        end,render,Jobs.cancel)
    end
    load(0)
end

function Search.open(ctx, reader, starter, open)
    local tr = reader.tr
    local session = Session.get(ctx,tr)
    local o = session.options
    local page = N.menu(T("Search") .. "  •  " .. tr:upper(),"",{})
    local refresh
    local function submit(query)
        -- A deliberate resubmission retries Wi-Fi after a previous failure.
        local previous = session.pages[1]
        if session.query ~= query or (previous and previous.localOnly and not session.offline) then
            session:invalidate()
        end
        session.query = query
        refresh()
        results(ctx,session,starter,open)
    end
    local function edit()
        N.ask(T("Search"),session.query,256,submit)
    end
    local function search()
        if session.query == "" then return edit() end
        submit(session.query)
    end
    local function setScope(value,ids,names)
        session:invalidate()
        o.scope, o.books, session.names = value, ids, names or {}
    end
    local function currentBook()
        setScope("bible",{reader.book},{reader.name})
    end
    local function bookGrid()
        selectBooks(ctx,reader,o,function(ids,labels)
            setScope(o.scope,ids,#ids <= 2 and labels or nil)
        end)
    end
    local function setWords(mode)
        session:invalidate()
        o.words = mode
        if mode ~= "all" then o.proximity = nil end
    end
    local function setMatch(value)
        session:invalidate()
        o.match = value
    end
    local function reset()
        session:invalidate()
        o = {}
        session.options, session.names, page.index = o, {}, 1
        refresh()
    end
    local function clear()
        local ok = session:clear()
        o, page.index = session.options, 1
        refresh()
        if not ok then N.error("Unable to save") end
    end
    local function more() advanced(ctx,session) end

    refresh = function()
        local items = {}
        local function add(label,detail,run,active)
            items[#items+1] = {label=label,detail=detail,run=run,active=active}
        end
        local hasQuery = session.query ~= ""
        add(T("Search"),nil,search,true)
        if hasQuery then add(session.query .. "  ›",nil,edit) end
        local scope = caption(scopes,o.scope)
        local count = #(o.books or {})
        local bookText = T("All books")
        if count > 0 then
            bookText = #session.names == count and table.concat(session.names,", ")
                or T("{count} selected books",{count=count})
        end
        page.subtitle = T("Search scope") .. "  •  " .. (count > 0 and bookText or scope)
        if ctx.input.pointer then
            local groups = {{start=1,count=#items,editor=hasQuery}}
            local function group(title,count)
                groups[#groups+1] = {start=#items+1,count=count,title=title}
            end
            local function buttons(title,choices,value,set)
                group(T(title),#choices)
                for _, row in ipairs(choices) do
                    add(T(row[2]),nil,function() set(row[1]); refresh() end,
                        row[1] == (value or choices[1][1]))
                end
            end
            buttons("Search scope",scopes,count > 0 and "books" or o.scope,setScope)
            group(nil,2)
            local single = count == 1 and o.books[1] == reader.book
            add(reader.name,nil,function()
                if single then setScope("bible") else currentBook() end
                refresh()
            end,single)
            add((count > 0 and not single and bookText or T("Books")) .. "  ›",nil,bookGrid,count > 0 and not single)
            buttons("Words",words,o.words,setWords)
            buttons("Match",matching,o.match,setMatch)
            group(nil,hasQuery and 3 or 2)
            local active = o.case_sensitive or o.diacritics == "exact" or o.proximity ~= nil
                or o.sort == "relevance" or (o.exclude and #o.exclude > 0) or o.limit ~= nil
            add(T("More filters") .. "  ›",nil,more,active)
            add(T("Reset filters"),nil,reset)
            page.groups = groups
        else
            add(T("Search scope"),scope,function()
                local choices = {}
                for i,row in ipairs(scopes) do
                    choices[i] = {label=T(row[2]),run=function() setScope(row[1]); N.back() end}
                end
                choices[#choices+1] = {label=reader.name,run=function() currentBook(); N.back() end}
                N.menu(T("Search scope"),tr:upper(),choices)
            end)
            add(T("Books"),bookText,bookGrid)
            add(T("Words"),caption(words,o.words),function() choice(T("Words"),scope,words,o.words,setWords) end)
            add(T("Match"),caption(matching,o.match),function() choice(T("Match"),scope,matching,o.match,setMatch) end)
            add(T("More filters"),caption(order,o.sort),more)
            add(T("Reset filters"),nil,reset)
        end
        if hasQuery then add(T("Clear search"),nil,clear) end
        page.items = items
        session:save()
        ctx:invalidate()
    end
    page.cancel = function() session:save() end
    page.onReturn, page.onResume = refresh, refresh
    refresh()
    if session.query == "" then edit()
    elseif session.reopen then results(ctx,session,starter,open) end
end

return Search
