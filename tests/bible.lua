-- Run from the repository root with lua tests/bible.lua
package.path = "app/?.lua;" .. package.path
local Bible = require("domain.bible")
local ctx = require("tests.support").new()
local data = ctx.files.data
local root = "https://api.getbible.net/v2/"
local replies = setmetatable({}, {
    __newindex = function(_, path, body) ctx.responses[root .. path .. ".json"] = body end,
    __index = function(_, path) return ctx.responses[root .. path .. ".json"] end
})

local result, err, cached
local function capture(rows, reason, cache)
    result, err, cached = rows, reason, cache
end
local function request(method, ...)
    local args = {...}
    args[#args + 1] = capture
    result, err, cached = nil, nil, nil
    method(ctx, table.unpack(args))
    ctx:drain()
    assert(cached ~= nil)
    return result
end

ctx.responses[root .. "translations.txt"] = "sha\ttranslation\tabbreviation\tlanguage\r\n" ..
    "aa\tTest\tab\tZulu\r\nbb\tTest 2\ten\tEnglish\r\n"
replies["ab/books"] = [[{"1000000042":{"nr":1000000042,"name":"Other","abbreviation":"ab"},
    "43":{"nr":43,"name":"John","abbreviation":"ab"}}]]
replies["ab/43/chapters"] = [[{"7":{"abbreviation":"ab","chapter":7,"book_nr":43},
    "3":{"abbreviation":"ab","chapter":3,"book_nr":43}}]]
replies["ab/1000000042/chapters"] = "{}"
local prefix = '{"abbreviation":"ab","book_nr":43,"chapter":3,"editorial":[{"text":"'
-- Split an escaped quote exactly at the first block boundary. Ignore braces
-- and unrelated inner "verses" fields inside a large editorial object.
local editorial = string.rep("a", 32767 - #prefix) .. [=[\" ] } [,]=] .. string.rep("x", 224000)
replies["ab/43/3"] = prefix .. editorial .. [=[","verses":[{}]},{"type":"paragraph","start":16}],
    "verses":[{"chapter":3,"verse":16,"text":" Αρχή \\ 字.\n",
      "tokens":[{"lemma":{"strong":["G123","G42"]}},{"lemma":{"strong":["G123"]}}]}]}]=]
local catalog = request(Bible.translations, false)
assert(catalog[1].id == "en" and catalog[1].sha == "bb" and not catalog[1].license and not cached)
assert(request(Bible.translations, true)[2].language == "Zulu" and cached)
local books = request(Bible.books, "ab", false)
assert(books[1].id == "43" and books[2].id == "1000000042")
assert(#request(Bible.chapters, "ab", "1000000042", false) == 0)
local chapters = request(Bible.chapters, "ab", "43", false)
assert(#chapters == 2 and chapters[1].id == 3 and chapters[2].id == 7)

local function verses(chapter, offline)
    return request(Bible.verses, "ab", "43", chapter, offline)
end
ctx.net.busy = true
ctx:after(1, function() ctx.net.busy = nil end)
local first = verses(3, false)
assert(first, err)
assert(first[1].id == 16 and first[1].text == " Αρχή \\ 字.\n")
-- Only the plain text and verse ID are retained, even if more fields appear.
assert(not first[1].paragraph and not first[1].strongs)
assert(not data["gb-v2-download.tmp"] and Bible.downloaded(ctx, "ab") == 1)
local previous = ctx.requests
package.loaded["domain.bible"] = nil
Bible = require("domain.bible")
assert(Bible.cached(ctx, "ab", "43", 3) and not Bible.cached(ctx, "ab", "43", 7))
assert(verses(3, true)[1].text == first[1].text and cached)
assert(not verses(7, true) and err and ctx.requests == previous)

local original = data["gb-v2-ab.dat"]
data["gb-v2-ab.dat"] = original:sub(1, -2) .. "!"
assert(not verses(3, true) and err)
data["gb-v2-ab.dat"] = original
replies["ab/43/7"] = replies["ab/43/3"]
assert(not verses(7, false) and err and not Bible.cached(ctx, "ab", "43", 7))
replies["ab/43/7"] = {ok = true, status = 503, saved = false}
assert(not verses(7, false) and err:find("503"))
replies["ab/43/7"] = replies["ab/43/3"]:gsub('"chapter":3', '"chapter":7')
Bible.verses(ctx, "ab", "43", 7, false, function() error("Cancelled operation returned") end)
ctx:tick()
Bible.cancel()
ctx:drain()
assert(not data["gb-v2-download.tmp"] and not Bible.cached(ctx, "ab", "43", 7))

local append = ctx.files.append
function ctx.files:append(name, bytes)
    if name:match("%.idx$") then return nil, "io_error" end
    return append(self, name, bytes)
end
assert(verses(7, false) and err:find("io_error") and not Bible.cached(ctx, "ab", "43", 7))
ctx.files.append = append
data["gb-v2-ab.idx"] = data["gb-v2-ab.idx"] .. "\nv43.7 000"
assert(verses(7, false) and not err)
assert(Bible.downloaded(ctx, "ab") == 2)
assert(Bible.downloaded(ctx, "en") == 0 and Bible.downloaded(ctx, "ab") == 2)
assert(verses(7, true)[1].id == 16 and cached)
local saved = Bible.saved(ctx, "ab")
assert(#saved == 2 and saved[1].name == "John" and saved[2].ch == 7)
-- Resuming a completed book and searching it must stay offline, including
-- progress updates in the reader's current language.
local jobs = require("domain.jobs")
require("domain.i18n").select(ctx, "aov")
local progress, before = nil, ctx.requests
local function show(message) progress = message end
jobs.download(ctx, "ab", "43", capture, show)
ctx:drain()
assert(result == 2 and progress:find("Boeke") and progress:find("Hoofstukke"))
jobs.search(ctx, "ab", "Αρχή", nil, capture, show)
ctx:drain()
assert(#result == 2 and progress:find("Resultate") and ctx.requests == before)
assert(Bible.remove(ctx, "ab") and Bible.downloaded(ctx, "ab") == 0)
assert(not verses(3, true))
assert(not request(Bible.books, "../bad", false) and err)

-- Preview chapters are read-only offline. V2 downloads and removal must
-- never append to or delete the old version's files.
local old = [[ [{"id":1,"text":"One","paragraph":true,"strongs":["G1"]},{"id":3,"text":"Three"}] ]]
data["gb-v3-old.dat"] = old
data["gb-v3-old.idx"] = "\nv1.1 0 " .. #old .. " " .. ctx.hash:crc32(old) .. "!"
local existing = request(Bible.verses, "old", "1", 1, true)
assert(cached and existing[2].id == 3 and existing[2].text == "Three")
replies["old/1/2"] = [[{"abbreviation":"old","book_nr":1,"chapter":2,
    "verses":[{"verse":2,"text":"Two"},{"verse":9,"text":"Nine"}]}]]
assert(request(Bible.verses, "old", "1", 2, false)[2].id == 9)
assert(data["gb-v2-old.idx"] and data["gb-v2-old.dat"] and data["gb-v3-old.dat"] == old)
assert(Bible.downloaded(ctx, "ab") == 0 and Bible.downloaded(ctx, "old") == 1)
assert(request(Bible.verses, "old", "1", 2, true)[2].text == "Nine" and cached)
assert(request(Bible.verses, "old", "1", 1, true)[2].text == "Three" and cached)
assert(Bible.remove(ctx, "old") and not data["gb-v2-old.idx"] and not data["gb-v2-old.dat"])
assert(data["gb-v3-old.idx"] and data["gb-v3-old.dat"] == old)

-- A search hit can precede a book catalogue. Exercise a negative signed
-- CRC from the device API, then reload that record without networking.
local crc = ctx.hash.crc32
function ctx.hash:crc32() return -2147483647 end
replies["direct/43/3"] = [[{"abbreviation":"direct","book_nr":43,"book_name":"Johannes",
    "chapter":3,"verses":[{"verse":16,"text":"Hello"}]}]]
assert(request(Bible.verses, "direct", "43", 3, false))
assert(data["gb-v2-direct.idx"]:match(" %-%d+!"))
assert(Bible.downloaded(ctx, "ab") == 0)
local direct = Bible.saved(ctx, "direct")
assert(#direct == 1 and direct[1].book == "43" and direct[1].name == "Johannes" and direct[1].ch == 3)
ctx.hash.crc32 = crc

-- Enough chapters for a full translation, even with a 512-file card quota.
for book = 1, 60 do
    for chapter = 1, 20 do
        local path = "full/" .. book .. "/" .. chapter
        replies[path] = string.format(
            '{"abbreviation":"full","book_nr":%d,"chapter":%d,"verses":[{"verse":1,"text":"%s"}]}',
            book, chapter, path)
        assert(request(Bible.verses, "full", tostring(book), chapter, false) and not err)
        replies[path] = nil
    end
end
assert(Bible.downloaded(ctx, "full") == 1200)
assert(Bible.downloaded(ctx, "ab") == 0)
assert(Bible.downloaded(ctx, "full") == 1200)
assert(request(Bible.verses, "full", "60", 20, true)[1].text == "full/60/20")
local all = Bible.saved(ctx, "full")
assert(#all == 1200 and all[21].book == "2" and all[21].ch == 1 and all[1200].book == "60")
print("Bible v2, streaming and offline cache passed")
