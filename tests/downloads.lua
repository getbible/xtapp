-- A tiny v2 Bible with both bulk and chapter endpoints. Record the actual
-- request order, including RANGE, so an unnecessary transfer fails the test.
package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
local Bible = require("domain.bible")
local Jobs = require("domain.jobs")
local root = "https://api.getbible.net/v2/"
local fresh = "translations.txt ab/books "
local first = [[{"chapter":1,"name":"Leviticus 1",
    "verses":[{"chapter":1,"verse":1,"name":"Leviticus 1:1","text":"First."}]}]]
local second = [[{"chapter":2,"name":"Leviticus 2","verses":[{"chapter":2,"verse":1,"text":"Second."}]}]]
local third = [[{"chapter":1,"name":"Numbers 1","verses":[{"chapter":1,"verse":1,"text":"Third."}]}]]
local lev = '{"nr":3,"name":"Leviticus","chapters":[' .. first .. ',' .. second .. ']}'
local num = '{"nr":4,"name":"Numbers","chapters":[' .. third .. ']}'
local function edition(data)
    return '{"abbreviation":"ab",' .. data:sub(2)
end
local function chapter(data)
    return edition('{"book_nr":3,' .. data:sub(2))
end

local function host()
    local ctx = Support.new()
    ctx.route = {}
    ctx.replies = {
        ["translations.txt"] = "abbreviation\ttranslation\tlanguage\tsha\nab\tSample\tEnglish\tabc123\n",
        ["ab/books"] = [[{"3":{"nr":3,"name":"Leviticus","abbreviation":"ab"},
            "4":{"nr":4,"name":"Numbers","abbreviation":"ab"}}]],
        -- Larger than the in-memory HTTP body limit. Both books must survive.
        ab = edition('{"books":[' .. lev .. ',' .. (" "):rep(140000) .. num .. ']}'),
        ["ab/3"] = edition(lev),
        ["ab/4"] = edition(num),
        ["ab/3/chapters"] = [[{"1":{"chapter":1,"abbreviation":"ab","book_nr":3},
            "2":{"chapter":2,"abbreviation":"ab","book_nr":3}}]],
        ["ab/3/1"] = chapter(first),
        ["ab/3/2"] = chapter(second),
    }
    local request = ctx.net.request
    function ctx.net:request(opts, receive)
        assert(opts.url:sub(1, #root) == root)
        local path = opts.url:sub(#root + 1):gsub("%.json$", "")
        local key = opts.headers and opts.headers.Range == "bytes=0-0" and "RANGE " .. path or path
        ctx.route[#ctx.route + 1] = key
        local reply = ctx.replies[key] or ctx.replies[path]
        if type(reply) == "function" then reply = reply() end
        ctx.responses[opts.url] = reply
        return request(self, opts, receive)
    end
    return ctx
end

local function download(ctx, book, expected, route)
    ctx.route = {}
    local calls, count, issue, progress = 0
    Jobs.download(ctx, "ab", book, function(result, err)
        calls, count, issue = calls + 1, result, err
    end, function(message) progress = message end)
    ctx:drain()
    local actual = table.concat(ctx.route, " ")
    assert(actual == route, "Expected " .. route .. ", got " .. actual)
    assert(calls == 1 and count == expected, issue or "Wrong number of downloaded chapters")
    if expected then
        assert(not issue and progress and #progress > 0, issue)
    else
        assert(issue and issue:find("io_error", 1, true), issue)
    end
    for name in pairs(ctx.files.data) do assert(not name:match("%.tmp$"), name) end
end

local function offline(ctx, total)
    -- Evict the in-memory index before checking what actually reached the card.
    Bible.downloaded(ctx, "other")
    assert(Bible.downloaded(ctx, "ab") == total)
    local before, seen = ctx.requests, 0
    local function check(book, expected)
        Bible.chapters(ctx, "ab", book, true, function(list, err, cached)
            assert(cached and #list == #expected, err)
            for i, chapterInfo in ipairs(list) do
                assert(chapterInfo.id == i)
                Bible.verses(ctx, "ab", book, i, true, function(rows, why, localCopy)
                    assert(localCopy and rows[1].text == expected[i], why)
                    assert(rows[1].id == 1 and not rows[1].name and not rows[1].strongs)
                    seen = seen + 1
                end)
            end
        end)
    end
    check("3", {"First.", "Second."})
    if total == 3 then check("4", {"Third."}) end
    ctx:drain()
    assert(seen == total and ctx.requests == before)
end

local ctx = host()
download(ctx, nil, 3, fresh .. "RANGE ab ab")
offline(ctx, 3)
download(ctx, nil, 3, "")

-- The user commonly opens a chapter before requesting the entire
-- translation. That first cached chapter should not preclude the bulk URL.
ctx = host()
Bible.translations(ctx, false, function(rows) assert(rows) end)
ctx:drain()
Bible.verses(ctx,"ab","3",1,false,function(rows) assert(rows) end)
ctx:drain()
download(ctx, nil, 3, "ab/books RANGE ab ab")
offline(ctx, 3)

ctx = host()
download(ctx, "3", 2, fresh .. "ab/3")
offline(ctx, 2)
download(ctx, "3", 2, "")
download(ctx, nil, 3, "ab/4")

-- Cancel a whole-Bible import between books. The padding keeps the parser
-- busy after the first book has committed its chapter list.
ctx = host()
Jobs.download(ctx, "ab", nil, function() error("Cancelled import returned") end, function() end)
while Bible.downloaded(ctx, "ab") < 2 do assert(ctx:tick()) end
assert(ctx:tick())
Jobs.cancel()
ctx:drain()
offline(ctx, 2)
download(ctx, nil, 3, "ab/4")

ctx = host()
ctx.replies["RANGE ab"] = {ok=true, status=200, headers={}}
download(ctx, nil, 3, fresh .. "RANGE ab ab/3 ab/4")
offline(ctx, 3)

-- A small compressed size does not establish that the saved JSON will fit.
ctx = host()
ctx.replies["RANGE ab"] = {ok=true, status=206, headers={["content-range"]="bytes 0-0/256", ["content-encoding"]="gzip"}}
download(ctx, nil, 3, fresh .. "RANGE ab ab/3 ab/4")

-- Exceed both the translation and first book limits by a single byte.
ctx = host()
ctx.replies.ab = (" "):rep(8388609)
ctx.replies["ab/3"] = ctx.replies.ab
download(ctx, nil, 3, fresh .. "RANGE ab ab/3 ab/3/chapters ab/3/1 ab/3/2 ab/4")
offline(ctx, 3)

-- A 404 on a book falls back to chapters. An SD failure on chapter two
-- stops immediately, leaving only that chapter to fetch on the next run.
local writeFailure = {ok=true, status=200, saved=false, err="io_error"}
ctx = host()
ctx.replies["ab/3"] = nil
ctx.replies["ab/3/2"] = writeFailure
download(ctx, "3", nil, fresh .. "ab/3 ab/3/chapters ab/3/1 ab/3/2")
assert(Bible.downloaded(ctx, "ab") == 1 and Bible.cached(ctx, "ab", "3", 1))
ctx.replies["ab/3/2"] = chapter(second)
download(ctx, "3", 2, "ab/3/2")
offline(ctx, 2)

-- Transport I/O gets two retries. A successful HTTP response with a failed
-- save is a disk error and must never trigger retries or smaller downloads.
local disconnected = {ok=false, err="io_error"}
ctx = host()
local attempts = 0
ctx.replies["ab/3"] = function()
    attempts = attempts + 1
    return attempts <= 2 and disconnected or edition(lev)
end
download(ctx, "3", 2, fresh .. "ab/3 ab/3 ab/3")
offline(ctx, 2)

ctx = host()
ctx.replies["ab/3"] = nil
ctx.replies["ab/3/1"] = disconnected
download(ctx, "3", nil, fresh .. "ab/3 ab/3/chapters ab/3/1 ab/3/1 ab/3/1")
assert(Bible.downloaded(ctx, "ab") == 0)

ctx = host()
ctx.replies["RANGE ab"] = {ok=true, status=200, headers={}}
ctx.replies["ab/3"] = writeFailure
download(ctx, nil, nil, fresh .. "RANGE ab ab/3")
assert(Bible.downloaded(ctx, "ab") == 0)
print("Bulk Bible and book downloads, chapter fallback, resumption and I/O failures passed")
