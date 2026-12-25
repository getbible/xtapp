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
key("back","Read note")
tap("Edit note")
answer("Updated note","Nicodemus")
on_leave(ctx)
assert(ctx.state.last.v==1 and ctx.state.last.tr=="kjv")
on_load(ctx)
draw("Nicodemus")
key("back","Books and chapters")
tap("Bookmarks","My bookmarks  ·  1")
assert(labels["Study  ·  1"] and labels["Love  ·  2"] and labels["Peace  ·  1"])
tap("Search topics")
answer("stud","Study  ·  1")
assert(not labels["Love  ·  2"])
key("back","Love  ·  2")

-- The right-hand preview action works with a tap or with the e-ink keys.
tap("Study  ·  1","Rename topic")
tap("Rename topic")
answer("Chosen","Chosen")
tap("John 3:1","Nicodemus")
assert(labels["Go to verse"].selected and not labels["Remove bookmark"].selected)
tap("Remove bookmark","Confirm")
key("ok","Nicodemus") -- Cancel is first.
assert(labels["Remove bookmark"].selected)
key("up")
assert(labels["Go to verse"].selected)
key("down")
assert(labels["Remove bookmark"].selected)
key("ok","Confirm")
key("down")
key("ok","Delete topic")
assert(not labels["John 3:1"])
tap("Delete topic","Confirm")
assert(not tap("Confirm","Love  ·  2"):find("Chosen",1,true))

-- A failed removal keeps the preview usable. Retry without reopening it.
tap("Love  ·  2","John 3:1")
tap("John 3:1","Nicodemus")
tap("Remove bookmark","Confirm")
ctx.storage.failWrite = true
tap("Confirm","Unable to save")
ctx.storage.failWrite = nil
key("back","Nicodemus")
tap("Remove bookmark","Confirm")
tap("Confirm","John 3:16")
assert(not labels["John 3:1"])
key("back","Love  ·  1")

-- The last old star previews WEB in place. Removing it exits the empty
-- legacy group and leaves both original-language notes on the device.
tap("My bookmarks  ·  1","WEB")
tap("John 3:1","Another edition")
tap("Remove bookmark","Confirm")
assert(not tap("Confirm","Love  ·  1"):find("My bookmarks",1,true))
key("back","Books and chapters")
tap("Notes","Updated note")
assert(labels["Other note"])
tap("John 3:1  •  KJV","Read note")
tap("Read note","Updated note")
on_leave(ctx)
assert(ctx.state.last.tr=="kjv" and ctx.state.last.v==1 and ctx.requests==1)
assert(ctx.storage:read("topics-v1.json") == catalog)
print("Bookmark UI assignments, preview controls, removal, legacy notes and offline recovery passed")
