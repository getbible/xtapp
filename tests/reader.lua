-- Drive the public lifecycle just like the host. No page internals are exposed.
package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
local json = require("tests.json")
dofile("app/index.lua")

local ctx, g = Support.new()
local function render(expected)
    ctx:drain()
    on_draw(ctx, g)
    local visible = table.concat(g.texts, "\n")
    if expected then assert(visible:find(expected, 1, true), "Expected " .. expected .. " in " .. visible) end
    return visible
end
local function key(name, expected)
    assert(on_input(ctx, {type="key", key=name, phase=name=="back" and "up" or "down"}))
    return render(expected)
end
local function pick(n, expected)
    for _=2,n do key("down") end
    return key("ok", expected)
end
local function input(s, expected)
    ctx.input:answer(s)
    render(expected)
end
local function main(n, expected)
    key("back", "Books and chapters")
    pick(n, expected)
end
local root = "https://api.getbible.net/v2/"
local function api(name, value)
    ctx.responses[root .. name .. ".json"] = json.encode(value)
end
ctx.responses[root .. "translations.txt"] = "abbreviation\ttranslation\tlanguage\tsha\n" ..
    "kjv\tKing James Version\tEnglish\tabc123\nab\tAlternate\tEnglish\tdef456\n"
api("translations",{ab={abbreviation="ab",distribution_license="Test terms",
    distribution_about="Alternate attribution",distribution_source="Publisher"}})
for _, tr in ipairs({"kjv","ab"}) do
    api(tr .. "/books", {["43"]={nr=43,name="John",abbreviation=tr},["44"]={nr=44,name="Acts",abbreviation=tr}})
    for _, b in ipairs({43,44}) do
        local chapters = {}
        for _, c in ipairs({3,5}) do
            local meta = {abbreviation=tr,book_nr=b,chapter=c}
            chapters[tostring(c)] = meta
            api(tr .. "/" .. b .. "/" .. c, {abbreviation=tr,book_nr=b,book_name=b==43 and "John" or "Acts",
                chapter=c,verses={{verse=1,text="Verse one"},{verse=7,text="A match in " .. tr}}})
        end
        api(tr .. "/" .. b .. "/chapters",chapters)
    end
end

on_load(ctx)
assert(render("Nicodemus"):find("John 3  •  KJV",1,true))
assert(ctx.requests == 0)
ctx.state.offline = true
key("ok", "Bookmark verse")
pick(1,"New topic")
key("ok")
input("Promises","Remove bookmark")
key("back","Bookmark verse")
pick(2)
input("Remember this passage", "John 3")
main(6,"Remember this passage")
pick(1,"Edit note")
pick(1)
assert(ctx.input.prompt.enter=="save" and ctx.input.prompt.text=="Remember this passage")
ctx.input:answer(nil)
render("Edit note")
pick(1)
input("Updated note","John 3")
key("ok")
ctx.storage.failWrite = true
pick(1,"Promises")
pick(3,"Unable to save")
ctx.storage.failWrite = nil
key("back","Remove bookmark")
key("back")
key("back")
on_leave()
assert(ctx.state.last.v == 1 and ctx:save_state())
on_load(ctx)
render("John 3")
main(5,"Promises")
pick(3,"John 3:1")
key("ok","Nicodemus") -- The first reference opens directly.
key("ok","Bookmark verse")
pick(1,"Remove bookmark")
assert(not pick(3,"Promises"):find("Remove bookmark",1,true))
key("back")
key("back")
main(5,"Promises")
pick(3,"Delete topic")
key("back","Search topics")
key("back")
key("back")
main(6,"Updated note")
key("back")
key("back")
main(4,"Search")
input("Nicodemus","John 3:1")
pick(1,"Nicodemus")
assert(ctx.requests == 0)

