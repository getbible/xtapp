-- Exercise a bounded search session independently from the UI. Pass a
-- directory containing love-{0,10,20,30}.json for an optional v2 replay.
package.path = "app/?.lua;" .. package.path
local Session = require("domain.search_session")
local Support = require("tests.support")
local Jobs = require("domain.jobs")
local ctx = Support.new()
local root = "https://search.getbible.net/v2/kjv?q=love&limit=10&offset="
local function response(offset,sha)
    local verses = {}
    for i=1,10 do verses[i]={verse=offset+i,text="Love "..(offset+i)} end
    return ctx.json:encode({
        query={kind="search",translation="kjv",total=280,returned=10,offset=offset,
            has_more=true,sha=sha or "v1"},
        results={kjv_1_1={book_nr=1,book_name="Genesis",chapter=1,abbreviation="kjv",verses=verses}},
    })
end
for offset=0,30,10 do
    if arg[1] then
        local file=assert(io.open(arg[1].."/love-"..offset..".json","rb"))
        ctx.responses[root..offset]=file:read("a")
        file:close()
    else ctx.responses[root..offset]=response(offset) end
end
local search = Session.get(ctx,"kjv")
search.query = "love"
local function load(direction,expected)
    local result,err
    search:load(direction,10,function() return ctx.json:decode(ctx.package:read("john3.json")) end,
        function(page,issue) result,err=page,issue end,function() end)
    ctx:drain()
    if not expected then assert(not result and err); return err end
    assert(result and result.offset==expected,err or "Bad offset")
    assert(#search.pages<=3)
    return result
end
for offset=0,30,10 do
    local page = load(offset==0 and 0 or 1,offset)
    assert(page.total==280 and #page.rows==10 and page.more)
end
assert(ctx.requests==4)
load(-1,20)
load(-1,10)
assert(ctx.requests==4)
load(-1,0)
assert(ctx.requests==5)
load(1,10)
search:select(7)

-- Only criteria and an online position are private persistent data.
local saved = ctx.storage:read("search-v1.json")
assert(saved:find("love",1,true) and not saved:find("Genesis",1,true))
local previous = ctx
ctx = Support.new()
ctx.storage, ctx.responses = previous.storage, previous.responses
search = Session.get(ctx,"kjv")
assert(search.reopen and search.query=="love" and ctx.requests==0)
assert(load(0,10).index==7 and ctx.requests==1)

-- New source revision while paging restarts without mixing generations.
ctx.responses[root..20] = response(20,"v2")
ctx.responses[root..0] = response(0,"v2")
assert(load(1,0).sha=="v2" and #search.pages==1 and ctx.requests==3)
ctx.responses[root..10] = {ok=true,status=400,body='{"detail":"Invalid criteria"}'}
assert(load(1)=="Invalid criteria" and #search.pages==1)
ctx.responses[root..10] = {ok=false,status=0,err="timeout"}
local card = load(1,0)
assert(card.localOnly and #search.pages==1)
assert(#card.rows==0) -- The starter has “loved” and “loveth”, no exact “love”.

-- A different edition must never show cached results from this one.
search = Session.get(ctx,"aov")
assert(search.query=="love" and #search.pages==0 and not search.reopen)
search:invalidate()
search:load(0,10,function() error("Incorrect fallback") end,
    function() error("Stale callback") end,function() end)
Jobs.cancel()
ctx:drain()
assert(search:clear() and not ctx.storage:exists("search-v1.json"))
assert(search.query=="" and #search.pages==0)
print("Online first, offline fallback, position restore, revision and cache bounds passed")
