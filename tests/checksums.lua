-- A week is measured from the last successful check, including across restarts.
package.path = "app/?.lua;" .. package.path
local ctx = require("tests.support").new()
local root, week = "https://api.getbible.net/v2/", 7 * 86400
local list, first = root.."translations.txt", root.."ab/1/1.json"
local clock = {valid=true, epoch_sec=1798000000}
ctx.clock.now = function() return clock end
local function catalog(revision)
    return "abbreviation\ttranslation\tlanguage\tsha\nab\tSample\tEnglish\t" .. revision:rep(40) ..
        "\nxy\tOther\tEnglish\t" .. ("c"):rep(40) .. "\n"
end
ctx.responses[list] = catalog("a")
ctx.responses[first] = [[{"abbreviation":"ab","book_nr":1,"chapter":1,"verses":[{"verse":1,"text":"Old"}]}]]
ctx.responses[root.."xy/1/1.json"] = ctx.responses[first]:gsub('"ab"', '"xy"')
ctx.responses[root.."ab/books.json"] = [[{"1":{"abbreviation":"ab","nr":1,"name":"Genesis"}}]]
ctx.responses[root.."ab/1.json"] = [[{"abbreviation":"ab","nr":1,"chapters":[
    {"chapter":1,"verses":[{"verse":1,"text":"Old"}]},
    {"chapter":2,"verses":[{"verse":1,"text":"Two"}]},
    {"chapter":3,"verses":[{"verse":1,"text":"Three"}]}]}]]
local B, J
local function restart()
    package.loaded["domain.bible"], package.loaded["domain.jobs"] = nil, nil
    B, J = require("domain.bible"), require("domain.jobs")
end
local function run(fn)
    local result
    fn(function(rows, err)
        assert(not result and rows and not err, err)
        result = rows
    end)
    ctx:drain()
    return assert(result)
end
local function read(offline, tr, ch)
    return run(function(done) B.verses(ctx, tr or "ab", "1", ch or 1, offline, done) end)[1].text
end
local function download()
    assert(run(function(done) J.download(ctx, "ab", "1", done, function() end) end) == 3)
end
restart()
download()
assert(ctx.requests == 3)
assert(read(false, "xy") == "Old" and ctx.requests == 4)
local data = ctx.files.data
local index, content = data["gb-v2-ab.idx"], data["gb-v2-ab.dat"]
restart()
clock.epoch_sec = clock.epoch_sec + week - 1
assert(read(false) == "Old" and ctx.requests == 4)
clock.epoch_sec = clock.epoch_sec + 1
assert(read(true) == "Old")
ctx.lock = {}
assert(read(false) == "Old")
ctx.lock, clock.valid = nil, false
assert(read(false) == "Old" and ctx.requests == 4)
clock.valid = true
assert(read(false) == "Old" and ctx.requests == 5 and ctx.urls[5] == list)
assert(data["gb-v2-ab.idx"] == index and data["gb-v2-ab.dat"] == content)
restart()
assert(read(false) == "Old" and ctx.requests == 5)

-- Cancel and fail a due check. Neither advances the timestamp or erases data.
clock.epoch_sec = clock.epoch_sec + week
local saved = data["gb-v2-catalog.json"]
B.verses(ctx, "ab", "1", 1, false, function() error("Cancelled check returned") end)
B.cancel()
ctx:drain()
ctx.responses[list] = {ok=false, err="timeout"}
assert(read(false) == "Old" and read(false) == "Old" and ctx.requests == 7)
assert(data["gb-v2-catalog.json"] == saved)

-- A new revision marks just this translation for lazy replacement. A failed
-- chapter transfer leaves its old version readable, even after restart.
restart()
ctx.responses[list] = catalog("b")
ctx.responses[first] = "broken"
assert(read(false) == "Old" and ctx.requests == 9)
assert(ctx.urls[8] == list and ctx.urls[9] == first)
assert(read(false,"xy") == "Old" and read(true) == "Old" and ctx.requests == 9)
assert(B.cached(ctx,"ab","1",1) and not B.cached(ctx,"ab","1",1,true))
restart()
ctx.responses[first] = [[{"abbreviation":"ab","book_nr":1,"chapter":1,"verses":[{"verse":1,"text":"New"}]}]]
assert(read(false) == "New" and ctx.requests == 10)
assert(read(true,"ab",2) == "Two" and not B.cached(ctx,"ab","1",2,true))

-- A changed book refreshes in one transfer, including its chapter index.
clock.epoch_sec = clock.epoch_sec + week
ctx.responses[list] = catalog("d")
local book = root.."ab/1.json"
ctx.responses[book] = ctx.responses[book]:gsub("Old","New"):gsub("Two","Revised")
download()
assert(ctx.requests == 13 and ctx.urls[13] == book)
restart()
download()
assert(read(false) == "New" and read(true, "ab", 2) == "Revised" and ctx.requests == 13)
assert(B.downloaded(ctx,"ab")==3)
print("Weekly v2 revision checks, offline retention, cancellation and bulk refresh passed")
