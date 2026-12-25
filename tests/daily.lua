package.path = "app/?.lua;" .. package.path
local daily = require("domain.daily")
local ctx = require("tests.support").new()
local now = {valid=true, year=2026, month=12, day=25}
ctx.clock = {now=function() return now end}
local feed = "https://raw.githubusercontent.com/trueChristian/daily-scripture/refs/heads/master/README.json"
local api = "https://api.getbible.net/v3/kjv/"
ctx.responses[feed] = [[{
    "date":"Friday 25-December, 2026", "book":"1 Timothy", "chapter":"1", "verse":"5-6",
    "getbible":"https://getbible.life/kjv/1 Timothy/1/5-6",
    "name":"1 Timothy 1:5-6",
    "scripture":[{"nr":"5","text":"Ignore this feed text"},{"nr":"6","text":"And this"}]
}]]
ctx.responses[api .. "books.json"] = [[{"54":{"abbreviation":"kjv","nr":54,"name":"1 Timothy"}}]]
ctx.responses[api .. "54/1.json"] = [[{
    "abbreviation":"kjv","book_nr":54,"book_name":"1 Timothy","chapter":1,
    "verses":[{"verse":1,"text":"Opening"},{"verse":5,"text":"First."},
              {"verse":6,"text":"Second."},{"verse":7,"text":"Next."}]
}]]

local function fetch(offline, tr)
    local data, err, count = nil, nil, 0
    daily.fetch(ctx, offline, function(result, reason)
        data, err, count = result, reason, count + 1
    end, tr)
    ctx:drain()
    assert(count == 1)
    return data, err
end

-- Preserve multiple rows, disjoint ranges, path aliases and chapter scope.
local multiple = assert(daily.parse(ctx, {
    date="2026-12-25", reference="John 3:16 – 18, 20; 4:1, 2",
    verses={"3:16", "3:22", "4:2"}, scripture={{nr=21,chapter_nr=3},{nr=19,chapter=4}}
}))
assert(multiple.name == "John" and multiple.ch == 3)
assert(table.concat(multiple.ids,",") == "16,17,18,20,21,22")
local linked = assert(daily.parse(ctx, {date="25 Dec 2026",
    link="https://getbible.life/kjv/1%20Timothy/1/5",scripture={{nr=5},{nr=7}}}))
assert(linked.name == "1 Timothy" and table.concat(linked.ids,",") == "5,7")
for _, bad in ipairs({"0-2","7-4","5-999999999"}) do
    assert(not daily.parse(ctx, {date="2026-12-25",name="John 3:16",verses=bad}))
end

