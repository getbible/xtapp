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
local choices = tap(339,21,"Search")
assert(ctx.input.prompt and not choices:find("Online search",1,true))
ctx.input:answer(nil)
key("back","John 3")
key("back","Books and chapters")
assert(pick(4,"Search") == choices)
ctx.input:answer(nil)
key("back","Books and chapters")
key("back","John 3")
tap(390,21,"Settings")
key("back","John 3")
tap(440,21,"Books and chapters")
pick(5,"Search topics")
assert(ctx.requests == 2)
pick(2)
ctx.input:answer("peace")
show("Peace")
pick(3,"Luke 2:14")
-- Opening the reference now jumps directly. Verify its inline text before leaving.
ctx.responses["https://query.getbible.net/v2/kjv/42%202%3A14"] = ctx.json:encode({
    kjv_42_2={book_nr=42,book_name="Luke",abbreviation="kjv",chapter=2,verses={{verse=14,text="First."}}}
})
show("First.")
key("back","Peace")
key("back","Love")
key("back","Books and chapters")
key("back","John 3")
key("ok")
local picker = pick(1,"Peace")
assert(picker:find("Love") and picker:find("Remove bookmark") and picker:find("Topics  2"))
key("back")
pick(5,"Treasury")
key("up")
key("ok","Add to favorites")
pick(2,"Remove from favorites")
key("back","★  Treasury")
key("ok","Commentary line.")
key("ok","Luke 2:14,16")
local text = key("ok","First.")
assert(text:find("Last.") and not text:find("Skip me."))
-- Save only the second cited verse without moving the reader.
tap(347,729,"Select a verse")
key("right")
key("ok","Luke 2:16")
key("ok")
ctx.input:answer("Blessings")
show("★  Blessings  ·  1")
key("back","Select a verse")
key("back","First.")
key("back","Luke 2:14,16")
key("back","Commentary line.")
key("back","Treasury")
key("back","★  Treasury")
on_leave(ctx)
assert(ctx.state.last.v == 1 and ctx.state.last.book == "43" and ctx:save_state())
-- Preserve the full navigation grid for the later disconnected check.
-- Bookmark text itself now uses Query without downloading a book catalogue.
require("domain.bible").books(ctx,"kjv",false,function(rows) assert(#rows==4) end)
ctx:drain()
local before = ctx.requests
ctx.state.offline = true
on_load(ctx)
show("John 3")
assert(not tap(339,21,"Search"):find("Online search",1,true))
ctx.input:answer(nil)
key("back","John 3")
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
print("Unified bookmark navigation, commentary favorites, ranges and reference previews passed")

-- A direct chapter read leaves no book or chapter catalogue on the card.
-- Start a fresh X4 Classic session with that card and disconnected Wi-Fi.
local prior = Support.new()
local chapter = root .. "kjv/42/2.json"
prior.responses[chapter] = ctx.responses[chapter]
require("domain.bible").verses(prior, "kjv", "42", 2, false, function(rows, err)
    assert(rows and rows[1].bookName == "Luke", err)
end)
prior:drain()
assert(prior.requests == 1 and prior.urls[1] == chapter)
ctx, g = Support.new(480,800)
ctx.files.data = prior.files.data
ctx.input.pointer = false
ctx.input.keys = {up=true, down=true, left=true, right=true, ok=true, back=true}
ctx.device = {radios=function() return {wifi_connected=false} end}
function ctx.clock:now() return {valid=true, year=2026, month=12, day=25} end
local daily = "https://raw.githubusercontent.com/trueChristian/daily-scripture/refs/heads/master/README.json"
ctx.responses[daily] = {ok=false,status=0,err="no_network"}
on_load(ctx)
show("John 3")
assert(ctx.requests == 1 and ctx.urls[1] == daily)
key("back","Books and chapters")
assert(not pick(4,"Search"):find("Online search",1,true))
ctx.responses["https://search.getbible.net/v2/kjv?q=Skip%20me&limit=7&offset=0"]={ok=false,status=0,err="no_network"}
ctx.input:answer("Skip me")
show("Luke 2:15")
key("back","Search")
key("back","Books and chapters")
key("back","John 3")
key("back","Books and chapters")
pick(9,"Text size")
key("back","Books and chapters")
key("back","John 3")
key("back","Books and chapters")
-- A sleeping radio must be given a chance to connect. If the host cannot
-- join, both pickers still offer the saved rows and a way to try again.
ctx.responses[root.."kjv/books.json"] = {ok=false,status=0,err="no_network"}
ctx.responses[root.."kjv/42.json"] = {ok=false,status=0,err="no_network"}
assert(key("ok","New Testament  •  2"):find("Try again",1,true))
pick(2,"New Testament")
assert(key("left"):match("Luke$"))
assert(key("right"):match("John$"))
key("left")
assert(key("ok","2  •  Saved locally"):find("Try again",1,true))
key("ok","Luke 2  •  KJV")
key("down","Verse 15")
key("up","Verse 14")
key("ok","Luke 2:14")
key("back","Verse 14")
on_leave(ctx)
assert(ctx.state.last.book == "42" and ctx.state.last.ch == 2 and ctx.state.last.v == 14)
assert(ctx.state.offline == nil and ctx.requests == 4 and ctx.urls[2]:find("search.getbible.net",1,true))
assert(ctx.urls[3]==root.."kjv/books.json" and ctx.urls[4]==root.."kjv/42.json")
print("Classic six-key navigation, saved search and chapter grids without Wi-Fi passed")
