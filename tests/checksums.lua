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
local books, book, chapters = root.."ab/books.json", root.."ab/1.json", root.."ab/2/chapters.json"
local function inventory(one, two)
    ctx.responses[books] = string.format([[{
        "1":{"abbreviation":"ab","nr":1,"name":"Genesis","sha":"%s"},
        "2":{"abbreviation":"ab","nr":2,"name":"Exodus","sha":"%s"}
    }]],one:rep(40),two:rep(40))
end
inventory("1","2")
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
local wifi = false
ctx.device = {radios=function() return {wifi_connected=wifi} end}
assert(read(false) == "Old" and ctx.requests == 4)
wifi = true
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

-- A changed translation with identical book hashes stops at books.json.
restart()
ctx.responses[list] = catalog("b")
assert(read(false) == "Old" and ctx.requests == 9)
assert(ctx.urls[8] == list and ctx.urls[9] == books)
assert(read(false,"xy") == "Old" and read(true) == "Old" and ctx.requests == 9)

-- Failed book refreshes keep the old chapters. A disconnected restart
-- must not try to fetch even a book already known to have changed.
clock.epoch_sec = clock.epoch_sec + week
ctx.responses[list] = catalog("d")
inventory("3","2")
local initial = ctx.responses[book]
ctx.responses[book] = "broken"
assert(read(false) == "Old" and ctx.requests == 12 and ctx.urls[12] == book)
assert(B.cached(ctx,"ab","1",1) and not B.cached(ctx,"ab","1",1,true))
restart()
wifi = false
clock.epoch_sec = clock.epoch_sec + 26 * week
assert(read(false) == "Old" and read(false,"ab",2) == "Two" and ctx.requests == 12)
wifi = true
ctx.responses[book] = initial:gsub("Old","New"):gsub("Two","Revised")
assert(read(false) == "New" and ctx.requests == 14 and ctx.urls[14] == book)
restart()
download()
assert(read(false) == "New" and read(true,"ab",2) == "Revised" and ctx.requests == 14)

-- Individually cached chapters have hashes. Check just the changed book's
-- chapter list, then replace just its changed chapter.
local function chapterList(second)
    ctx.responses[chapters] = string.format([[{
        "1":{"abbreviation":"ab","book_nr":2,"chapter":1,"sha":"%s"},
        "2":{"abbreviation":"ab","book_nr":2,"chapter":2,"sha":"%s"}
    }]],("a"):rep(40),second:rep(40))
end
local function exodus(ch)
    return run(function(done) B.verses(ctx,"ab","2",ch,false,done) end)[1].text
end
local second = root.."ab/2/2.json"
ctx.responses[root.."ab/2/1.json"] = ctx.responses[first]:gsub('"book_nr":1','"book_nr":2')
ctx.responses[second] = [[{"abbreviation":"ab","book_nr":2,"chapter":2,"verses":[{"verse":1,"text":"Saved"}]}]]
chapterList("b")
run(function(done) B.chapters(ctx,"ab","2",false,done) end)
assert(exodus(1) == "Old" and exodus(2) == "Saved" and ctx.requests == 17)
restart()
clock.epoch_sec = clock.epoch_sec + week
ctx.responses[list] = catalog("e")
inventory("3","4")
chapterList("c")
assert(read(false) == "New" and ctx.requests == 19 and ctx.urls[19] == books)
assert(exodus(1) == "Old" and ctx.requests == 20 and ctx.urls[20] == chapters)
local updated = ctx.responses[second]:gsub("Saved","Updated")
ctx.responses[second] = "broken"
assert(exodus(2) == "Saved" and ctx.requests == 21 and ctx.urls[21] == second)
restart()
ctx.responses[second] = updated
assert(exodus(2) == "Updated" and ctx.requests == 22 and ctx.urls[22] == second)

-- Repeating Download translation updates the changed first book only.
clock.epoch_sec = clock.epoch_sec + week
ctx.responses[list] = catalog("f")
inventory("5","4")
ctx.responses[book] = initial:gsub("Old","Current")
local function full()
    assert(run(function(done) J.download(ctx, "ab", nil, done, function() end) end) == 5)
end
full()
assert(ctx.requests == 25 and ctx.urls[25] == book)
restart()
full()
assert(read(false) == "Current" and exodus(2) == "Updated" and ctx.requests == 25)
assert(B.downloaded(ctx,"ab")==5)
print("Weekly translation, book and chapter revisions, disconnected restarts and selective updates passed")
