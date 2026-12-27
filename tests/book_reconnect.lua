-- Manual book selection must wake sleeping Wi-Fi even when the card has
-- a book list but no chapter index. Drive only the public reader lifecycle.
package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
local Bible = require("domain.bible")
dofile("app/index.lua")

local root = "https://api.getbible.net/v2/kjv/"
local books, acts = root.."books.json", root.."44.json"
local book = [[{"abbreviation":"kjv","nr":44,"name":"Acts","chapters":[
    {"chapter":1,"verses":[{"verse":1,"text":"First chapter."}]},
    {"chapter":2,"verses":[{"verse":1,"text":"Second chapter."}]}]}]]
local ctx, g
local function draw(expected, pending)
    if not pending then ctx:drain() end
    on_draw(ctx,g)
    local text = table.concat(g.texts,"\n")
    if expected then assert(text:find(expected,1,true),"Missing "..expected.." in "..text) end
    return text
end
local function key(k, expected, pending)
    assert(on_input(ctx,{type="key",key=k,phase=k=="back" and "up" or "down"}))
    return draw(expected,pending)
end
local function tap(x,y,expected)
    assert(on_input(ctx,{type="pointer",phase="up",gesture="tap",x=x,y=y}))
    return draw(expected)
end
local function launch(card, touch, offline)
    ctx,g = Support.new(480,800)
    for name,data in pairs(card or {}) do ctx.files.data[name] = data end
    ctx.input.pointer = touch == true
    ctx.state.offline = offline
    ctx.device = {radios=function() return {wifi_connected=false} end}
    ctx.responses[books] = [[{"43":{"nr":43,"abbreviation":"kjv","name":"John"},
        "44":{"nr":44,"abbreviation":"kjv","name":"Acts"}}]]
    ctx.responses[acts] = book
    on_load(ctx)
    draw("John 3")
    assert(ctx.requests==0)
    if touch then
        tap(30,18,"New Testament")
        tap(140,185,"Acts")
    else
        key("back","Books and chapters")
        key("ok","New Testament")
        key("down")
        key("ok","Acts")
        key("right")
    end
end

-- A cold card must discover more than just the bundled John 3.
launch()
assert(ctx.requests==1 and ctx.urls[1]==books)
local listOnly = ctx.files.data
on_leave(ctx)
launch(listOnly)
assert(ctx.requests==0)
key("ok","Wi-Fi",true)
assert(ctx.net.busy and ctx.urls[1]==acts)
key("back","New Testament")
assert(not ctx.net.busy and Bible.downloaded(ctx,"kjv")==0)
key("ok","1  •  Saved locally")
assert(ctx.requests==2 and ctx.urls[2]==acts and Bible.downloaded(ctx,"kjv")==2)
key("ok","First chapter.")
on_leave(ctx)

-- Rebuild the index from disk and read a chapter never opened before.
launch(ctx.files.data)
assert(Bible.cached(ctx,"kjv","44"))
key("ok","Chapters")
key("right","2  •  Saved locally")
key("ok","Second chapter.")
assert(ctx.requests==0)
on_leave(ctx)

-- An older read-only preview card can still supply the same chapter
-- list and text. It must not cause a fresh transfer or a v2 write.
local legacy = {}
for name,data in pairs(ctx.files.data) do legacy[name:gsub("gb%-v2","gb-v3")] = data end
launch(legacy)
key("ok","1  •  Saved locally")
key("right")
key("ok","Second chapter.")
assert(ctx.requests==0 and Bible.downloaded(ctx,"kjv")==0)
on_leave(ctx)

-- A missing bulk endpoint falls back to individual chapters. On the next
-- visit, wait for selection of an unsaved chapter before filling the gap.
launch(listOnly)
local index, first = root.."44/chapters.json",root.."44/1.json"
ctx.responses[acts] = nil -- 404
ctx.responses[index] = [[{"1":{"abbreviation":"kjv","book_nr":44,"chapter":1},
    "2":{"abbreviation":"kjv","book_nr":44,"chapter":2}}]]
ctx.responses[first] = [[{"abbreviation":"kjv","book_nr":44,"chapter":1,
    "verses":[{"verse":1,"text":"First chapter."}]}]]
key("ok","Chapters")
key("ok","First chapter.")
assert(table.concat(ctx.urls," ")==table.concat({acts,index,first}," "))
on_leave(ctx)
launch(ctx.files.data)
key("ok","1  •  Saved locally")
key("right")
assert(ctx.requests==0)
key("ok","Second chapter.")
assert(ctx.requests==1 and ctx.urls[1]==acts and Bible.downloaded(ctx,"kjv")==2)
on_leave(ctx)

-- A real failure offers a retry in place, on both buttons and touch.
for _,touch in ipairs({false,true}) do
    launch(listOnly,touch)
    ctx.responses[acts] = {ok=false,status=0,err="no_network"}
    if touch then tap(225,100,"Try again") else key("ok","Try again") end
    assert(ctx.requests>0)
    for _,url in ipairs(ctx.urls) do assert(url==acts) end
    local before = ctx.requests
    ctx.responses[acts] = book
    if touch then tap(120,730,"Chapters") else key("ok","Chapters") end
    assert(ctx.requests==before+1 and ctx.urls[ctx.requests]==acts)
    key("back","New Testament")
    on_leave(ctx)
end

launch(listOnly,false,true)
key("ok","Online")
assert(ctx.requests==0 and ctx.state.offline)
key("ok","Chapters")
assert(ctx.requests==1 and ctx.urls[1]==acts and not ctx.state.offline)
on_leave(ctx)

-- Keep the bundled translation visible after a real connection failure.
-- The retry must fetch the catalogue, with Back returning to the main menu.
ctx,g = Support.new()
ctx.input.pointer = false
ctx.device = {radios=function() return {wifi_connected=false} end}
local catalogue = "https://api.getbible.net/v2/translations.txt"
ctx.responses[catalogue] = {ok=false,status=0,err="no_network"}
on_load(ctx)
draw("John 3")
key("back")
key("down")
key("down")
assert(key("ok","King James Version"):find("Try again",1,true))
assert(ctx.requests==1 and ctx.urls[1]==catalogue)
ctx.responses[catalogue] = "abbreviation\ttranslation\tlanguage\tsha\n" ..
    "kjv\tKing James Version\tEnglish\tabc123\nab\tAlternate\tEnglish\tdef456\n"
key("down")
key("down")
key("ok","Alternate")
assert(ctx.requests==2 and ctx.urls[2]==catalogue)
key("back","Books and chapters")
print("Manual book reconnect, full offline restart, cancellation, retry and Offline preference passed")
