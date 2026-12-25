-- Dynamic Desk reads packaged layouts and a published snapshot. The host
-- opens the app for a tap, so exercise the same lifecycle a device uses.
package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
local Dashboard = require("domain.dashboard")
local json = require("tests.json")
local function read(path)
    local file = assert(io.open("app/" .. path,"rb"))
    local content = file:read("a")
    file:close()
    return json.decode(content)
end

local widget = read("manifest.json").widgets[1]
assert(widget.id == "bible" and widget.lock == false)
for size,box in pairs({["1x1"]={212,212},["2x1"]={440,212},["2x2"]={440,440}}) do
    local layout = read(widget.layouts[size])
    local fields = {}
    for _,node in ipairs(layout.nodes) do
        assert(node.x >= 0 and node.y >= 0 and node.w > 0 and node.h > 0)
        assert(node.x+node.w <= box[1] and node.y+node.h <= box[2])
        if node.field then fields[node.field] = true end
        if node.type == "image" then assert(node.value == "bible"); fields.icon = true end
        if node.type == "text" then assert((node.lines or 1) <= 8) end
    end
    assert(fields.icon and #layout.nodes <= 48)
    if size == "1x1" then assert(#layout.nodes == 1)
    else assert(fields.reference and fields.edition and fields.verse) end
end

dofile("app/index.lua")
local ctx,g = Support.new()
local last, writes = nil,0
ctx.widget = {}
function ctx.widget:publish(id,snapshot)
    assert(id == widget.id and snapshot.images.bible)
    assert(utf8.len(snapshot.verse) and #json.encode(snapshot) <= 4096)
    assert(not json.encode(snapshot):find("private",1,true))
    last,writes = snapshot,writes+1
    return true
end
ctx.state.sleepMode,ctx.state.favorite = "favorite",{text="private favorite"}
function ctx.clock:now() return {valid=true,year=2026,month=12,day=25} end
local feed = "https://raw.githubusercontent.com/trueChristian/daily-scripture/refs/heads/master/README.json"
local api = "https://api.getbible.net/v2/kjv/"
ctx.responses[feed] = [[{"date":"2026-12-25","name":"1 Timothy 1:5"}]]
ctx.responses[api.."books.json"] = [[{"54":{"nr":54,"name":"1 Timothy","abbreviation":"kjv"}}]]
ctx.responses[api.."54/1.json"] = [[{"abbreviation":"kjv","book_nr":54,"book_name":"1 Timothy",
    "chapter":1,"verses":[{"verse":5,"text":"Daily passage."},{"verse":7,"text":"Last passage."}]}]]
on_load(ctx)
assert(writes == 0) -- No provisional John 3 while the daily request is running.
ctx:drain()
on_draw(ctx,g)
assert(writes == 1 and last.reference == "1 Timothy 1:5" and last.verse == "Daily passage.")
assert(last.edition == "KJV" and ctx.requests == 3)
on_input(ctx,{type="key",key="down",phase="down"})
on_draw(ctx,g)
assert(writes == 1)
on_leave()
assert(last.reference == "1 Timothy 1:7" and last.verse == "Last passage.")
assert(ctx.state.last.v == 7 and ctx:save_state())

-- Tapping any size reopens the same location without a second fetch.
ctx.state.offline = true
ctx.launch = {source="widget",widget=widget.id}
on_load(ctx)
ctx:drain()
on_draw(ctx,g)
on_input(ctx,{type="key",key="ok",phase="down"})
on_draw(ctx,g)
assert(table.concat(g.texts):find("1 Timothy 1:7",1,true))
on_leave()
assert(ctx.requests == 3 and last.verse == "Last passage.")

-- A removed card must not replace the previous snapshot with the starter.
ctx.state.translation = "aov"
ctx.state.last = {tr="aov",book="43",name="Johannes",ch=1,v=4}
local prior = writes
on_load(ctx)
ctx:drain()
on_leave()
assert(writes == prior and ctx.state.last.tr == "aov")

local reader = {name="Johannes",ch=3,index=1,tr="aov",
    verses={{id=16,text=("字é"):rep(800),note="private note",marked=true}}}
assert(Dashboard.publish(ctx,reader))
assert(last.reference == "Johannes 3:16" and last.edition == "AOV" and last.verse:sub(-3) == "…")
function ctx.widget:sizes()
    return {["1x1"]={w=212,h=212},["2x2"]={w=440,h=440}}
end
assert(Dashboard.refresh(ctx,reader)=="1×1   2×2")
local warning
ctx.log = {warn=function(_,message) warning = message end}
function ctx.widget:publish() return nil,"not_found" end
local result,err = Dashboard.refresh(ctx,reader)
assert(not result and err=="not_found")
assert(warning:find("not_found",1,true) and not warning:find("private",1,true))
ctx.widget = nil
result,err = Dashboard.refresh(ctx,reader)
assert(not result and err=="not_supported" and writes==prior+2)
print("Dashboard icon, verse layouts, daily opening, offline resume and privacy passed")
