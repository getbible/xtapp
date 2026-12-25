-- Read getBible v2 objects directly from a saved response, avoiding the HTTP
-- body limit. Decode one map entry or verse at a time, ignoring unused fields.
local M = {}
local CHUNK = 32768
local MAX_ROWS = 2048
local INVALID = "Invalid Bible response"

-- Shared with study resources. Call from a coroutine, resuming on the
-- next timer tick whenever this reader yields before the next block.
function M.reader(ctx, path, size, start, checks)
    local buffer, pos, offset = "", 1, 0
    start = start or 0

    local function more()
        if offset == size then return false end
        if offset > 0 then coroutine.yield() end
        local data, err = ctx.files:read(path, start + offset, math.min(CHUNK, size - offset))
        if not data or data == "" then error(err or "Incomplete download", 0) end
        if checks and ctx.hash:crc32(data) ~= tonumber(checks[offset // CHUNK + 1]) then error("Damaged record",0) end
        buffer, pos, offset = data, 1, offset + #data
        return true
    end

    local function peek()
        repeat
            pos = buffer:find("%S", pos) or #buffer + 1
            if pos <= #buffer then return buffer:sub(pos, pos) end
        until not more()
    end

    local function expect(char)
        if peek() ~= char then error(INVALID, 0) end
        pos = pos + 1
    end

    -- Scan to the next delimiter outside quotes, respecting escaped quotes
    -- and backslashes even when they straddle an SD read boundary.
    local function value(mode)
        if not peek() then error(INVALID, 0) end
        local depth, quoted, escaped = 0, false, false
        local pieces, bytes = {}, 0
        while true do
            local first = pos
            while pos <= #buffer do
                if escaped then
                    escaped, pos = false, pos + 1
                else
                    pos = buffer:find(quoted and '["\\]' or '[%[%]{}":,]', pos) or #buffer + 1
                    if pos > #buffer then break end
                    local char = buffer:sub(pos, pos)
                    if char == '"' then
                        quoted = not quoted
                    elseif quoted then
                        escaped = true
                    elseif char == "{" or char == "[" then
                        depth = depth + 1
                    elseif depth == 0 then
                        break
                    elseif char == "}" or char == "]" then
                        depth = depth - 1
                    end
                    pos = pos + 1
                end
            end
            bytes = bytes + pos - first
            if type(mode) == "function" then
                mode(buffer:sub(first, pos - 1))
            elseif mode ~= true then
                if bytes > 196608 then error("Record too large", 0) end
                pieces[#pieces + 1] = buffer:sub(first, pos - 1)
            end
            if pos <= #buffer then break end
            if not more() then error(INVALID, 0) end
        end
        if bytes == 0 then error(INVALID, 0) end
        if type(mode) == "function" then return end
        if mode == "raw" then return table.concat(pieces) end
        if mode ~= true then
            local obj = ctx.json:decode(table.concat(pieces))
            if obj == nil then error(INVALID, 0) end
            return obj
        end
    end

    local function object(visit)
        expect("{")
        if peek() ~= "}" then
            while true do
                local key = value()
                if type(key) ~= "string" then error(INVALID, 0) end
                expect(":")
                visit(key)
                if peek() == "}" then break end
                expect(",")
            end
        end
        expect("}")
    end

    local function array(visit, mode)
        expect("[")
        if peek() ~= "]" then
            while true do
                if mode == "manual" then visit()
                elseif mode == true then visit(value("raw"))
                else visit(value()) end
                if peek() == "]" then break end
                expect(",")
            end
        end
        expect("]")
    end

    -- Relative byte offsets let a bulk importer copy an embedded chapter
    -- exactly as published, including the newline covered by its digest.
    local function position() return offset - #buffer + pos - 1 end
    return peek, object, array, value, position
end

local function valid(ok)
    if not ok then error(INVALID, 0) end
end

local function text(s)
    return type(s) == "string" and s ~= "" and utf8.len(s)
end

-- Standalone chapters carry the book and translation IDs. In a bulk response
-- the enclosing book supplies both. Verses may precede the chapter number.
local function readChapter(object, array, value, tr, book, chapter)
    local fields, items, seen = {}, {}, {}
    local source = chapter
    object(function(key)
        if key == "verses" then
            valid(not fields.verses)
            fields.verses = true
            array(function(record)
                valid(type(record) == "table")
                if record.chapter ~= nil then
                    valid(math.type(record.chapter) == "integer" and (not source or record.chapter == source))
                    source = record.chapter
                end
                local id = record.verse
                valid(math.type(id) == "integer" and id > 0 and text(record.text))
                valid(not seen[id] and #items < MAX_ROWS)
                seen[id], items[#items + 1] = true, {id = id, text = record.text}
            end)
        elseif key == "abbreviation" or key == "book_nr" or key == "book_name" or key == "chapter" then
            valid(fields[key] == nil)
            fields[key] = value()
        else
            value(true)
        end
    end)
    local id = fields.chapter
    valid(math.type(id) == "integer" and id > 0 and (not source or id == source))
    if chapter or fields.abbreviation ~= nil then valid(fields.abbreviation == tr) end
    if chapter or fields.book_nr ~= nil then valid(tostring(fields.book_nr) == book) end
    valid(#items > 0)
    -- Direct search hits may be saved before downloading a book index.
    if text(fields.book_name) then items[1].bookName = fields.book_name end
    return items, id
end

-- A book or translation is too large to decode in memory. Require source
-- identity before streaming any chapters to the cache. Publish a book's
-- chapter index only once its entire object has successfully parsed.
function M.bulk(ctx, path, size, tr, books, whole, onChapter, onBook)
    local peek, object, array, value = M.reader(ctx, path, size)
    local expected, count = {}, 0
    valid(#books > 0 and #books <= MAX_ROWS and (whole or #books == 1))
    for _, book in ipairs(books) do
        valid(type(book.id) == "string" and book.id:match("^[1-9]%d*$") and not expected[book.id])
        expected[book.id] = book
    end

    local function readBook()
        local id, identified, hasChapters
        local chapters, seen = {}, {}
        local function readOne()
            valid(#chapters < MAX_ROWS)
            local rows, ch = readChapter(object, array, value, tr, id)
            valid(not seen[ch])
            seen[ch] = true
            chapters[#chapters + 1] = {id = ch}
            rows[1].bookName = expected[id].name
            onChapter(id, ch, rows)
            count = count + 1
            coroutine.yield()
        end
        object(function(key)
            if key == "abbreviation" then
                valid(not identified and value() == tr)
                identified = true
            elseif key == "nr" then
                valid(not id)
                id = tostring(value())
                valid(expected[id])
            elseif key == "chapters" then
                valid(id and (whole or identified) and not hasChapters)
                hasChapters = true
                array(readOne, "manual")
            else
                value(true)
            end
        end)
        valid(#chapters > 0)
        if not whole then valid(not peek()) end
        expected[id] = nil
        table.sort(chapters, function(a, b) return a.id < b.id end)
        onBook(id, chapters)
    end

    if whole then
        local identified, hasBooks
        object(function(key)
            if key == "abbreviation" then
                valid(not identified and value() == tr)
                identified = true
            elseif key == "books" then
                valid(identified and not hasBooks)
                hasBooks = true
                array(readBook, "manual")
            else
                value(true)
            end
        end)
        valid(not peek())
    else
        readBook()
    end
    valid(not next(expected))
    return count
end

function M.parse(ctx, path, size, tr, book, chapter)
    local peek, object, array, value = M.reader(ctx, path, size)
    local items, seen = {}, {}
    local function add(item)
        valid(not item.sha or (type(item.sha) == "string" and #item.sha == 40 and item.sha:match("^%x+$")))
        valid(not seen[item.id] and #items < MAX_ROWS)
        seen[item.id], items[#items + 1] = true, item
    end

    if chapter then
        items = readChapter(object, array, value, tr, book, chapter)
    elseif book then
        -- An empty chapter index can arrive as either [] or {}.
        if peek() == "[" then
            array(function() error(INVALID, 0) end)
        else
            object(function(key)
                local id = tonumber(key)
                valid(math.type(id) == "integer" and id > 0)
                local fields = {}
                object(function(name)
                    if name == "chapter" or name == "abbreviation" or name == "book_nr" or name == "sha" then
                        fields[name] = value()
                    else
                        value(true)
                    end
                end)
                valid(fields.chapter == id and fields.abbreviation == tr and tostring(fields.book_nr) == book)
                add({id = id, sha = fields.sha})
            end)
        end
    else
        object(function(key)
            local record = value()
            valid(type(record) == "table" and record.abbreviation == tr and text(record.name))
            valid(key:match("^[1-9]%d*$") and tostring(record.nr) == key)
            add({id = key, name = record.name, sha = record.sha})
        end)
        valid(#items > 0)
    end
    valid(not peek())
    if not chapter then
        table.sort(items, function(a, b) return tonumber(a.id) < tonumber(b.id) end)
    end
    return items
end

return M
