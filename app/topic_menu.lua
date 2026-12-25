-- The shared topic catalogue contains coordinates only. Resolve names and
-- text in the reader's current translation without altering personal entries.
local N = require("navigation")
local T = require("domain.i18n").t
local Topics = require("domain.topics")
local Bible = require("domain.bible")
local M = {}

local function references(ctx, reader, topic, preview)
    N.wait(T("Books"), function(done)
        Bible.books(ctx, reader.tr, ctx.state.offline, function(books)
            local names = {}
            for _, book in ipairs(books or {}) do names[book.id] = book.name end
            names[reader.book] = reader.name
            done(names)
        end)
    end, function(names)
        local items = {}
        local fallback = ctx.json:decode(ctx.package:read("book-names.json"))
        for i, p in ipairs(topic.verses) do
            local book = tostring(p[1])
            local name = names[book] or fallback[p[1]] or "#" .. book
            local label = name .. " " .. p[2] .. ":" .. p[3]
            items[i] = {label=label, run=function()
                preview({book=book, ch=p[2], v=p[3], label=label, name=names[book]})
            end}
        end
        N.menu(topic.name, reader.tr:upper() .. "  •  " .. #items, items)
    end, Bible.cancel)
end

local function matches(topic, p)
    for _, v in ipairs(topic.verses) do
        if tostring(v[1]) == p.book and v[2] == p.ch and v[3] == p.v then return true end
    end
end

local function browse(ctx, reader, preview, rows, verse, filter)
    local items = {}
    if not verse then
        items[1] = {label=T("Search topics"), run=function()
            N.ask(T("Search"), "", 128, function(q)
                if filter then N.back() end
                browse(ctx, reader, preview, rows, nil, q:lower())
            end)
        end}
    end
    local count = 0
    for _, topic in ipairs(rows) do
        if (not verse or matches(topic,verse)) and
            (not filter or (topic.name .. " " .. topic.english):lower():find(filter,1,true)) then
            items[#items+1] = {label=topic.name .. "  ·  " .. #topic.verses,
                run=function() references(ctx, reader, topic, preview) end}
            count = count + 1
        end
    end
    if count == 0 then return N.text(T("Global bookmarks"), reader.tr:upper(), T("No results")) end
    local title = verse and (verse.name .. " " .. verse.ch .. ":" .. verse.v) or reader.tr:upper()
    N.menu(T("Global bookmarks"), title .. "  •  " .. T("Topics") .. "  " .. count, items)
end

function M.open(ctx, reader, preview, verse, refresh)
    N.wait(T("Global bookmarks"), function(done)
        Topics.get(ctx, reader.lang, ctx.state.offline, done, refresh)
    end, function(rows)
        browse(ctx, reader, preview, rows, verse)
    end, Topics.cancel)
end

function M.entry(ctx, reader, preview)
    return {label=T("Global bookmarks"), detail=Topics.cached(ctx) and T("Available offline") or T("Download"),
        run=function() M.open(ctx, reader, preview) end}
end

-- Make the public catalogue available even when no personal verse is saved.
function M.bookmarks(ctx, reader, preview, personal)
    local page = N.menu(T("Bookmarks"), reader.tr:upper(), {})
    local function refresh()
        local items = {{label=T("My bookmarks"), run=personal}, M.entry(ctx, reader, preview)}
        page.items = items
        if not Topics.cached(ctx) then return end
        if not ctx.state.offline then
            items[#items+1] = {label=T("Refresh"), detail=T("Global bookmarks"), run=function()
                M.open(ctx, reader, preview, nil, true)
            end}
        end
        items[#items+1] = {label=T("Remove download"), detail=T("Global bookmarks"), run=function()
            N.confirm(T("Remove download"), T("Global bookmarks"), function()
                local ok, err = Topics.remove(ctx)
                if not ok then return N.error(err) end
                refresh()
            end)
        end}
    end
    page.onReturn = refresh
    refresh()
end

return M
