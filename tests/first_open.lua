-- Drive the same lifecycle and key phases as a reader with a valid clock.
package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
dofile("app/index.lua")

local feed = "https://raw.githubusercontent.com/trueChristian/daily-scripture/refs/heads/master/README.json"
local api = "https://api.getbible.net/v2/kjv/"
local today = {valid=true, year=2026, month=12, day=25}
local ctx, g
local function fresh()
    ctx, g = Support.new()
    function ctx.clock:now() return today end
end

local function render(expected)
    ctx:drain()
    on_draw(ctx, g)
    local text = table.concat(g.texts, "\n")
    if expected then assert(text:find(expected,1,true), "Expected " .. expected .. " in " .. text) end
    return text
end

local function press(key, expected)
    -- A cached screen may open synchronously before the initiating key is released.
    on_input(ctx, {type="key", key=key, phase="down"})
    on_input(ctx, {type="key", key=key, phase="up"})
    return render(expected)
end

local function sleepMenu()
    press("back", "Books and chapters")
    for _=1,8 do press("down") end
    press("ok", "Settings")
    press("down", "Font")
    press("down")
    press("down")
    return press("ok", "Preview")
end

-- Failed first sync and an explicitly offline installation both have a
-- usable starter passage. Only the offline preference prevents HTTP.
for _, offline in ipairs({false, true}) do
    fresh()
    ctx.state.offline = offline
    ctx.responses[feed] = {ok=false, err="no_network"}
    on_load(ctx)
    render("Nicodemus")
    press("ok","John 3:1")
    assert(ctx.requests == (offline and 0 or 1))
    on_leave(ctx)
    assert(ctx.state.last.pendingDaily)
end

-- An untouched starter must not become a permanent reading position.
-- Simulate a saved network with a sleeping radio, then exit mid-request.
ctx.device = {radios=function() return {wifi_connected=false} end}
ctx.state.offline = false
on_load(ctx)
assert(ctx.requests == 1 and ctx.urls[1] == feed)
on_leave(ctx)
ctx:drain()
assert(ctx.state.last.pendingDaily and not ctx.net.busy)
ctx.responses[feed] = [[{"date":"2026-12-25","name":"John 3:16"}]]
ctx.responses[api.."books.json"] = [[{"43":{"nr":43,"name":"John","abbreviation":"kjv"}}]]
ctx.responses[api.."43/3.json"] = [[{"abbreviation":"kjv","book_nr":43,"chapter":3,
    "verses":[{"verse":16,"text":"Reconnected."}]}]]
on_load(ctx)
render("Reconnected.")
on_leave(ctx)
assert(ctx.state.last.v == 16 and not ctx.state.last.pendingDaily)

-- Navigating within John 3 makes that position intentional, even offline.
fresh()
ctx.state.offline = true
on_load(ctx)
render("Nicodemus")
press("down")
on_leave(ctx)
ctx.state.offline = false
on_load(ctx)
render("Nicodemus")
press("ok","John 3:2")
assert(ctx.requests == 0)
on_leave(ctx)

fresh()
local enabled, requested = false, false
ctx.lockscreen = {}
function ctx.lockscreen:is_default() return enabled end
function ctx.lockscreen:set_default() requested = true end
function ctx.lockscreen:clear_default() enabled = false end
local icon = ctx.package.image
function ctx.package:image(name)
    if name == "galilee" or name == "bethlehem" or name == "olives" then
        return {width=640, height=267}
    end
    return icon(self, name)
end
ctx.responses[feed] = [[{"date":"Friday 25-December, 2026","name":"1 Timothy 1:5-6",
    "scripture":[{"nr":5,"text":"Untrusted feed wording"}]}]]
ctx.responses[api.."books.json"] = [[{"54":{"nr":54,"name":"1 Timothy","abbreviation":"kjv"}}]]
ctx.responses[api.."54/1.json"] = [[{"abbreviation":"kjv","book_nr":54,"chapter":1,"verses":[
    {"verse":1,"text":"Chapter opening."},{"verse":5,"text":"First selection."},
    {"verse":6,"text":"Second selection."},{"verse":7,"text":"My reading position."}]}]]
