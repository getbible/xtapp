-- A lock session has a fresh script, but shares the card with the reader.
package.path = "app/?.lua;" .. package.path
local ctx, g = require("tests.support").new()
local now = {valid=true,year=2026,month=12,day=25}
ctx.clock.now = function() return now end
ctx.lock = {net=true, reason="first"}
ctx.state.last = {tr="aov",book="1",ch=1,v=9}
ctx.budget.extend = function() return nil, "inactive" end
ctx.package.image = function() return {width=640,height=267} end
local function forbidden() error("Unexpected lock-screen side effect") end
ctx.invalidate, ctx.save_state = forbidden, forbidden
local marked, polyline = false, g.polyline
function g:polyline(points,opts)
    marked = true
    return polyline(self,points,opts)
end

local feed = "https://raw.githubusercontent.com/trueChristian/daily-scripture/refs/heads/master/README.json"
local api = "https://api.getbible.net/v2/kjv/"
ctx.responses[feed] = [[{"date":"2026-12-25","name":"John 1:1-2"}]]
ctx.responses[api.."books.json"] = [[{"43":{"nr":43,"name":"John","abbreviation":"kjv"}}]]
ctx.responses[api.."43/1.json"] = [[{"abbreviation":"kjv","book_nr":43,"chapter":1,
    "verses":[{"verse":1,"text":"First."},{"verse":2,"text":"Second."}]}]]
local function wake()
    local s = setmetatable({}, {__index=_G})
    assert(loadfile("app/lock.lua", "t", s))()
    s.on_load(ctx)
    return function(reference)
        marked = false
        s.on_draw(ctx,g)
        assert(g.texts[2]:find(reference,1,true), g.texts[2])
        return g.texts[1]
    end
end
local function quiet(reference)
    local request, after, write = ctx.net.request, ctx.after, ctx.storage.write
    ctx.net.request, ctx.after, ctx.storage.write = forbidden, forbidden, forbidden
    wake()(reference)
    ctx.net.request, ctx.after, ctx.storage.write = request, after, write
end

-- The host can draw immediately before the network preparation finishes.
local draw = wake()
draw("John 3:16")
ctx:drain()
assert(draw("John 1:1-2") == "First. Second.")
assert(ctx.requests == 3)
ctx.lock.reason = "timer"
now.hour = 12
quiet("John 1:1-2") -- Today's cache stays fresh even in a later retry window.
local saved = ctx.storage:read("daily-v1.json")

now.day, now.hour = 26, 0
ctx.lock.net = false
quiet("John 1:1-2")
ctx.lock.net, ctx.state.offline = true, true
quiet("John 1:1-2")
ctx.state.offline, now.valid = false, false
quiet("John 1:1-2")
now.valid = true
ctx.state.sleepMode = "favorite"
ctx.state.favorite = {tr="aov",text="My verse.",reference="Johannes 4:3"}
quiet("Johannes 4:3")
ctx.state.sleepMode = "daily"

-- An old feed at midnight must not become today's reading. The next
-- permitted window can retry; repeated locking must not keep waking Wi-Fi.
draw = wake()
ctx:drain()
draw("2026-12-25")
assert(ctx.requests == 4 and ctx.storage:read("daily-v1.json") == saved)
now.hour = 3
quiet("John 1:1-2")
now.hour = 4
ctx.responses[feed] = {ok=false, err="no_network"}
draw = wake()
ctx:drain()
draw("John 1:1-2")
assert(marked and ctx.requests == 5 and ctx.storage:read("daily-v1.json") == saved)
quiet("John 1:1-2")
assert(marked)

-- Simulate losing the preparation window after reading the feed, before
-- committing the private cache. The next session must still have yesterday.
now.hour = 8
ctx.responses[feed] = [[{"date":"2026-12-26","name":"John 1:2"}]]
draw = wake()
assert(ctx:tick())
require("domain.daily").cancel()
ctx:drain()
draw("John 1:1-2")
assert(ctx.storage:read("daily-v1.json") == saved)
quiet("John 1:1-2")

-- Even in the same clock slot, a new date gets its own attempt.
now.day = 27
ctx.responses[feed] = [[{"date":"2026-12-27","name":"John 1:2"}]]
draw = wake()
ctx:drain()
assert(draw("2026-12-27") == "Second.")
assert(not marked)
quiet("John 1:2")
assert(ctx.requests == 7 and ctx.state.last.tr == "aov" and ctx.state.last.v == 9)

-- Changing the translation in the same retry window must show only that
-- translation, and today's KJV coordinates avoid another feed request.
local aov = "https://api.getbible.net/v2/aov/"
ctx.responses[aov.."books.json"] = [[{"43":{"nr":43,"name":"Johannes","abbreviation":"aov"}}]]
ctx.responses[aov.."43/1.json"] = [[{"abbreviation":"aov","book_nr":43,"chapter":1,
    "verses":[{"verse":1,"text":"Eerste."},{"verse":2,"text":"Tweede."}]}]]
ctx.state.translation = "aov"
draw = wake()
assert(draw("AOV") ~= "Second.")
ctx:drain()
assert(draw("Johannes 1:2") == "Tweede.")
assert(ctx.requests == 9 and ctx.urls[8] == aov.."books.json" and ctx.urls[9] == aov.."43/1.json")
quiet("Johannes 1:2")
-- A timer wake can forbid radio use. A downloaded passage and today's
-- reference still suffice, with no HTTP requests or deferred work.
local net,after = ctx.net,ctx.after
for _,offline in ipairs({false,true}) do
    assert(ctx.storage:remove("daily-v1-aov.json"))
    ctx.state.offline,ctx.lock.net = offline,offline
    if not offline then ctx.net = nil end
    ctx.after = forbidden
    assert(wake()("Johannes 1:2") == "Tweede.")
    assert(not marked and ctx.requests == 9 and ctx.storage:read("daily-v1-aov.json"))
    ctx.net,ctx.after = net,after
end
ctx.state.offline = false
ctx.state.translation = "kjv"
quiet("John 1:2")
ctx.state.translation = "aov"
now.day = 28
ctx.responses[feed] = {ok=false, err="no_network"}
draw = wake()
ctx:drain()
assert(draw("Johannes 1:2") == "Tweede." and ctx.requests == 10)
quiet("2026-12-27")
ctx.state.sleepMode = "favorite"
ctx.state.favorite = {tr="kjv",text="My favorite.",reference="John 4:3"}
quiet("John 4:3")
assert(ctx.state.last.v == 9)
print("Networked lock refresh, language switching, stale and favorite readings passed")
