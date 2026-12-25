-- One chapter per callback leaves the foreground responsive to Back. Committed
-- chapters survive cancellation and are checked before resuming a download.
local B = require("domain.bible")
local T = require("domain.i18n").t
local J = {}
local job

function J.cancel()
    local old = job
    job = nil
    if old and old.handle then old.handle:cancel() end
    B.cancel()
end

local function operation(ctx, done)
    local active = {}
    job = active
    local function finish(result, err)
        if job ~= active then return end
        job = nil
        done(result, err)
    end
    local function later(fn)
        local handle, err = ctx:after(1, function()
            if job == active then fn() end
        end)
        if handle then active.handle = handle else finish(nil, err) end
    end
    return finish, later
end

-- Include direct search hits, even if their book indexes were never requested.
function J.saved(ctx, tr)
    local list = B.saved(ctx, tr)
    if tr == "kjv" and not B.cached(ctx, tr, "43", 3) then
        local n = 1
        while list[n] and (tonumber(list[n].book) < 43 or (list[n].book == "43" and list[n].ch < 3)) do
            n = n + 1
        end
        table.insert(list,n,{name="John",book="43",ch=3,bundled=true})
    end
    return list
end

function J.inScope(book, scope)
    local id = tonumber(book)
    if scope == "old_testament" then return id <= 39 end
    if scope == "new_testament" then return id >= 40 and id <= 66 end
    if scope == "deuterocanon" then return id > 66 end
    return true
end