on_load(ctx)
local text = render("First selection.")
assert(text:find("Second selection.",1,true) and not text:find("Untrusted",1,true))
assert(ctx.requests == 3)
press("ok", "1 Timothy 1:5")
press("back")
press("down")
press("down")
press("ok", "1 Timothy 1:7")
press("back")
on_leave(ctx)
assert(ctx.state.last.v == 7 and ctx.state.translation == "kjv" and ctx:save_state())

-- Restoring a saved location takes precedence over the initial daily reading.
on_load(ctx)
render("1 Timothy 1")
press("ok", "1 Timothy 1:7")
press("back")
assert(sleepMenu():find("Enable",1,true))
press("ok", "1 Timothy 1:5-6")
press("back", "Preview")
press("down")
press("ok")
assert(requested and not enabled, "The firmware must confirm the request")
enabled = true
on_resume(ctx)
render("Disable")
assert(ctx.requests == 3)
on_leave(ctx)

-- Tomorrow's foreground refresh changes only the sleep screen. It must not
-- move the reader's cursor to the new chapter, even when HTTP succeeds.
today.day = 26
ctx.responses[feed] = [[{"date":"2026-12-26","name":"1 Timothy 2:1"}]]
ctx.responses[api.."54/2.json"] = [[{"abbreviation":"kjv","book_nr":54,"chapter":2,
    "verses":[{"verse":1,"text":"New day."}]}]]
on_load(ctx)
render("My reading position.")
assert(ctx.requests == 5)
press("ok", "1 Timothy 1:7")
press("back")
sleepMenu()
assert(press("ok", "New day."):find("1 Timothy 2:1",1,true))
press("back", "Preview")
press("down")
press("ok", "Enable")
assert(not enabled and ctx.requests == 5)
on_leave(ctx)
assert(ctx.state.last.ch == 1 and ctx.state.last.v == 7)
print("First launch, offline fallback, reading position and sleep screen refresh passed")

-- Store only the chosen public verse. Favorite mode must never show the
-- daily date, the user's annotation or the text of an unrelated reading.
on_load(ctx)
render("My reading position.")
press("ok","Set as favorite")
for _=1,6 do press("down") end
press("ok","Show on sleep screen")
assert(ctx.state.favorite.reference == "1 Timothy 1:7" and ctx.state.favorite.tr == "kjv")
assert(ctx.state.favorite.text == "My reading position." and not ctx.state.favorite.date)
press("down")
press("down")
press("ok","Favorite verse")
press("down")
press("ok","Favorite verse")
assert(ctx.state.sleepMode == "favorite")
local content = press("ok","My reading position.")
assert(not content:find("2026",1,true))
press("back")
on_leave(ctx)
enabled = true
today.day = 27
on_load(ctx)
render("My reading position.")
sleepMenu()
press("ok", "1 Timothy 1:7")
assert(ctx.requests == 5, "Favorite mode fetched daily content")
press("back")
press("down")
press("down")
press("ok")
press("up")
press("ok","Daily verse")
assert(ctx.state.sleepMode == "daily" and ctx.state.favorite.reference == "1 Timothy 1:7")
ctx.state.offline = true
local old = press("ok","New day.")
assert(old:find("2026-12-26",1,true) and not old:find("2026-12-27",1,true))
assert(ctx.requests == 6)
press("back")
press("back")
press("back")
press("back")
-- Choosing Favorite without a prior selection explicitly offers this verse.
ctx.state.favorite = nil
sleepMenu()
press("down")
press("down")
press("ok","No favorite yet")
press("down")
press("ok","Confirm")
press("down")
press("ok","Favorite verse")
assert(ctx.state.sleepMode == "favorite" and ctx.state.favorite.reference == "1 Timothy 1:7")
press("ok","1 Timothy 1:7")
print("Favorite selection, offline preview and stale daily date passed")
