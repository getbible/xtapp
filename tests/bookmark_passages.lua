-- Run with an optional real Query v2 response for AOV John 3:16 and Romans 8:1.
package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
local N = require("navigation")
local Topics = require("domain.topics")
local Bookmarks = require("domain.bookmarks")
local Personal = require("domain.personal")
local Passages = require("bookmark_passages")
local root = "https://query.getbible.net/v2/aov/"
local john,romans = "43%203%3A16","45%208%3A1"
local url = root .. john .. "%3B" .. romans
local ctx = Support.new()
ctx.device = {radios=function() return {wifi_connected=false} end}
local function find(rows,id)
    for _,t in ipairs(rows) do if t.id==id then return t end end
    error("Missing topic "..id)
end

-- Even a first run on a disconnected device has the full localized catalogue.
local en,af = Topics.current(ctx,"en"),Topics.current(ctx,"af")
assert(#af==61 and #en==61 and ctx.requests==0)
local count = 0
for _,t in ipairs(af) do count = count+#t.verses end
assert(count==2155 and find(af,"baptism").name=="Doop")
local legacy = Support.new()
local seed = legacy.json:decode(legacy.package:read("topics.json"))
seed.index.locales = {"en"}
assert(legacy.storage:write("topics-v1.json",legacy.json:encode(seed)))
assert(find(Topics.current(legacy,"af"),"baptism").name=="Doop" and legacy.requests==0)
for old,modern in pairs({cu="ru",got="de",grc="el",ppk="id",rmq="es",tsg="tl",["zh-Hans"]="zh"}) do
    assert(find(Topics.current(ctx,old),"baptism").name==find(Topics.current(ctx,modern),"baptism").name)
end
local ref = {tr="aov",book="43",ch=3,v=16}
local id = assert(Bookmarks.create(ctx,af,"Studie",ref))
local other = assert(Bookmarks.create(ctx,af,"Gesin",ref))
ref.tr = "kjv"
local list = assert(Bookmarks.list(ctx,en))
assert(Bookmarks.contains(find(list,id),ref) and Bookmarks.contains(find(list,other),ref))
local shared = find(list,"adultery")
local old = shared.verses[1]
local hide = {book=tostring(old[1]),ch=old[2],v=old[3],tr="kjv"}
assert(Bookmarks.toggle(ctx,shared,hide))
local localized = find(Bookmarks.list(ctx,af),shared.id)
assert(localized.name=="Owerspel" and not Bookmarks.contains(localized,hide))
assert(Bookmarks.toggle(ctx,localized,hide))
assert(Bookmarks.contains(find(Bookmarks.list(ctx,en),shared.id),hide))
assert(ctx.requests==0)

local reader = {tr="aov",book="1",name="Genesis",ch=1,verses={{id=1,text="On the card"}}}
local page = {items={}}
local function add(book,ch,v)
    page.items[#page.items+1] = {ref={book=book,ch=ch,v=v,name="#"..book}}
end
add("1",1,1)
add("43",3,16)
add("45",8,1)
add("45",9,1)
N.init(ctx)
local passages = Passages.new(ctx,reader,page)
local function reply(book,ch,v,name,text)
    return {abbreviation="aov",book_nr=book,chapter=ch,book_name=name,verses={{verse=v,text=text}}}
end
local payload = {aov_43_3=reply(43,3,16,"Johannes","Want so lief het God die wêreld gehad"),
    aov_45_8=reply(45,8,1,"Romeine","Daar is dan nou")}
if arg[1] then
    local f = assert(io.open(arg[1],"rb"))
    payload = assert(ctx.json:decode(f:read("a")))
    f:close()
end
ctx.responses[url] = ctx.json:encode(payload)
page.onVisible(1,3)
ctx:drain()
assert(ctx.requests==1 and ctx.urls[1]==url)
assert(page.items[1].detail=="On the card")
assert(page.items[2].detail:find("Want so lief",1,true) and page.items[2].label=="Johannes 3:16")
assert(page.items[3].label=="Romeine 8:1" and page.items[3].detail==payload.aov_45_8.verses[1].text)
assert(not page.items[4].detail)
page.onVisible(1,3)
ctx:drain()
assert(ctx.requests==1,"Repainting repeated the query")
page.onVisible(4,4)
assert(ctx:tick() and ctx.net.busy)
page.onHide()
ctx:drain()
assert(not ctx.net.busy and not N.background)
ctx.state.offline = true
page.onVisible(1,3)
ctx:drain()
assert(page.items[2].detail=="Unavailable offline" and page.items[1].detail=="On the card")
assert(ctx.requests==2)
ctx.state.offline = false
page.onHide()

-- A missing verse invalidates a multi-reference HTTP request. Ensure the
-- other rows resolve, and a network outage settles every remaining row.
ctx.responses[url] = {ok=true,status=404}
ctx.responses[root..john] = {ok=true,status=404}
ctx.responses[root..romans] = ctx.json:encode(payload)
page.onVisible(1,3)
ctx:drain()
assert(page.items[2].detail=="No results" and page.items[3].detail==payload.aov_45_8.verses[1].text)
page.onHide()
ctx.responses[root..john] = {ok=false,status=0,err="no_network"}
page.onVisible(1,3)
ctx:drain()
assert(page.items[1].detail=="On the card")
assert(page.items[2].detail=="Unavailable offline" and page.items[3].detail=="Unavailable offline")
assert(not N.background)

-- A failed legacy read is never authorization to overwrite the old notes.
for _,bad in ipairs({'{"other":"shape"}','[{"tr":"kjv","book":"John","ch":3,"v":16,"name":"John","marked":true}]'}) do
    assert(ctx.storage:write("personal-v1.json",bad))
    Personal.load(ctx)
    assert(not Personal.unmark(ctx,ref) and not Personal.save(ctx,ref,false,"A note"))
    assert(ctx.storage:read("personal-v1.json")==bad)
end
print("Shared catalogue, cross-edition topics, visible Query v2 batches, cancellation and missing verses passed")
