package.path = "app/?.lua;" .. package.path
local Search = require("domain.online_search")
local ctx = require("tests.support").new()
local root = "https://search.getbible.net/v2/kjv"
local requests, replies, waits = {}, {}, {}
local request, after = ctx.net.request, ctx.after
function ctx.net:request(opts, receive)
    requests[#requests+1] = opts
    ctx.responses[opts.url] = table.remove(replies,1)
    return request(self, opts, receive)
end
function ctx:after(ms, fn)
    if ms > 1 then waits[#waits+1] = ms end
    return after(self, ms, fn)
end
local function run(query, options, offset, tr)
    local reply
    local op = Search.run(ctx, tr or "kjv", query, offset or 0, function(result, err)
        assert(not reply, "Duplicate search callback")
        reply = {page=result, error=err}
    end, options)
    assert(op.cancel)
    ctx:drain()
    assert(reply, "Missing search callback")
    return reply.page, reply.error
end

local doc = {
    query={kind="search", translation={abbreviation="kjv"}, sha="r1", offset=0,
        total=19, returned=3, has_more=true},
    results={
        kjv_43_3={abbreviation="kjv",book_nr=43,book_name="John",chapter=3,
            verses={{verse=2,text="Second"},{verse=16,text="Sixteenth"}}},
        kjv_42_2={abbreviation="kjv",book_nr=42,book_name="Luke",chapter=2,
            verses={{verse=14,text="Fourteenth"}}},
    },
    matches={{book_nr=43,chapter=3,verse=16},{book_nr=42,chapter=2,verse=14},{book_nr=43,chapter=3,verse=2}}
}
local function body() return assert(ctx.json:encode(doc)) end
replies = {body()}
local page = assert(run("faith & hope", {scope="new_testament", books={"42","43"},
    exclude={"love","life & death"}, sort="relevance", words="all", match="substring",
    case_sensitive=true, diacritics="exact", proximity=0, limit=3}))
assert(requests[1].url == root .. "?q=faith%20%26%20hope&limit=3&offset=0&scope=new_testament" ..
    "&books=42,43&exclude=love&exclude=life%20%26%20death&sort=relevance&match=substring" ..
    "&case_sensitive=true&diacritics=exact&proximity=0")
assert(page.more and page.total == 19 and page.offset == 0 and page.sha == "r1")
assert(page.rows[1].text == "Sixteenth" and page.rows[2].book == "42" and page.rows[3].v == 2)

-- A content change during pagination restarts the same search at zero.
doc.query.offset, doc.query.sha = 3, "r2"
replies = {body()}
doc.query.offset = 0
replies[2] = body()
page = assert(run("word", {sha="r1", words="phrase", limit=3}, 3))
assert(requests[2].url == root .. "?q=word&limit=3&offset=3&words=phrase")
assert(requests[3].url == root .. "?q=word&limit=3&offset=0&words=phrase")
assert(page.offset == 0 and page.sha == "r2")
doc.query.offset = 9998
replies = {body()}
assert(not assert(run("word", {words="any"}, 9998)).more)

doc.query = {kind="reference", translation="kjv", total=3, returned=3}
replies = {body()}
page = assert(run("John 3:16", {limit=1}))
assert(#page.rows == 3 and not page.more and not page.sha and page.offset == 0)
local empty = '{"query":{"kind":"search","total":0,"returned":0},"results":{},"matches":[]}'
replies = {empty}
page = assert(run("xyz"))
assert(requests[#requests].url == root .. "?q=xyz&limit=10&offset=0")
assert(#page.rows == 0 and not page.more and page.total == 0)
replies = {("x"):rep(131073),empty}
assert(run("word", {limit=100, scope="old_testament", diacritics="sensitive"}, 15))
assert(requests[#requests].url == root .. "?q=word&limit=10&offset=15&scope=old_testament&diacritics=exact")

-- Unicode counts as characters for the service and as encoded bytes for
-- the firmware. An oversized URL must keep the same criteria via JSON POST.
local long = ("言"):rep(500)
replies = {empty}
assert(run(long, {scope="deuterocanon", words="any", books={"70"}, exclude={"花"}, sha="old"}))
local post = requests[#requests]
assert(post.url == root and post.method == "POST" and post.headers["Content-Type"] == "application/json")
local payload = ctx.json:decode(post.body)
assert(payload.q == long and payload.words == "any" and payload.scope == "deuterocanon")
assert(payload.books[1] == "70" and payload.exclude[1] == "花" and not payload.sha)

local before = ctx.requests
assert(not run(long.."x") and not run(" ") and not run("word", nil, 10001))
assert(not run("word", nil, 0, "../bad"))
for _, invalid in ipairs({{scope="bad"},{books={"42&x"}},{limit=0},{limit=101},{sort="text"},
    {proximity=1,words="any"},{proximity=101},{exclude={("a"):rep(101)}},{case_sensitive="true"}}) do
    assert(not run("word", invalid))
end
ctx.state.offline = true
assert(not run("word") and ctx.requests == before)
ctx.state.offline = false
doc.matches[1].verse = 17
replies = {body(),"{bad"}
assert(not run("word") and not run("word"))

local busy = {ok=true, status=503, headers={["retry-after"]="3"},body='{"detail":"busy"}'}
replies = {busy, empty}
assert(run("word") and waits[1] == 3000)
replies = {busy, busy}
local failed, why = run("word")
assert(not failed and why == "busy" and #waits == 2)
local function cancelled() error("Cancelled search returned") end
replies = {empty, busy}
Search.run(ctx,"kjv","word",0,cancelled):cancel()
ctx:drain()
local op = Search.run(ctx,"kjv","word",0,cancelled)
assert(ctx:tick() and #waits == 3)
before = ctx.requests
op:cancel()
ctx:drain()
assert(ctx.requests == before)

if arg[1] then
    local sample = assert(io.open(arg[1],"rb"))
    replies = {sample:read("a")}
    sample:close()
    page = assert(run("love"))
    assert(page.more and #page.rows == 10 and page.total == 280 and page.sha)
    assert(page.rows[1].name == "Genesis" and page.rows[1].ch == 27 and page.rows[1].v == 4)
end
print("Online Search v2 filters, ordered matches, references, pagination, retries and cancellation passed")
