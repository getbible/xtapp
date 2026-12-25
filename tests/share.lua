-- Exercise touch, hardware keys and the same QR renderer as About, offline.
package.path = "app/?.lua;" .. package.path
local Share = require("share_menu")
local N = require("navigation")
local ctx, g = require("tests.support").new()
ctx.input.pointer, ctx.state.offline = true, true
local qr, grid, checks
ctx.device = {display=function() return {dark=false} end}
ctx.qr = {}
function ctx.qr:encode(url, options)
    assert(not qr and #url <= 1024)
    qr = {url=url,width=options.size,height=options.size,release=function() qr=nil end}
    return qr
end
local original = N.grid
function N.grid(...)
    grid = original(...)
    return grid
end
local polyline = g.polyline
function g:polyline(points, style)
    if style and style.color then checks = checks + 1 end
    polyline(self, points, style)
end
local function draw()
    checks = 0
    N.draw(g)
    return table.concat(g.texts,"\n")
end
local function key(name)
    assert(N.input({type="key",key=name, phase=name=="back" and "up" or "down"}))
    return draw()
end
local function tap(x,y)
    assert(N.input({type="pointer",phase="up",gesture="tap",x=x,y=y}))
    return draw()
end
local function cell(index)
    local m = grid._layout
    local at = index - m.first
    assert(at >= 0 and index <= m.last)
    return tap(m.left + (at % m.columns)*m.cell + m.cell//2,
        m.top + (at // m.columns)*m.row + m.row//2)
end

local reader = {tr="kjv",book="58",name="Hebrews",ch=7,index=3,verses={}}
for i,n in ipairs({1,2,4,5,6,7,9}) do
    reader.verses[i] = {id=n,text="Private test",note="Never share",marked=true}
end
N.init(ctx)
N.menu("Study","",{{label="Parent"}})
Share.open(ctx,reader)
assert(draw():find("Hebrews 7:4",1,true))
local base = "https://getbible.life/kjv/Hebrews/7/"
key("ok")
assert(qr.url == base.."4")
key("back")
assert(not qr)
key("down")
key("ok")
key("right")
key("ok")
assert(qr.url == base.."4-5")
key("back")
cell(1)
-- Omitted verse 3 stays omitted, including when selecting backwards.
assert(qr.url == base.."1-2,4")
key("back")
key("back")
key("down")
key("ok")
assert(checks == 1)
cell(7)
assert(checks == 2)
tap(200,grid._layout.bottom+16)
assert(qr.url == base.."4-4,9")
key("back")
cell(4)
assert(checks == 3)
key("up")
assert(grid.actionFocus and checks == 3)
key("ok")
assert(qr.url == base.."4-5,9")
key("back")
assert(not qr)
key("down")
assert(grid.index == 4 and not grid.actionFocus)
cell(4)
cell(7)
cell(3)
assert(checks == 0)
assert(tap(200,grid._layout.bottom+16):find("Select a verse",1,true) and not qr)
key("back")
key("back")
assert(key("back"):find("Parent",1,true))
assert(reader.index == 3 and reader.verses[3].note=="Never share" and ctx.requests == 0)

-- Canonical names are independent of the UI language and any local title.
reader.tr,reader.book,reader.name = "aov","54","1 Timoteus"
Share.open(ctx,reader)
draw()
key("ok")
assert(qr.url == "https://getbible.life/aov/1%20Timothy/7/4")
key("back")
key("back")
reader.book,reader.name = "79","Additional"
Share.open(ctx,reader)
draw()
key("ok")
assert(qr.url == "https://getbible.life/aov/79/7/4")
key("back")
key("back")

reader.tr,reader.book,reader.name,reader.ch,reader.index = "kjv","19","Psalms",119,1
reader.verses = {}
for i=1,176 do reader.verses[i]={id=i,text="Verse"} end
Share.open(ctx,reader)
draw()
key("down")
key("down")
key("ok")
local firstPage = grid._layout.per
while grid.index + grid._layout.columns <= firstPage do key("down") end
key("down")
assert(grid.actionFocus)
key("down")
assert(not grid.actionFocus and grid.index == firstPage+1)
key("up")
assert(grid.actionFocus)
key("up")
assert(not grid.actionFocus and grid.index < firstPage)
-- A long link retains every selected number when the caption is clipped.
local ids = {"1-1"}
for n=3,175,2 do
    if n > grid._layout.last then tap(460,grid._layout.footer+4) end
    cell(n)
    ids[#ids+1] = tostring(n)
end
tap(240,grid._layout.bottom+16)
local full = "https://getbible.life/kjv/Psalms/119/" .. table.concat(ids,",")
for _, size in ipairs({{480,800},{552,768},{758,1024},{800,480},{768,552},{1024,758}}) do
    ctx.screen.width, ctx.screen.height = size[1],size[2]
    draw()
    assert(qr.url == full)
end
key("back")
assert(not qr and grid.index == 175 and ctx.requests == 0)
key("back")
key("back")
local encoder = ctx.qr
ctx.qr = nil
Share.open(ctx,reader)
draw()
assert(key("ok"):find("https://getbible.life/kjv/Psalms/119/1",1,true))

-- Open the reader's Share action through the same path as Classic keys.
ctx, g = require("tests.support").new(480,800)
ctx.qr = encoder
ctx.input.pointer, ctx.state.offline = false,true
ctx.device = {display=function() return {dark=true} end}
dofile("app/index.lua")
on_load(ctx)
draw()
assert(key("ok"):find("Share",1,true))
key("down")
key("down")
assert(key("ok"):find("Verse range",1,true))
key("ok")
assert(qr.url == "https://getbible.life/kjv/John/3/1")
key("back")
assert(not qr and ctx.requests == 0)
print("Offline QR links, verse sets, exact ranges, grid paging and image release passed")
