-- Shared reference coordinates remain separate from this reader's edits.
package.path = "app/?.lua;" .. package.path
local B = require("domain.bookmarks")
local Topics = require("domain.topics")
local Support = require("tests.support")
local ctx = Support.new()
local file = "bookmarks-v1.json"
local root = "https://bookmarks.getbible.net/v1/"
local john = {book="43",ch=3,v=16,tr="kjv",name="John",note="secret"}
local other = {book="43",ch=3,v=17,tr="aov"}
local hidden = {book="43",ch=3,v=18}
local late = {book="69",ch=2,v=3}
local function find(rows, id)
    for _, t in ipairs(rows) do if t.id == id then return t end end
    error("Missing topic "..id)
end
local function coordinates(topic)
    local ids = {}
    for i, v in ipairs(topic.verses) do ids[i] = table.concat(v,"/") end
    return table.concat(ids," ")
end

local function fetch(lang,offline,refresh)
    local result
    Topics.get(ctx,lang,offline,function(rows,err)
        assert(rows and not err,err)
        result = rows
    end,refresh)
    ctx:drain()
    return assert(result)
end
local function publish(version, verses)
    ctx.responses[root.."index.json"] = ctx.json:encode({schema_version=1, catalog_version=version,
        checksum=string.rep(tostring(version),64), locales={"af","en"},
        counts={topics=2,verses=#verses+1}})
    ctx.responses[root.."catalog.json"] = ctx.json:encode({schema_version=1,topics={
        {id="hope",name="Hope",verses=verses},
        {id="charity",name="Charity",verses={{40,5,7}}}
    }})
    ctx.responses[root.."locales/af.json"] = ctx.json:encode({schema_version=1,locale="af",
        topics={hope="Hoop",charity="Liefde"}})
end

assert(#B.list(ctx,nil) == 0)
local id = assert(B.create(ctx,nil,"  Promise  ",john))
local mine = find(B.list(ctx,nil),id)
assert(mine.personal and mine.name == "Promise" and mine.english == "Promise")
assert(B.contains(mine,{book="43",ch=3,v=16,tr="aov"}))
assert(B.toggle(ctx,mine,late) and coordinates(mine) == "43/3/16 69/2/3")
assert(B.toggle(ctx,mine,john) and B.toggle(ctx,mine,late) and #mine.verses == 0)
assert(#find(B.list(ctx,nil),id).verses == 0 and B.toggle(ctx,mine,john))
assert(not B.create(ctx,nil,"pRomIsE"))
assert(not B.create(ctx,nil,"\n \t"))
assert(not B.create(ctx,nil,string.rep("é",65)))
assert(not B.create(ctx,nil,"Another",{book="0",ch=1,v=1}))
assert(ctx.requests == 0)
local bytes = ctx.storage:read(file)
assert(not bytes:find("secret") and not bytes:find("John") and not bytes:find("kjv"))

publish(1,{{43,3,18},{1,2,1},{43,3,18},{43,3,19}})
local shared = fetch("af")
local original = ctx.storage:read("topics-v1.json")
local rows = B.list(ctx,shared)
assert(#rows == 3 and rows[1].name == "Hoop" and rows[2].name == "Liefde" and rows[3].id == id)
local hope = find(rows,"hope")
assert(not hope.personal and coordinates(hope) == "1/2/1 43/3/18 43/3/19")
assert(not B.create(ctx,rows,"Hope") and not B.create(ctx,rows,"Hoop"))
assert(not B.rename(ctx,rows,hope,"Change") and not B.remove(ctx,hope))
assert(not B.rename(ctx,rows,mine,"Charity") and mine.name == "Promise")
assert(B.rename(ctx,rows,mine,"恩典") and mine.name == "恩典")
assert(B.contains(hope,hidden) and B.toggle(ctx,hope,hidden) and not B.contains(hope,hidden))
assert(B.toggle(ctx,hope,other) and coordinates(hope) == "1/2/1 43/3/17 43/3/19")
assert(#find(shared,"hope").verses == 4 and ctx.storage:read("topics-v1.json") == original)

local function decorate(host)
    local r = {tr="another",book="43",ch=3,verses={{id=16},{id=17},{id=18},{id=19},{id=20,marked=true}}}
    assert(B.decorate(host,r))
    assert(r.verses[5].marked and not r.verses[3].marked and not r.verses[4].marked)
    return r.verses[1].marked, r.verses[2].marked
end
local a,b = decorate(ctx)
assert(a and b)
local read = ctx.storage.read
function ctx.storage:read() error("Re-read marks on page turn") end
decorate(ctx)
ctx.storage.read = read
assert(not decorate(Support.new()))
assert(decorate(ctx))

-- Simulate a new session using the same private files and a different language.
local store = ctx.storage
ctx = Support.new()
ctx.storage = store
package.loaded["domain.bookmarks"] = nil
B = require("domain.bookmarks")
rows = B.list(ctx,fetch("en",true))
hope, mine = find(rows,"hope"),find(rows,id)
assert(hope.name == "Hope" and mine.name == "恩典" and ctx.requests == 0)
assert(B.contains(hope,other) and not B.contains(hope,hidden))
assert(Topics.remove(ctx))
rows = B.list(ctx,nil)
assert(#rows == 2 and coordinates(find(rows,"hope")) == "43/3/17" and find(rows,id).personal)

-- The new release adopts our addition. It occurs once, and a previously
-- hidden verse stays hidden. Restoring that default should not star it.
publish(2,{{43,3,18},{43,3,17},{2,1,1}})
shared = fetch("en")
hope = find(B.list(ctx,shared),"hope")
assert(coordinates(hope) == "2/1/1 43/3/17")
assert(B.toggle(ctx,hope,hidden) and B.contains(hope,hidden))
a,b = decorate(ctx)
assert(a and b)
publish(3,{{43,3,18},{1,1,1}})
shared = fetch("en",false,true)
hope = find(B.list(ctx,shared),"hope")
assert(coordinates(hope) == "1/1/1 43/3/17 43/3/18")
assert(B.toggle(ctx,hope,other) and not B.contains(hope,other))
assert(B.toggle(ctx,hope,hidden) and not B.contains(hope,hidden))
assert(#B.list(ctx,nil) == 1)
a,b = decorate(ctx)
assert(a and not b)

-- Failure must never mutate the displayed row or replace good data.
local saved = ctx.storage:read(file)
local encode = ctx.json.encode
function ctx.json:encode() return nil, "limit_exceeded" end
assert(not B.toggle(ctx,mine,john) and B.contains(mine,john))
ctx.json.encode = encode
assert(not B.toggle(ctx,{id="bad",verses={}},other) and ctx.storage:read(file) == saved)
ctx.storage.failWrite = true
assert(not B.create(ctx,shared,"Fail") and not B.rename(ctx,shared,mine,"Fail"))
assert(not B.toggle(ctx,mine,john) and not B.toggle(ctx,hope,other))
assert(not B.remove(ctx,mine) and mine.name == "恩典" and B.contains(mine,john))
assert(not B.contains(hope,other) and ctx.storage:read(file) == saved)
ctx.storage.failWrite, ctx.storage.failRead = nil, true
assert(not B.list(ctx,shared) and not B.create(ctx,shared,"Fail"))
ctx.storage.failRead = nil
assert(ctx.storage:read(file) == saved)
for _, raw in ipairs({"invalid", "{}", [[{"next":2,"topics":{"my:1":{"name":"X","refs":{"0/1/1":true}}}}]]}) do
    assert(ctx.storage:write(file,raw))
    assert(not B.list(ctx,nil) and not B.toggle(ctx,mine,john) and not B.remove(ctx,mine))
    assert(ctx.storage:read(file) == raw)
end
assert(ctx.storage:write(file,saved) and B.remove(ctx,mine))
assert(not B.toggle(ctx,mine,john) and #B.list(ctx,nil) == 0 and not decorate(ctx))
local replacement = assert(B.create(ctx,shared,"恩典"))
assert(replacement ~= id)
print("Private topic edits, shared refresh, marks, offline recovery and atomic failures passed")
