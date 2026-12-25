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

function J.search(ctx, tr, query, starter, done, progress)
    local finish, later = operation(ctx, done)
    local list, matches, i = J.saved(ctx,tr), {}, 0
    local needle = query:lower()
    local function advance()
        i = i + 1
        local ref = list[i]
        if not ref or #matches >= 100 then return finish(matches) end
        if i % 20 == 1 then
            progress(ref.name .. " " .. ref.ch .. "\n\n" .. T("Chapters") .. "  " .. i .. "/" .. #list ..
                "\n" .. T("Results") .. "  " .. #matches)
        end
        local function scan(verses, err)
            if not verses then return finish(nil, err) end
            for _, v in ipairs(verses) do
                if v.text:lower():find(needle,1,true) then
                    local text = #v.text > 256 and v.text:sub(1,utf8.offset(v.text,0,257)-1) or v.text
                    matches[#matches + 1] = {book=ref.book, name=ref.name, ch=ref.ch, v=v.id, text=text}
                    if #matches == 100 then break end
                end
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

function J.online(ctx, tr, query, offset, done)
    local active = {}
    job = active
    local q = query:gsub("[^%w._~-]", function(c) return string.format("%%%02X", c:byte()) end)
    local url = "https://search.getbible.net/v2/" .. tr .. "?q=" .. q .. "&limit=10&offset=" .. offset
    local handle, err = ctx.net:request({url=url, timeout_ms=30000}, function(ctx, res)
        if job ~= active then return end
        job = nil
        if not res.ok or res.status ~= 200 then return done(nil, res.err or "Search unavailable") end
        local doc = ctx.json:decode(res.body or "")
        if not doc or type(doc.results) ~= "table" or type(doc.query) ~= "table" then
            return done(nil, "Invalid search response")
        end
        local results = {}
        for _, group in pairs(doc.results) do
            if type(group) == "table" and group.abbreviation == tr and type(group.verses) == "table" then
                for _, verse in ipairs(group.verses) do
                    if type(verse.text) == "string" and tonumber(verse.verse) and tonumber(group.chapter)
                        and tonumber(group.book_nr) and type(group.book_name) == "string" then
                        results[#results + 1] = {book=tostring(group.book_nr), name=group.book_name,
                            ch=group.chapter, v=verse.verse, text=verse.text}
                    end
                end
            end
        end
        table.sort(results, function(a,b)
            if a.book ~= b.book then return tonumber(a.book) < tonumber(b.book) end
            if a.ch ~= b.ch then return a.ch < b.ch end
            return a.v < b.v
        end)
        done({rows=results, more=doc.query.has_more == true and offset < 10000})
    end)
    if not handle then job = nil; done(nil, err) else active.handle = handle end
end

return J