ctx.state.offline = nil
main(3,"Search translations")
pick(1)
input("alternate","Alternate")
pick(2,"Open")
-- The passage is immediately usable while the selected edition's notice
-- loads behind it. Moving the cursor must not interrupt that cache write.
assert(on_input(ctx, {type="key", key="ok", phase="down"}))
while ctx.requests < 5 do assert(ctx:tick()) end
assert(ctx.urls[5]==root.."ab.json")
on_draw(ctx,g)
assert(table.concat(g.texts,"\n"):find("Verse one",1,true))
key("down")
assert(ctx.requests==6 and ctx.urls[6]==root.."translations.json")
assert(ctx.files.data["gb-v2-notice-ab.json"]:find("Alternate attribution",1,true))
assert(not ctx.files:exists("gb-v2-notice-kjv.json"))
key("ok","John 3:7")
key("back")
key("right","John 5")
key("right","Acts 3")
key("left","John 5")
main(7,"Download translation")
pick(3,"Confirm")
pick(2,"Download complete")
key("back")
local req = ctx.requests
-- Restore with Wi-Fi disconnected and the app's Offline switch untouched.
-- The saved edition menu, notice and cross-book navigation stay usable.
on_leave()
ctx.device = {radios=function() return {wifi_connected=false} end}
assert(not ctx.state.offline)
on_load(ctx)
render("John 5")
main(3,"Alternate")
pick(2,"Translation details")
pick(3,"Alternate attribution")
key("back")
key("back")
key("back")
key("back","John 5")
key("right","Acts 3")
key("left","John 5")
assert(ctx.requests == req)
ctx.device = nil
main(7,"Saved chapters  4")
pick(3)
pick(2,"Download complete")
assert(ctx.requests == req, "Resume fetched saved chapters")
key("back")
main(7)
pick(1,"John 5")
main(7,"Saved chapters")
pick(2,"John")
pick(2,"Chapters")
pick(1,"Acts 3")
assert(ctx.requests == req, "Opening a saved chapter used the network")
main(4)
pick(2) -- Edit the retained phrase after changing translations.
input("match","A match in ab")
pick(3,"Acts 3")
on_leave()
assert(ctx.state.last.v == 7)
on_load(ctx)
render("Acts 3")
assert(ctx.requests == req)
main(7)
pick(1)
ctx.responses["https://search.getbible.net/v2/ab?q=a%20word&limit="..require("view").menuCapacity(ctx,2).."&offset=0"] = json.encode({
    query={has_more=false},results={ab_43_5={abbreviation="ab",book_name="John",book_nr=43,chapter=5,
        verses={{verse=7,text="Sample result"}}}}
})
main(4)
pick(2)
input("a word","Sample result")
pick(1,"John 5")
key("ok","John 5:7")
key("back")
main(9,"Settings")
pick(1,"Text size")
pick(3,"John 5")
assert(ctx.state.size == 30)
main(9,"Settings")
pick(2,"One verse per line")
pick(2,"John 5")
assert(ctx.state.paragraphs==true)
main(10)
assert(ctx.closed)

-- Fresh touch-only X6, no key emulation.
ctx,g = Support.new(758,1024)
on_load(ctx)
render("John 3")
local function tap(x,y,expected)
    assert(on_input(ctx,{type="pointer",phase="up",gesture="tap",x=x,y=y}))
    render(expected)
end
ctx.state.offline = true
tap(140,90,"Bookmark verse")
tap(140,150,"New topic")
tap(140,150)
input("Studies","Remove bookmark")
tap(720,20,"Bookmark verse")
tap(720,20,"John 3")
tap(140,90,"Bookmark verse")
tap(140,150,"Remove bookmark")
assert(ctx.requests==0)
print("Reader lifecycle, online and offline search, storage, downloads and touch navigation passed")

-- Restoring the first verse alone would reopen page one when the first
-- visible line on the next page is a continuation of that same verse.
ctx,g = Support.new()
ctx.state.last = {tr="kjv",name="Psalms",book="19",ch=1,v=1}
ctx.state.translation = "kjv"
api("kjv/19/1", {abbreviation="kjv",book_nr=19,chapter=1,verses={
    {verse=1,text=("A continued verse. "):rep(110)}
}})
on_load(ctx)
render("Page 1")
key("right", "Page 2")
on_leave()
assert(ctx.state.last.offset > 1 and ctx.state.last.v == 1)
on_load(ctx)
render("Page 2")
assert(ctx.requests == 1)