assert(not fetch(true) and ctx.requests == 0)
ctx.net.busy = true
ctx:after(1, function() ctx.net.busy = nil end)
local today, err = fetch(false)
assert(today and today.tr == "kjv" and not err and ctx.requests == 3)
assert(today.reference == "1 Timothy 1:5-6" and today.date == 20261225)
assert(today.text == "First. Second." and today.firstText == "First.")
assert(today.firstReference == "1 Timothy 1:5" and today.v == 5 and today.book == "54")
assert(#today.verses == 4 and table.concat(today.ids,",") == "5,6")
assert(fetch(false).reference == today.reference and fetch(true).date == today.date)
assert(ctx.requests == 3)
-- A separate sleep session only needs private storage and JSON support.
local saved = daily.saved({storage=ctx.storage,json=ctx.json})
assert(saved.text == today.text and saved.firstReference == today.firstReference)

now.day = 26
assert(not fetch(true) and ctx.requests == 3)
local stale, reason = fetch(false)
assert(not stale and reason == "Daily Scripture is out of date.")
assert(daily.saved(ctx).date == 20261225)
ctx.responses[feed] = {ok=true,status=503,body=""}
assert(not fetch(false))
ctx.responses[feed] = [[{"date":"2026-12-26","reference":"1 Timothy 1:5-8"}]]
assert(not fetch(false) and daily.saved(ctx).date == 20261225)
ctx.responses[feed] = [[{"date":"2026-12-26","reference":"1 Timothy 1:5,7"}]]
ctx.storage.failWrite = true
local readable, warning = fetch(false)
assert(readable.reference == "1 Timothy 1:5,7" and readable.text == "First. Next." and warning)
assert(daily.saved(ctx).date == 20261225)
ctx.storage.failWrite = nil
assert(fetch(false).date == 20261226 and fetch(true).text == "First. Next.")
now.valid = false
assert(not fetch(false))
now.valid = true

-- Cancel once during the feed request and once during the v3 request.
now.day = 27
ctx.responses[feed] = [[{"date":"2026-12-27","reference":"1 Timothy 2:1"}]]
local function unexpected() error("Cancelled daily request returned") end
for stage = 1, 2 do
    daily.fetch(ctx,false,unexpected)
    if stage == 2 then assert(ctx:tick()) end
    daily.cancel()
    ctx:drain()
    assert(not ctx.net.busy and daily.saved(ctx).date == 20261226)
end
ctx.storage.data["daily-v1.json"] = "{"
assert(not daily.saved(ctx))

-- A fresh installation in another language needs the English catalogue to
-- map the feed's name but must never download the English chapter.
local aov = "https://api.getbible.net/v3/aov/"
local responses = ctx.responses
ctx = require("tests.support").new()
ctx.clock.now = function() return now end
ctx.responses[feed] = [[{"date":"2026-12-27","name":"1 Timothy 1:5-6"}]]
ctx.responses[api.."books.json"] = responses[api.."books.json"]
ctx.responses[aov.."books.json"] = [[{"54":{"abbreviation":"aov","nr":54,"name":"1 Timótheüs"}}]]
ctx.responses[aov.."54/1.json"] = [[{
    "abbreviation":"aov","book_nr":54,"chapter":1,
    "verses":[{"verse":5,"text":"Eerste."},{"verse":6,"text":"Tweede."}]
}]]
local translated = assert(fetch(false, "aov"))
assert(translated.tr == "aov" and translated.reference == "1 Timótheüs 1:5-6")
assert(translated.firstText == "Eerste." and translated.text == "Eerste. Tweede.")
assert(ctx.requests == 4 and ctx.urls[2] == api.."books.json"
    and ctx.urls[3] == aov.."books.json" and ctx.urls[4] == aov.."54/1.json")
assert(fetch(true, "aov").text == translated.text and not daily.saved(ctx))
local privateAov = ctx.storage.data["daily-v1-aov.json"]
ctx.storage.data["daily-v1.json"] = privateAov
assert(not daily.saved(ctx, "kjv"))
ctx.responses[api.."54/1.json"] = responses[api.."54/1.json"]
local english = assert(fetch(false))
assert(english.tr == "kjv" and english.text == today.text)

-- A KJV file from a previous version has no translation field. Reuse
-- only its coordinates to read an already downloaded translation offline.
local legacy = ctx.json:decode(ctx.storage.data["daily-v1.json"])
legacy.tr = nil
ctx.storage.data["daily-v1.json"] = ctx.json:encode(legacy)
ctx.storage.data["daily-v1-aov.json"] = ctx.storage.data["daily-v1.json"]
assert(not daily.saved(ctx, "aov") and daily.saved(ctx).tr == "kjv")
local requests = ctx.requests
local localCopy = assert(fetch(true, "aov"))
assert(localCopy.tr == "aov" and localCopy.text == translated.text)
assert(localCopy.reference == translated.reference and localCopy.firstReference == "1 Timótheüs 1:5")
assert(daily.saved(ctx).text == english.text and daily.saved(ctx, "aov").text == localCopy.text)
assert(not fetch(true, "web") and not fetch(false, "../kjv"))
assert(not daily.saved(ctx, "AOV") and ctx.requests == requests)
assert(not daily.saved(ctx, string.rep("x", 64))) -- Private filename stays within 64 bytes.

-- A stale reference or a missing verse must leave the old passage intact.
now.day = 28
assert(not fetch(true, "aov") and ctx.requests == requests)
ctx.responses[feed] = [[{"date":"2026-12-28","name":"1 Timothy 1:5-7"}]]
assert(not fetch(false, "aov"))
assert(daily.saved(ctx, "aov").date == 20261227 and daily.saved(ctx).date == 20261227)
print("Daily Scripture selection, translations, offline reuse, cancellation and stale dates passed")
