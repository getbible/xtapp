package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
local oldLoad, oldDraw = on_load, on_draw
local Wallpaper = require("domain.wallpaper")
assert(on_load == oldLoad and on_draw == oldDraw, "Preview module replaced the main app callbacks")

local ctx, g = Support.new()
local chapter = ctx.json:decode(ctx.package:read("john3.json"))
local today = {valid=true, year=2026, month=12, day=25}
ctx.clock = {now=function() return today end}
ctx.state = {notes="Secret", last={v=99}}
ctx.lock = {net=false, reason="first"}
ctx.net, ctx.input, ctx.budget = nil, nil, nil
local function forbidden() error("A lock session must work synchronously and offline") end
ctx.after, ctx.invalidate, ctx.save_state = forbidden, forbidden, forbidden
local selected, top
local image, text = g.image, g.text_box
function ctx.package:image(name)
    local wide = name:find("_wide",1,true) ~= nil
    assert(wide == (ctx.screen.width > ctx.screen.height))
    name = name:gsub("_wide$","")
    assert(name == "galilee" or name == "bethlehem" or name == "olives")
    selected = name
    return wide and {width=384, height=160} or {width=640, height=267}
end
function g:image(art, x, y, opts)
    local w, h = self:size()
    -- The Galilee boat reaches the right edge. A centred crop can pass
    -- bounds and aspect-ratio checks while still cutting off the sail.
    assert(opts.src == nil, "The whole landscape must be visible")
    assert(y + opts.h == h and opts.h <= h // 3 and opts.w <= w)
    assert(opts.w == w or opts.h == h // 3, "Use the largest scene that fits")
    assert(math.abs(x * 2 + opts.w - w) <= 1)
    assert(math.abs(opts.w * art.height - opts.h * art.width) <= math.max(art.width, art.height) // 2)
    assert(not opts.gray)
    top = y
    image(self, art, x, y, opts)
end
function g:text_box(x, y, w, h, line, opts)
    assert(opts.align == "center" and opts.overflow ~= "ellipsis")
    assert(y + h <= top and x * 2 + w == ctx.screen.width)
    text(self, x, y, w, h, line, opts)
end

local reads, read = 0, ctx.storage.read
function ctx.storage:read(name)
    local tr = ctx.state.translation or "kjv"
    local expected = tr == "kjv" and "daily-v1.json" or "daily-v1-" .. tr .. ".json"
    -- Only a stale daily reading can check the retry window or use
    -- KJV coordinates to look up the selected translation on the card.
    if name == "daily-lock-window" or (tr ~= "kjv" and name == "daily-v1.json") then
        assert(reads > 0)
        return read(self,name)
    end
    assert(name == expected, "Lock session opened unrelated private data")
    reads = reads + 1
    return read(self, name)
end

local function check(verse, caption, expectedReads)
    reads = 0
    local session = setmetatable({}, {__index=_G})
    assert(loadfile("app/lock.lua", "t", session))()
    session.on_load(ctx)
    session.on_draw(ctx, g)
    local key = selected
    assert(#g.texts == 2 and g.texts[1] == verse and g.texts[2] == caption)
    local lookups = expectedReads or (ctx.state.translation=="aov" and 2 or 1)
    assert(reads == lookups)
    selected = nil
    Wallpaper.draw(ctx, g)
    assert(selected == key and g.texts[1] == verse and g.texts[2] == caption and ctx.requests == 0)
    assert(reads == lookups + (expectedReads or 1))
    return key
end

local function save(ids)
    local record = {date=20261224, book="43", name="John", ch=3, ids=ids, verses=chapter}
    assert(ctx.storage:write("daily-v1.json", ctx.json:encode(record)))
end

local pictures = {}
for day = 1, 20 do
    today.day = day
    pictures[check(chapter[16].text, "John 3:16  •  KJV")] = true
end
assert(pictures.galilee and pictures.bethlehem and pictures.olives)
today.day = 25
save({17})
local savedCaption = "John 3:17  •  KJV  •  2026-12-24"
check(chapter[17].text, savedCaption)
ctx.state.sleepMode = "favorite"
check(chapter[17].text, savedCaption) -- No favorite chosen yet.
ctx.state.favorite = {text="Jesus wept.", reference="John 11:35", tr="web"}
check("Jesus wept.", "John 11:35  •  WEB", 0)
ctx.state.favorite = {text="א", reference="Genesis 1:1", tr="codex"}
check(chapter[17].text, savedCaption) -- Hidden edition, keep the favourite on disk.
ctx.state.favorite = {text="א", reference="John 1:1", tr="web"}
check("The passage could not be loaded.", "Favorite verse  •  WEB", 0)
ctx.state.sleepMode = "daily"
check(chapter[17].text, savedCaption)

-- Neither a legacy state entry nor the KJV cache belongs to the new Bible.
ctx.state.translation = "aov"
ctx.state.daily = {text=chapter[17].text, reference="John 3:17", date=20261224}
local af = ctx.json:decode(ctx.package:read("ui-af.json"))
local unavailable = af["Today’s Scripture could not be loaded."]
local caption = af["Daily verse"] .. "  •  AOV"
check(unavailable, caption)
local translated = {date=20261224, tr="aov", book="43", name="Johannes", ch=3, ids={17},
    verses={{id=17, text="Toetsvers."}}}
assert(ctx.storage:write("daily-v1-aov.json", ctx.json:encode(translated)))
check("Toetsvers.", "Johannes 3:17  •  AOV  •  2026-12-24")
translated.verses[1].text = ("Te lank. "):rep(1100)
assert(ctx.storage:write("daily-v1-aov.json", ctx.json:encode(translated)))
check(unavailable, caption)
ctx.state.sleepMode = "favorite"
ctx.state.favorite = {text="Jesus wept.", reference="John 11:35", tr="web"}
check("Jesus wept.", "John 11:35  •  WEB", 0)
ctx.state.favorite.text = "א"
check(af["The passage could not be loaded."], af["Favorite verse"] .. "  •  WEB", 0)
ctx.state.sleepMode, ctx.state.translation, ctx.state.daily = "daily", nil, nil

local all = {}
for i = 1, #chapter do all[i] = i end
save(all)
for _, size in ipairs({{480,800},{552,768},{758,1024},{800,480},{768,552},{1024,758}}) do
    ctx.screen.width, ctx.screen.height = size[1], size[2]
    check(chapter[1].text, "John 3:1  •  KJV  •  2026-12-24")
    ctx.state.sleepMode = "favorite"
    ctx.state.favorite = {text=chapter[16].text, reference="John 3:16", tr="kjv"}
    check(chapter[16].text, "John 3:16  •  KJV", 0)
    ctx.state.sleepMode = "daily"
end
today = {valid=false}
check(chapter[1].text, "John 3:1  •  KJV  •  2026-12-24")
ctx.storage:remove("daily-v1.json")
ctx.state.daily = {text=chapter[4].text, reference="John 3:4", date=20260109}
check(chapter[4].text, "John 3:4  •  KJV  •  2026-01-09")
assert(ctx.state.notes == "Secret" and ctx.state.last.v == 99)
print("Offline sleep screen and matching in-app preview passed")
