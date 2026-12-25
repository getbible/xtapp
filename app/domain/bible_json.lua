-- Read getBible v3 objects from a saved response. Chapter indexes can be
-- hundreds of KB of editorial material, and the host truncates HTTP bodies.
-- Decode one map entry or verse at a time, skipping unused nested values.
local M = {}
local CHUNK = 32768
local MAX_ROWS = 2048
local INVALID = "Invalid Bible response"

-- Shared with study resources. Call from a coroutine, resuming on the
-- next timer tick whenever this reader yields before the next block.
function M.reader(ctx, path, size)
    local buffer, pos, offset = "", 1, 0

    local function more()
        if offset == size then return false end
        if offset > 0 then coroutine.yield() end
        local data, err = ctx.files:read(path, offset, math.min(CHUNK, size - offset))
        if not data or data == "" then error(err or "Incomplete download", 0) end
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
            if mode ~= true then
                if bytes > 196608 then error("Record too large", 0) end
                pieces[#pieces + 1] = buffer:sub(first, pos - 1)
            end
            if pos <= #buffer then break end
            if not more() then error(INVALID, 0) end
        end
        if bytes == 0 then error(INVALID, 0) end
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

    return peek, object, array, value
end

local function valid(ok)
    if not ok then error(INVALID, 0) end
end

local function text(s)
    return type(s) == "string" and s ~= "" and utf8.len(s)
end

local function verse(record)
    valid(math.type(record.verse) == "integer" and record.verse > 0 and text(record.text))
    local item = {id = record.verse, text = record.text}
    if record.paragraph == true then item.paragraph = true end
    local codes, seen = {}, {}
    valid(record.tokens == nil or type(record.tokens) == "table")
    for _, token in ipairs(record.tokens or {}) do
        valid(type(token) == "table")
        local lemma = token.lemma
        valid(lemma == nil or (type(lemma) == "table" and
            (lemma.strong == nil or type(lemma.strong) == "table")))
        for _, code in ipairs(lemma and lemma.strong or {}) do
            if type(code) == "string" and code:match("^[GH]%d+$") and not seen[code] then
                codes[#codes + 1], seen[code] = code, true
            end
        end
    end
    if #codes > 0 then item.strongs = codes end
    return item
end

-- A source introduction has no standalone chapter endpoint. Only check for
-- content here; its nested titles and notes are not Scripture verses.
local function introduction(peek, array, value)
    local present = false
    array(function()
        valid(peek() == "{")
        present = true
        value(true)
    end, "manual")
    return present
end

-- Both standalone and nested chapters use the same verse and paragraph
-- conversion. Defer checking the chapter number until all fields are read:
-- a source may put its verses or editorial entries before the chapter ID.
local function readChapter(peek, object, array, value, tr, book, chapter)
    local fields, starts, items, seen = {}, {}, {}, {}
    local count, source = 0, chapter
    local function editorial()
        if peek() ~= "{" then return value(true) end
        local kind, start
        object(function(field)
            if field == "type" then kind = value()
            elseif field == "start" then start = value()
            else value(true) end
        end)
        if kind == "paragraph" and math.type(start) == "integer" and start > 0
            and not starts[start] and count < MAX_ROWS then
            starts[start], count = true, count + 1
        end
    end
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
                local item = verse(record)
                valid(not seen[item.id] and #items < MAX_ROWS)
                seen[item.id], items[#items + 1] = true, item
            end)
        elseif key == "editorial" and peek() == "[" then
            array(editorial, "manual")
        elseif key == "abbreviation" or key == "book_nr" or key == "book_name" or key == "chapter" then
            valid(fields[key] == nil)
            fields[key] = value()
        elseif key == "titles" or key == "introduction" then
            fields.intro = introduction(peek, array, value) or fields.intro
        else
            value(true)
        end
    end)
    local id = fields.chapter
    valid(math.type(id) == "integer" and id > 0 and (not source or id == source))
    if chapter or fields.abbreviation ~= nil then valid(fields.abbreviation == tr) end
    if chapter or fields.book_nr ~= nil then valid(tostring(fields.book_nr) == book) end
    valid(fields.verses and (#items > 0 or (not chapter and fields.intro)))
    for _, item in ipairs(items) do
        if starts[item.id] then item.paragraph = true end
    end
    -- Direct search hits may be saved before downloading a book index.
    if items[1] and text(fields.book_name) then items[1].bookName = fields.book_name end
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
        local id, identified, hasChapters, intro
        local chapters, seen, entries = {}, {}, 0
        local function readOne()
            entries = entries + 1
            valid(entries <= MAX_ROWS)
            local rows, ch = readChapter(peek, object, array, value, tr, id)
            valid(not seen[ch])
            seen[ch] = true
            if #rows == 0 then
                intro = true
                return
            end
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
            elseif key == "titles" or key == "introduction" then
                intro = introduction(peek, array, value) or intro
            else
                value(true)
            end
        end)
        valid(hasChapters and (#chapters > 0 or intro))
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
        valid(not seen[item.id] and #items < MAX_ROWS)
        seen[item.id], items[#items + 1] = true, item
    end

    if chapter then
        items = readChapter(peek, object, array, value, tr, book, chapter)
    elseif book then
        -- Some source books have an introduction and no standalone chapters.
        if peek() == "[" then
            array(function() error(INVALID, 0) end)
        else
            object(function(key)
                local id = tonumber(key)
                valid(math.type(id) == "integer" and id > 0)
                local fields = {}
                object(function(name)
                    if name == "chapter" or name == "abbreviation" or name == "book_nr" then
                        fields[name] = value()
                    else
                        value(true)
                    end
                end)
                valid(fields.chapter == id and fields.abbreviation == tr and tostring(fields.book_nr) == book)
                add({id = id})
            end)
        end
    elseif tr then
        object(function(key)
            local record = value()
            valid(type(record) == "table" and record.abbreviation == tr and text(record.name))
            valid(key:match("^[1-9]%d*$") and tostring(record.nr) == key)
            add({id = key, name = record.name})
        end)
        valid(#items > 0)
    else
        object(function(key)
            local record = value()
            valid(type(record) == "table" and record.abbreviation == key and text(record.translation))
            valid(#key <= 64 and key:match("^[a-z0-9_%-]+$"))
            add({
                id = key, name = record.translation,
                language = text(record.language) and record.language or record.lang or "",
                lang = text(record.lang) and record.lang or nil,
                license = text(record.distribution_license) and record.distribution_license or nil
            })
        end)
        valid(#items > 0)
    end
    valid(not peek())
    if not tr then
        table.sort(items, function(a, b)
            if a.language == b.language then return a.name < b.name end
            return a.language < b.language
        end)
    elseif not chapter then
        table.sort(items, function(a, b) return tonumber(a.id) < tonumber(b.id) end)
    end
    return items
end

return M
