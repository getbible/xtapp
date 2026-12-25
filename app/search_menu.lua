-- One set of filters for the card and the v2 service. The query, selected
-- books and result pages live only while the search screen is open.
local N = require("navigation")
local Jobs = require("domain.jobs")
local Bible = require("domain.bible")
local T = require("domain.i18n").t
local connected = require("domain.connection")
local Search = {}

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

local function advanced(ctx, o, tr)
    local page = N.menu(T("More filters"),tr:upper(),{})
    local function refresh()
        local items = {}
        local function add(label, detail, action)
            items[#items+1] = {label=label,detail=detail,run=action}
        end
        add(T("Case"),T(o.case_sensitive and "Match letter case" or "Ignore letter case"),function()
            o.case_sensitive = not o.case_sensitive
            refresh()
        end)
        add(T("Accents"),T(o.diacritics == "exact" and "Match accents" or "Ignore accents"),function()
            o.diacritics = o.diacritics == "exact" and "fold" or "exact"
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
                o.exclude = terms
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
                    o.proximity = n
                    refresh()
                end,true)
            end)
        end
        add(T("Result order"),caption(order,o.sort),function()
            choice(T("Result order"),tr:upper(),order,o.sort,function(value) o.sort = value end)
        end)
        add(T("Results") .. " / " .. T("Page"),tostring(o.limit),function()
            N.ask(T("Results"),tostring(o.limit),3,function(input)
                local n = tonumber(input)
                if not input:match("^%d+$") or n < 1 or n > 100 then
                    return N.text(T("Results"),T("Page"),"1–100")
                end
                o.limit = n
                refresh()
            end)
        end)
        page.items = items
        ctx:invalidate()
    end
    page.onReturn = refresh
    refresh()
end

local function results(ctx, tr, query, online, options, starter, open)
    local function load(offset, after)
        N.wait(T("Search"),function(done,progress)
            if online then return Jobs.online(ctx,tr,query,offset,done,options) end
            Jobs.search(ctx,tr,query,starter,function(rows,err)
                if not rows then return done(nil,err) end
                done({rows=rows,more=rows.more,offset=offset})
            end,progress,options,after)
        end,function(page)
            if offset > 0 then N.back() end
            local items, rows = {}, page.rows
            if #rows == 0 then return N.text(T("Search"),query,T("No verses match these filters.")) end
            for _, row in ipairs(rows) do
                items[#items+1] = {label=row.name .. " " .. row.ch .. ":" .. row.v,detail=row.text,
                    run=function() open(tr,row.book,row.name,row.ch,row.v,nil,nil,not online) end}
            end
            local first, last = page.offset + 1, page.offset + #rows
            if page.more then
                options.sha = page.sha
                items[#items+1] = {label=T("Load more results"),run=function() load(last,rows[#rows]) end}
            end
            local info = T("Results") .. "  " .. #rows
            if page.more or first > 1 then
                info = first .. "–" .. last .. (page.total and " / " .. page.total or "")
            end
            N.menu(query, tr:upper() .. "  •  " .. info, items)
        end,Jobs.cancel)
    end
    load(0)
end

function Search.open(ctx, reader, starter, open)
    local tr = reader.tr
    local o, names, queries = {limit=10}, {}, {}
    local page = N.menu(T("Search"),tr:upper(),{})
    local function ask(online)
        local title = online and T("Online search") or T("Search")
        N.ask(title,queries[online] or "",256,function(query)
            queries[online], o.sha = query, nil
            results(ctx,tr,query,online,o,starter,open)
        end)
    end
    local function setScope(value)
        o.scope, o.books, names = value, nil, {}
    end
    local function currentBook()
        o.scope, o.books, names = "bible", {reader.book}, {reader.name}
    end
    local function bookGrid()
        selectBooks(ctx,reader,o,function(ids,labels) o.books,names = ids,labels end)
    end
    local function setWords(mode)
        o.words = mode
        if mode ~= "all" then o.proximity = nil end
    end
    local function setMatch(value) o.match = value end
    local function reset()
        o, names, page.index = {limit=10}, {}, 1
        page.onReturn()
    end
    local function more() advanced(ctx,o,tr) end
    local function refresh()
        local items = {{label=T("Search saved chapters"),detail=T("Available offline"),run=function() ask(false) end}}
        local function add(label,detail,run,active)
            items[#items+1] = {label=label,detail=detail,run=run,active=active}
        end
        if not ctx.state.offline and connected(ctx) then add(T("Online search"),"getBible Search",function() ask(true) end) end
        local scope = caption(scopes,o.scope)
        local bookText = #names == 0 and T("All books") or table.concat(names,", ")
        if #names > 2 then bookText = T("{count} selected books",{count=#names}) end
        if ctx.input.pointer then
            local groups = {{start=1,count=#items}}
            items[1].active = true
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
            buttons("Search scope",scopes,#names > 0 and "books" or o.scope,setScope)
            group(nil,2)
            local single = #names == 1 and o.books[1] == reader.book
            add(reader.name,nil,function()
                if single then setScope("bible") else currentBook() end
                refresh()
            end,single)
            add((#names > 0 and not single and bookText or T("Books")) .. "  ›",nil,bookGrid,#names > 0 and not single)
            buttons("Words",words,o.words,setWords)
            buttons("Match",matching,o.match,setMatch)
            group(nil,2)
            local active = o.case_sensitive or o.diacritics == "exact" or o.proximity ~= nil
                or o.sort == "relevance" or (o.exclude and #o.exclude > 0) or o.limit ~= 10
            add(T("More filters") .. "  ›",nil,more,active)
            add(T("Reset filters"),nil,reset)
            page.groups = groups
            page.subtitle = tr:upper() .. "  •  " .. (#names > 0 and bookText or scope)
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
        page.items = items
        ctx:invalidate()
    end
    page.onReturn, page.onResume = refresh, refresh
    refresh()
end

return Search
