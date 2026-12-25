-- Exercise assignments, previews and legacy stars through the host lifecycle.
package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
dofile("app/index.lua")
local ctx, g = Support.new()
local labels, textBox = {}, g.text_box
function g:text_box(x,y,w,h,text,opts)
    labels[text] = {x=x+w//2, y=y+h//2, selected=opts.color==0}
    return textBox(self,x,y,w,h,text,opts)
end
local function draw(expected)
    ctx:drain()
    labels = {}
    on_draw(ctx,g)
    local visible = table.concat(g.texts,"\n")
    if expected then assert(visible:find(expected,1,true),"Missing "..expected.." in "..visible) end
    return visible
end
local function key(name, expected)
    assert(on_input(ctx,{type="key",key=name,phase=name=="back" and "up" or "down"}))
    return draw(expected)
end
local function tap(name, expected)
    local r = assert(labels[name],"Missing "..name.." in "..table.concat(g.texts," / "))
    assert(on_input(ctx,{type="pointer",phase="up",gesture="tap",x=r.x,y=r.y}))
    return draw(expected)
end
local function answer(text, expected)
    ctx.input:answer(text)
    return draw(expected)
end

-- Two old stars share a reference but belong to different translations.
-- Cache the other chapter first, then disconnect for the entire UI test.
local web = "https://api.getbible.net/v2/web/43/3.json"
ctx.responses[web] = ctx.json:encode({abbreviation="web",book_nr=43,book_name="John",chapter=3,
    verses={{verse=1,text="Another edition of the passage."}}})
require("domain.bible").verses(ctx,"web","43",3,false,function(rows,err)
    assert(rows and #rows == 1 and not err,err)
end)
ctx:drain()
assert(ctx.requests == 1)
ctx.device = {radios=function() return {wifi_connected=false} end}
assert(ctx.storage:write("personal-v1.json",ctx.json:encode({
    {tr="kjv",book="43",name="John",ch=3,v=1,marked=true,note="Existing note"},
    {tr="web",book="43",name="John",ch=3,v=1,marked=true,note="Other note"}
})))
local catalog = ctx.json:encode({
    index={schema_version=1,catalog_version=1,checksum=("a"):rep(64),locales={"en"},
        counts={topics=2,verses=3}}, names={}, topics={
            {id="peace",name="Peace",verses={{43,3,1},{43,3,2}}},
            {id="love",name="Love",verses={{43,3,16}}}
        }
})
assert(ctx.storage:write("topics-v1.json",catalog))
on_load(ctx)
draw("Nicodemus")
assert(not key("ok","Bookmark verse"):find("Global bookmarks",1,true))
key("ok","New topic")
assert(labels["★  My bookmarks  ·  1"] and labels["★  Peace  ·  2"] and labels["+  Love  ·  1"])
key("ok")
answer("Study","★  Study  ·  1")
assert(labels["★  Study  ·  1"].selected)
tap("+  Love  ·  1","★  Love  ·  2")
tap("★  Peace  ·  2","+  Peace  ·  1")
ctx.storage.failWrite = true
tap("★  Love  ·  2","Unable to save")
ctx.storage.failWrite = nil
key("back","★  Love  ·  2")
assert(not tap("★  My bookmarks  ·  1","★  Study  ·  1"):find("My bookmarks",1,true))
-- Editing a note in the existing menu must not restore a removed star.
assert(not key("back","Edit note"):find("Read note",1,true))
tap("Edit note")
assert(ctx.input.prompt.text=="Existing note")
answer("Updated note","Nicodemus")
on_leave(ctx)
assert(ctx.state.last.v==1 and ctx.state.last.tr=="kjv")
on_load(ctx)
draw("Nicodemus")
key("back","Books and chapters")
tap("Bookmarks","Study  ·  1")
assert(not labels["My bookmarks  ·  1"])
assert(labels["Study  ·  1"] and labels["Love  ·  2"] and labels["Peace  ·  1"])
tap("Search topics")
answer("stud","Study  ·  1")
assert(not labels["Love  ·  2"])
key("back","Love  ·  2")

-- A caption is populated from the chapter without needing a preview screen.
tap("Study  ·  1","Rename topic")
draw("Nicodemus")
tap("Rename topic")
answer("Chosen","Chosen")
tap("John 3:1","John 3  •  KJV")
assert(not labels["Go to verse"] and not labels["Remove bookmark"])
local verseMenu = key("ok","Bookmark verse")
assert(verseMenu:find("Chosen",1,true) and verseMenu:find("Love",1,true))
tap("Bookmark verse","★  Chosen  ·  1")
ctx.storage.failWrite = true
tap("★  Chosen  ·  1","Unable to save")
ctx.storage.failWrite = nil
key("back","★  Chosen  ·  1")
tap("★  Chosen  ·  1","+  Chosen  ·  0")
tap("★  Love  ·  2","+  Love  ·  1")
key("back","Bookmark verse")
key("back","John 3")
key("back","Books and chapters")
tap("Bookmarks","Chosen  ·  0")
tap("Chosen  ·  0","Delete topic")
tap("Delete topic","Confirm")
assert(not tap("Confirm","Love  ·  1"):find("Chosen",1,true))
tap("Love  ·  1","John 3:16")
draw("For God so loved")
key("ok","John 3  •  KJV")
key("ok","John 3:16")
key("back","John 3")
key("back","Books and chapters")
tap("Notes","Updated note")
assert(labels["Other note"])
assert(not tap("John 3:1  •  KJV","Edit note"):find("Read note",1,true))
tap("Edit note")
assert(ctx.input.prompt.text=="Updated note")
ctx.input:answer(nil)
on_leave(ctx)
assert(ctx.state.last.tr=="kjv" and ctx.state.last.v==16 and ctx.requests==1)
local stars = ctx.json:decode(ctx.storage:read("personal-v1.json"))
assert(#stars == 2 and not stars[1].marked and not stars[2].marked)
assert(ctx.storage:read("topics-v1.json") == catalog)
print("Shared bookmarks, inline text, direct jumps, multiple topics and preserved legacy notes passed")
