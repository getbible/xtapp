-- The radio may sleep between two page turns. A user-requested, missing
-- chapter can wake it. Saved text and the explicit Offline switch must not.
package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
local Bible = require("domain.bible")
local I = require("domain.i18n")
local json = require("tests.json")
dofile("app/index.lua")

local root = "https://api.getbible.net/v2/kjv/"
local names = {["43"]="John", ["44"]="Acts"}
local replies, books = {}, {}
for book,name in pairs(names) do
    books[book] = {nr=tonumber(book),abbreviation="kjv",name=name}
    local chapters = {}
    for _,ch in ipairs(book=="43" and {19,20,21} or {1,2}) do
        local key = book .. "/" .. ch
        chapters[tostring(ch)] = {book_nr=tonumber(book),abbreviation="kjv",chapter=ch}
        local verses = {}
        for v=1,ch==19 and 25 or 1 do
            verses[v] = {verse=v,text=name .. " " .. ch .. " line " .. v}
        end
        replies[root .. key .. ".json"] = json.encode({abbreviation="kjv",book_nr=tonumber(book),
            book_name=name,chapter=ch,verses=verses})
    end
    replies[root .. book .. "/chapters.json"] = json.encode(chapters)
end
replies[root .. "books.json"] = json.encode(books)

local ctx, g, radio
local function draw(expected)
    ctx:drain()
    on_draw(ctx,g)
    local text = table.concat(g.texts,"\n")
    if expected then assert(text:find(expected,1,true),"Missing "..expected.." in "..text) end
    return text
end
local function key(name, expected)
    assert(on_input(ctx,{type="key",key=name,phase=name=="back" and "up" or "down"}))
    return draw(expected)
end
local function footer(x,expected)
    assert(on_input(ctx,{type="pointer",gesture="tap",phase="up",x=x,y=780}))
    return draw(expected)
end

local function start(book,ch,options)
    -- Write an actual v2 card using a separate host, then cold-start the app.
    local prior = Support.new()
    prior.responses = replies
    local function saved(rows,err) assert(rows and not err,err) end
    if not options.sparse then
        Bible.books(prior,"kjv",false,saved)
        prior:drain()
        for id in pairs(names) do
            Bible.chapters(prior,"kjv",id,false,saved)
            prior:drain()
        end
    end
    Bible.verses(prior,"kjv",book,ch,false,saved)
    prior:drain()
    if options.also then
        Bible.verses(prior,"kjv",book,options.also,false,saved)
        prior:drain()
    end
    ctx,g = Support.new(480,800)
    ctx.files.data = prior.files.data
    ctx.state.translation,ctx.state.offline = "kjv",options.offline
    ctx.state.last = {tr="kjv",book=book,name=names[book],ch=ch,v=options.verse or 1}
    ctx.input.pointer = options.touch == true
    ctx.device = {radios=function() return {wifi_connected=radio} end}
    radio = false
    for url,value in pairs(replies) do ctx.responses[url] = value end
    local request = ctx.net.request
    function ctx.net:request(opts,receive)
        -- Model firmware joining Wi-Fi just in time for the first request.
        assert(not ctx.state.offline,"The Offline switch was ignored")
        return request(self,opts,function(host,res)
            if res.ok then radio=true end
            receive(host,res)
        end)
    end
    on_load(ctx)
    local text = draw(names[book] .. " " .. ch .. "  •  KJV")
    assert(ctx.requests==0 and not radio,"Restoring a saved page woke Wi-Fi")
    return text
end

-- Classic. Previous opens the last page of a newly fetched chapter.
start("43",20,{})
key("left","John 19 line 25")
assert(ctx.requests==1 and ctx.urls[1]==root.."43/19.json" and radio)
radio=false
key("right","John 20 line 1")
assert(ctx.requests==1 and not radio)
key("right","John 21 line 1")
assert(ctx.requests==2 and ctx.urls[2]==root.."43/21.json" and radio)
radio=false
key("right","Acts 1 line 1")
assert(ctx.requests==3 and ctx.urls[3]==root.."44/1.json" and radio)
radio=false
key("left","John 21 line 1")
key("right","Acts 1 line 1")
assert(ctx.requests==3 and not radio)

-- A failed reconnect leaves the exact page available. Another turn can retry.
local page = start("43",19,{verse=25,touch=true})
local url = root.."43/20.json"
ctx.responses[url] = {ok=false,status=0,err="timeout"}
footer(450,"Error")
assert(ctx.requests>0 and not radio)
for _,attempt in ipairs(ctx.urls) do assert(attempt==url) end
assert(key("back")==page)
ctx.responses[url] = replies[url]
footer(450,"John 20 line 1")
local count = ctx.requests
radio=false
footer(30,"John 19 line 25")
assert(ctx.requests==count and not radio)

-- The host, not a disconnected radio flag, determines whether Wi-Fi failed.
-- Check the visible message with and without an interface translation.
for _,language in ipairs({"en","af"}) do
    start("43",20,{})
    I.select(ctx,"kjv",language)
    local nextUrl = root.."43/21.json"
    ctx.responses[nextUrl] = {ok=false,status=0,err="no_network"}
    assert(on_input(ctx,{type="key",key="right",phase="down"}))
    assert(ctx.requests==1 and ctx.urls[1]==nextUrl and ctx.net.busy and not radio)
    on_draw(ctx,g)
    local message = I.t("Download failed")
    assert(language=="en" or message~="Download failed")
    local pending = table.concat(g.texts,"\n")
    assert(pending:find("Wi-Fi",1,true) and not pending:find(message,1,true))
    local failure = draw(message)
    assert(failure:find(I.t("Try again"),1,true) and not failure:find("no_network",1,true))
    key("back","John 20 line 1")
end

-- The user's Offline preference wins even when a chapter is missing.
local saved = start("43",20,{offline=true})
key("right","Unavailable offline")
assert(key("back")==saved)
key("left","Unavailable offline")
assert(key("back")==saved and ctx.requests==0)
start("43",20,{offline=true,also=21})
key("right","John 21 line 1")
key("left","John 20 line 1")
assert(ctx.requests==0 and not radio)

-- Directly saved chapters need no online metadata to read in sequence.
-- A gap between two saved chapters must not silently skip the missing one.
start("43",20,{sparse=true,also=21})
key("right","John 21 line 1")
key("left","John 20 line 1")
assert(ctx.requests==0 and not radio)
start("43",19,{sparse=true,also=21,verse=25})
key("right","John 20 line 1")
assert(ctx.requests>0 and radio)
start("43",19,{sparse=true,also=21,verse=25,offline=true})
key("right","Unavailable offline")
key("back","John 19 line 25")
assert(ctx.requests==0 and not radio)

-- A direct search hit may be all that exists on the card. It is not the
-- end of the edition. Discover the previous book and fetch its last chapter.
start("44",1,{sparse=true})
key("left","John 21 line 1")
assert(ctx.requests>0 and radio)
on_leave()
assert(ctx.state.last.book=="43" and ctx.state.last.ch==21)
print("Missing chapter reconnect, cached and offline paging, retry and cross-book navigation passed")
