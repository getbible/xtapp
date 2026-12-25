-- Verify that the reader, topic list and commentary keep independent cursors.
package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
dofile("app/index.lua")
local ctx, g = Support.new()
local function show(expected)
    ctx:drain()
    on_draw(ctx,g)
    local text = table.concat(g.texts,"\n")
    if expected then assert(text:find(expected,1,true),"Missing "..expected.." in "..text) end
    return text
end
local function key(k, expected)
    assert(on_input(ctx, {type="key",phase=k=="back" and "up" or "down",key=k}))
    return show(expected)
end
local function tap(x,y,expected)
    assert(on_input(ctx, {type="pointer",phase="up",gesture="tap",x=x,y=y}))
    return show(expected)
end
local function pick(n, expected)
    for _=2,n do key("down") end
    return key("ok",expected)
end
local root = "https://api.getbible.net/v2/"
local topics = "https://bookmarks.getbible.net/v1/"
local study = "https://commentaries.getbible.net/v1/"
local function reply(url, obj) ctx.responses[url..".json"] = assert(ctx.json:encode(obj)) end
reply(root.."kjv/books",{
    ["3"]={nr=3,abbreviation="kjv",name="Leviticus"},
    ["42"]={nr=42,abbreviation="kjv",name="Luke"},
    ["43"]={nr=43,abbreviation="kjv",name="John"},
    ["79"]={nr=79,abbreviation="kjv",name="Additional"}
})
reply(root.."kjv/42/chapters",{["2"]={book_nr=42,abbreviation="kjv",chapter=2}})
reply(root.."kjv/42/2",{book_nr=42,book_name="Luke",chapter=2,abbreviation="kjv",
    verses={{verse=14,text="First."},{verse=15,text="Skip me."},{verse=16,text="Last."}}})
reply(topics.."index",{schema_version=1,catalog_version=1,checksum=("a"):rep(64),
    counts={topics=2,verses=3},locales={"en"}})
reply(topics.."catalog",{schema_version=1,topics={
    {id="peace",name="Peace",verses={{42,2,14},{43,3,1}}},
    {id="love",name="Love",verses={{43,3,16}}}}})
reply(study.."commentaries",{schema="getbible-commentaries-catalog-v1",module_count=2,
    commentaries={{id="other",name="Other",language="en"},{id="tsk",name="Treasury",language="en"}}})
reply(study.."tsk/43/3",{schema="getbible-commentary-chapter-v1",commentary="tsk",
    book=43,chapter=3,entries={{book=43,chapter=3,verse=1,text="Commentary line.",
        references={{book=42,chapter=2,verse=14,verses={14,16},ref="Luke 2:14,16"}}}}})
on_load(ctx)
show("John 3")
tap(390,21,"Settings")
key("back","John 3")
tap(440,21,"Books and chapters")
pick(5,"Global bookmarks")
pick(2,"Search topics")
assert(ctx.requests == 2)
pick(1)
ctx.input:answer("peace")
show("Peace")
pick(2,"Luke 2:14")
pick(1,"First.")
key("back","Luke 2:14")
key("back","Peace")
key("back","Love")
key("back","Remove download")
key("back","Books and chapters")
key("back","John 3")
key("ok")
pick(7,"Peace")
assert(not show():find("Love"))
key("back")
for _=1,3 do key("up") end
key("ok","Treasury")
key("up")
key("ok","Add to favorites")
pick(2,"Remove from favorites")
key("back","★  Treasury")
key("ok","Commentary line.")
key("ok","Luke 2:14,16")
local text = key("ok","First.")
assert(text:find("Last.") and not text:find("Skip me."))
key("back","Luke 2:14,16")
key("back","Commentary line.")
key("back","Treasury")
key("back","★  Treasury")
on_leave(ctx)
assert(ctx.state.last.v == 1 and ctx.state.last.book == "43" and ctx:save_state())
local before = ctx.requests
ctx.state.offline = true
on_load(ctx)
show("John 3")
key("ok")
pick(8,"Commentary line.")
tap(240,728,"Luke 2:14,16")
pick(1,"First.")
key("ok","Luke 2  •  KJV")
on_leave(ctx)
assert(ctx.state.last.v == 14 and ctx.state.last.book == "42")
tap(30,18,"New Testament")
assert(show():find("Other books"))
pick(3,"John")
pick(1,"Chapters") -- Offline grid built from the saved reference.
pick(1,"Luke 2  •  KJV")
assert(ctx.requests == before)
print("Global bookmark navigation, commentary favorites, ranges and reference previews passed")
