package.path = "app/?.lua;" .. package.path
local Api = require("domain.api")
local Support = require("tests.support")
local agent = "XTAppGetBible/1.0"

-- Inspect what Lua hands to the SDK, independently of any subsequent
-- browser or firmware rewriting of the HTTP headers.
local function host(replies)
    local ctx = Support.new()
    local request = ctx.net.request
    ctx.sent = {}
    function ctx.net:request(opts, receive)
        ctx.sent[#ctx.sent+1] = opts
        local reply = assert(table.remove(replies,1),"Unexpected request")
        if reply == "reject" then return nil,"invalid_argument" end
        ctx.responses[opts.url] = reply
        return request(self,opts,receive)
    end
    return ctx
end

local function run(ctx,opts)
    local result
    assert(Api.request(ctx,opts,function(_,reply)
        assert(not result)
        result = reply
    end))
    ctx:drain()
    return assert(result)
end

local opts = {url="https://api.getbible.net/v2/kjv.json",headers={Range="bytes=0-0",
    ["Accept-Encoding"]="identity"}}
local ctx = host({"scripture","scripture"})
assert(run(ctx,opts).status==206)
assert(run(ctx,opts).status==206)
for _,req in ipairs(ctx.sent) do
    assert(req.headers["User-Agent"]==agent and req.headers["Accept-Encoding"]=="identity")
end
assert(not opts.headers["User-Agent"])

local search = {url="https://search.getbible.net/v2/kjv",method="POST",body="{}",
    headers={["Content-Type"]="application/json"}}
local blocked = {ok=false,status=0,err="io_error"}
ctx = host({blocked,"response","next page"})
assert(run(ctx,search).ok and run(ctx,search).ok)
assert(#ctx.sent==3 and ctx.sent[1].headers["User-Agent"]==agent)
for i,req in ipairs(ctx.sent) do
    assert(req.method=="POST" and req.body=="{}" and req.headers["Content-Type"]=="application/json")
    if i>1 then assert(not req.headers["User-Agent"]) end
end

local query = {url="https://query.getbible.net/v2/kjv"}
ctx = host({"reject","response"})
assert(run(ctx,query).ok and ctx.sent[1].headers["User-Agent"]==agent and ctx.sent[2]==query)
local topics = {url="https://bookmarks.getbible.net/v1/index.json"}
ctx = host({blocked,"response"})
local job = assert(Api.request(ctx,topics,function() error("Cancelled request completed") end))
assert(ctx:tick() and #ctx.sent==2)
job:cancel()
ctx:drain()
assert(not ctx.net.busy)
local study = {url="https://dictionaries.getbible.net/v1/index.json"}
ctx = host({{ok=false,status=0,err="no_network"},{ok=true,status=200,err="io_error"}})
assert(run(ctx,study).err=="no_network" and run(ctx,study).err=="io_error")
assert(#ctx.sent==2 and ctx.sent[1].headers["User-Agent"]==agent)
print("API user agent, original headers, browser fallback and cancellation passed")