-- Limit memory to one page. Bible order can resume at the last chapter.
-- For relevance, scan the selected chapters and keep the best remaining hits.
function J.search(ctx, tr, query, starter, done, progress, options, after)
    local finish, later = operation(ctx, done)
    local o, list, matches = options or {}, {}, {}
    local selected, ranked = {}, o.sort == "relevance"
    for _, id in ipairs(o.books or {}) do selected[tostring(id)] = true end
    for _, ref in ipairs(J.saved(ctx,tr)) do
        if J.inScope(ref.book,o.scope) and (not next(selected) or selected[ref.book]) then
            list[#list+1] = ref
        end
    end
    local score = require("domain.local_search").compile(query, o)
    local limit = o.limit or 100
    local i = not ranked and after and after.index - 1 or 0
    local function add(ref, v, j, value)
        -- The saved chapter order breaks ties without assigning a new ID.
        if after and (value > after.score or (value == after.score and
            (i < after.index or (i == after.index and j <= after.pos)))) then return end
        local pos = #matches + 1
        if pos > limit then
            matches.more = true
            if not ranked or value <= matches[limit].score then return end
        end
        while ranked and pos > 1 and matches[pos-1].score < value do pos = pos - 1 end
        if #matches == limit then matches[limit] = nil end
        local text = #v.text > 256 and v.text:sub(1,utf8.offset(v.text,0,257)-1) or v.text
        table.insert(matches,pos,{book=ref.book, name=ref.name, ch=ref.ch, v=v.id, text=text,
            index=i, pos=j, score=value})
    end
    local function advance()
        i = i + 1
        local ref = list[i]
        if not ref then return finish(matches) end
        if (i-1) % 20 == 0 then
            if ctx.budget then ctx.budget:extend() end
            progress(ref.name .. " " .. ref.ch .. "\n\n" .. T("Chapters") .. "  " .. i .. "/" .. #list ..
                "\n" .. T("Results") .. "  " .. #matches)
        end
        local function scan(verses, err)
            if not verses then return finish(nil, err) end
            for j, v in ipairs(verses) do
                local value = score(v.text)
                if value then add(ref, v, j, ranked and value or 0) end
                if matches.more and not ranked then return finish(matches) end
            end
            later(advance)
        end
        if ref.bundled then return scan(starter()) end
        B.verses(ctx,tr,ref.book,ref.ch,true,scan)
    end
    later(advance)
end

function J.download(ctx, tr, singleBook, done, progress)
    local finish, later = operation(ctx, done)
    local books, names, bi, count = {}, {}, 0, 0
    local nextBook, currentBook
    local function report(book, ch)
        progress(book.name .. (ch and " " .. ch or "") ..
            "\n\n" .. T("Books") .. "  " .. book.number .. "/" .. #books ..
            "\n" .. T("Chapters") .. "  " .. (ch or "…") ..
            "\n" .. T("Saved chapters") .. "  " .. B.downloaded(ctx,tr) ..
            "\n\n" .. T("Keep the app open") .. "\n" .. T("Back") .. " • " .. T("Cancel"))
    end
    local function fail(err, ch)
        local ref = currentBook.name .. (ch and " " .. ch or "")
        finish(nil, ref .. " • " .. tostring(err))
    end
    local function advance(total)
        count = count + total
        later(nextBook)
    end
    -- A fallback requests only missing chapters. Verify existing records
    -- by decoding them, so an interrupted write never counts as complete.
    local function fill(rows)
        local i = 0
        local function step()
            i = i + 1
            if i > #rows then return advance(#rows) end
            local ch = rows[i].id
            if not B.cached(ctx,tr,currentBook.id,ch) then report(currentBook,ch) end
            B.verses(ctx,tr,currentBook.id,ch,false,function(verses,err)
                if not verses or err then return fail(err,ch) end
                later(step)
            end)
        end
        step()
    end
    local function fallback()
        B.chapters(ctx,tr,currentBook.id,false,function(rows,err)
            if not rows or err then return fail(err) end
            fill(rows)
        end)
    end
    local function bundle(whole)
        local n = 0
        local function status(id, ch)
            n = n + 1
            if n == 1 or n % 10 == 0 then report(names[id],ch) end
        end
        B.bulk(ctx,tr,whole and books or {currentBook},whole,function(total,err,_,smaller)
            if total then
                if whole then return finish(total) end
                return advance(total)
            end
            if not smaller then return fail(err) end
            if whole then later(function() bundle(false) end) else later(fallback) end
        end,status)
    end
    nextBook = function()
        bi = bi + 1
        currentBook = books[bi]
        if not currentBook then return finish(count) end
        report(currentBook)
        B.chapters(ctx,tr,currentBook.id,true,function(rows,err)
            if not rows and err ~= "Unavailable offline" then return fail(err) end
            if rows then
                -- Bulk downloads carry book hashes. Individually fetched
                -- chapters have their own hashes in the chapter index.
                if not B.cached(ctx,tr,currentBook.id,nil,true) then
                    if rows[1] and rows[1].sha then return fallback() end
                    return bundle(false)
                end
                local missing, revised = 0, false
                for _, row in ipairs(rows) do
                    if not B.cached(ctx,tr,currentBook.id,row.id,true) then
                        missing = missing + 1
                        if B.cached(ctx,tr,currentBook.id,row.id) then revised = true end
                    end
                end
                -- Complete books are verified locally. For a nearly complete
                -- book, retrieving one or two chapters is cheaper than a book.
                if revised or missing == 0 or (missing <= 2 and missing < #rows) then return fill(rows) end
            end
            bundle(not singleBook and bi == 1)
        end)
    end
    B.translations(ctx, false, function(catalog, why)
        if not catalog or why then return finish(nil, why) end
        B.books(ctx, tr, false, function(data, err)
            if not data or err then return finish(nil, err) end
            for _, book in ipairs(data) do
                if not singleBook or book.id == singleBook then
                    local item = {id=book.id,name=book.name,number=#books+1}
                    books[#books+1], names[book.id] = item, item
                end
            end
            if not books[1] then return finish(nil, "Book unavailable in this Bible.") end
            later(nextBook)
        end)
    end)
end

function J.online(ctx, tr, query, offset, done, options)
    local active = {}
    job = active
    active.handle = require("domain.online_search").run(ctx,tr,query,offset,function(result,err)
        if job ~= active then return end
        job = nil
        done(result,err)
    end,options)
end

return J
