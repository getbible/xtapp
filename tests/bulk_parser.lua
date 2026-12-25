-- Run from the repository root with lua tests/bulk_parser.lua
package.path = "app/?.lua;" .. package.path
local parser = require("domain.bible_json")
local ctx = require("tests.support").new()
local lev = {id = "3", name = "Leviticus"}
local num = {id = "4", name = "Numbers"}
local first = [=[{"chapter":8,"verses":[
    {"chapter":8,"verse":1,"text":"One","paragraph":true,
     "tokens":[{"lemma":{"strong":["H03068","H01696"]}},{"lemma":{"strong":["H03068"]}}]},
    {"verse":18,"text":"Eighteen"}],
    "editorial":[{"start":18,"type":"paragraph"}]}]=]
local second = [[{"verses":[{"verse":4,"chapter":6,"text":"Four"}],"chapter":6}]]
local intro = [[{"chapter":7,"verses":[],"titles":[{"text":"Introduction"}]}]]
local function book(body)
    return '{"abbreviation":"kjv","nr":3,"name":"Leviticus","chapters":[' .. body .. ']}'
end
local function translation(body)
    return '{"abbreviation":"kjv","books":[' .. body .. ']}'
end

local chapters, books, yields
local function run(body, whole, expected)
    ctx.files.data.sample = body
    chapters, books, yields = {}, {}, 0
    local function chapter(id, ch, rows)
        chapters[#chapters + 1] = {book = id, ch = ch, rows = rows}
    end
    local function complete(id, index)
        books[#books + 1] = {book = id, index = index}
    end
    local task = coroutine.create(function()
        return parser.bulk(ctx, "sample", #body, "kjv", expected or {lev}, whole, chapter, complete)
    end)
    while true do
        local ok, result = coroutine.resume(task)
        if not ok then return nil, result end
        if coroutine.status(task) == "dead" then return result end
        yields = yields + 1
    end
end

assert(run(book(first .. "," .. intro .. "," .. second), false) == 2)
assert(yields == 2 and #chapters == 2 and #books == 1)
assert(chapters[1].book == "3" and chapters[1].ch == 8 and chapters[2].ch == 6)
local rows = chapters[1].rows
assert(rows[1].bookName == "Leviticus" and rows[1].paragraph)
assert(table.concat(rows[1].strongs, ",") == "H03068,H01696")
assert(rows[2].id == 18 and rows[2].paragraph)
local index = books[1].index
assert(books[1].book == "3" and #index == 2 and index[1].id == 6 and index[2].id == 8)

-- A translation can contain large unused editorial data and introductory
-- books. The markers inside these strings must never become chapter data.
local padding = [=[{"text":"\" [ { \"chapters\" ] } ]=] .. ("x"):rep(210000) .. '"}'
local nested = '{"nr":3,"titles":[' .. padding .. '],"chapters":[' .. first .. ']}'
local other = [[{"nr":4,"chapters":[],"introduction":[{"text":"Foreword"}]}]]
local body = translation(nested .. "," .. other)
assert(run(body, true, {num, lev}) == 1)
assert(yields == #body // 32768 + 1 and #books == 2 and #chapters == 1)
assert(books[2].book == "4" and #books[2].index == 0)
assert(chapters[1].rows[2].paragraph and chapters[1].rows[1].strongs[1] == "H03068")

local function reject(json, whole, expected, saved, complete)
    local total, err = run(json, whole, expected)
    assert(not total and err == "Invalid Bible response", err)
    assert(#chapters == (saved or 0) and #books == (complete or 0))
end

-- No write at all until both translation and source book are known.
local raw = '{"nr":3,"chapters":[' .. first .. ']}'
reject(raw, false)
reject(book(first):gsub("kjv", "aov"), false)
reject(book(first), false, {num})
reject(book(first), false, {lev, num})
reject(book(first), false, {lev, lev})
reject('{"nr":3,"chapters":[' .. first .. '],"abbreviation":"kjv"}', false)
reject('{"abbreviation":"kjv","chapters":[' .. first .. '],"nr":3}', false)
reject('{"books":[' .. raw .. '],"abbreviation":"kjv"}', true)
reject(translation(raw):gsub("kjv", "aov"), true)
reject(translation(raw), true, {num})
reject(translation(raw), true, {lev, lev})
reject(book(first:gsub('"chapter":8', '"chapter":9', 1)), false)
reject(book(first:gsub('"verse":18', '"verse":1')), false)
reject(book(first:gsub('"text":"One"', '"text":""')), false)
reject(book('{"chapter":1,"verses":[]}'), false)
reject(book('{"chapter":1,"titles":[{"text":"Title"}]}'), false)
reject(book(""), false)

-- Valid chapters can be kept on interruption, but a partial book never
-- publishes an index. A completed book remains usable if a later one fails.
reject(book(first .. "," .. first), false, nil, 1)
reject(book(first .. "," .. second):sub(1, -5), false, nil, 1)
reject(book(first) .. "!", false, nil, 1)
reject(translation(raw .. "," .. raw), true, nil, 1, 1)
reject(translation(raw), true, {lev, num}, 1, 1)
reject(translation(raw .. ',{"nr":4,"chapters":[]}'), true, {lev, num}, 1, 1)
print("Bulk Bible streaming, source validation, introductions and incomplete imports passed")
