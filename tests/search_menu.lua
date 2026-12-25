-- Exercise the public reader and actual search jobs through rendered controls.
package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
dofile("app/index.lua")
local ctx, g, labels
local function draw()
    ctx:drain()
    labels = {}
    on_draw(ctx,g)
end
local function find(text)
    return assert(labels[text], "Missing "..text.." on "..table.concat(g.texts," / "))
end
local function key(name, count)
    for _=1,count or 1 do
        assert(on_input(ctx,{type="key",key=name,phase=name=="back" and "up" or "down"}))
        draw()
    end
end
local function tap(x,y)
    assert(on_input(ctx,{type="pointer",phase="up",gesture="tap",x=x,y=y}))
    draw()
end
local function press(text)
    local target = find(text)
    tap(target.x,target.y)
end
local function answer(value)
    ctx.input:answer(value)
    draw()
end
local function start(w,h,pointer,offline,keepKeyboard)
    ctx,g = Support.new(w,h)
    ctx.input.pointer = pointer
    ctx.input.keys = {up=true,down=true,left=true,right=true,ok=true,back=true}
    ctx.state.offline = offline
    local textBox = g.text_box
    function g:text_box(x,y,width,height,text,opts)
        -- If the grid footer repeats the current book, tap the cell itself.
        labels[text] = labels[text] or {x=x+width//2,y=y+height//2,active=opts.color==0}
        return textBox(self,x,y,width,height,text,opts)
    end
    on_load(ctx)
    draw()
    find("John 3  •  KJV")
    if pointer then
        local large = math.min(w,h) >= 700
        tap(w-(large and 26 or 16)-(large and 60 or 50)*5//2,21)
    else
        key("back")
        key("down",3)
        key("ok")
    end
    assert(not labels["Online search"] and not labels["Search saved chapters"])
    assert(ctx.input.prompt.title == "Search" and ctx.input.prompt.text == "")
    if keepKeyboard then return end
    answer(nil) -- Cancel the first keyboard to choose filters.
    find("Search")
end

-- Scope, book and word controls are direct taps, even after rotating a live
-- form. Check all rows, including the two buttons at the very bottom.
for _, size in ipairs({{480,800},{552,768},{758,1024}}) do
    start(size[1],size[2],true)
    for _,wide in ipairs({false,true}) do
        if wide then
            ctx.screen.width,ctx.screen.height = size[2],size[1]
            draw()
        end
        assert((find("Whole Bible").y == find("New Testament").y) == wide)
        for _, name in ipairs({"Old Testament","Deuterocanon","New Testament","Whole Bible"}) do
            press(name)
            assert(find(name).active)
            find("Search scope  •  "..name)
        end
        press("John")
        find("Search scope  •  John")
        assert(not find("Whole Bible").active)
        press("John")
        find("Search scope  •  Whole Bible")
        press("Any word")
        assert(find("Any word").active and not find("All words").active)
        press("Exact phrase")
        press("Partial word")
        assert(find("Exact phrase").active and find("Partial word").active)
        press("More filters  ›")
        assert(not labels["Words apart"])
        press("Back")
        press("Reset filters")
        assert(find("All words").active and find("Exact word").active)
    end
    assert(ctx.requests == 0)
end

-- Select in reverse order. Editing, then backing out of the grid, must
-- preserve both applied books and the active testament.
start(480,800,true)
press("New Testament")
press("Books  ›")
assert(not labels.Genesis)
press("John")
press("Luke")
press("Apply  •  2 selected books")
press("Luke, John  ›")
press("Luke")
find("Apply  •  John")
press("Back")
find("Search scope  •  Luke, John")
press("Partial word")
press("More filters  ›")
press("Case")
press("Accents")
find("Match letter case")
find("Match accents")
press("Exclude words")
answer("light,  evil")
find("light evil")
press("Words apart")
answer("101")
find("0–100")
press("Back")
press("Words apart")
answer("8")
press("Result order")
press("Best match")
press("Results / Page")
answer("1")
press("Back")
assert(find("More filters  ›").active and ctx.requests == 0)

local root = "https://search.getbible.net/v2/kjv?q=God%20world"
local filters = "&scope=new_testament&books=42,43&exclude=light&exclude=evil" ..
    "&sort=relevance&match=substring&case_sensitive=true&diacritics=exact&proximity=8"
local john = assert(ctx.json:decode(ctx.package:read("john3.json")))
local function reply(url,offset,verse,more)
    ctx.responses[url] = assert(ctx.json:encode({
        query={kind="search",translation="kjv",sha="r1",offset=offset,
            returned=1,total=more and 2 or offset+1,has_more=more},
        results={kjv_43_3={abbreviation="kjv",book_nr=43,book_name="John",chapter=3,
            verses={{verse=verse,text=john[verse].text}}}},
        matches={{book_nr=43,chapter=3,verse=verse}}
    }))
end
reply(root.."&limit=1&offset=0"..filters,0,16,true)
reply(root.."&limit=1&offset=1"..filters,1,17,false)
reply(root.."&limit=7&offset=0",0,16,false)
ctx.device = {radios=function() return {wifi_connected=false} end}
press("Search")
answer("God world")
find("KJV  •  Results  2")
find("1–1 / 2")
find("John 3:16")
tap(450,780)
find("2–2 / 2")
find("John 3:17")
assert(not labels["Load more results"] and not labels["John 3:16"])
tap(30,780)
find("John 3:16")
tap(450,780)
press("John 3:17")
find("John 3  •  KJV")
tap(339,21)
find("John 3:17")
assert(ctx.requests == 2 and not ctx.input.prompt,"Revisiting a hit repeated the search")
press("Back")
assert(find("Partial word").active and find("More filters  ›").active)
press("God world  ›")
assert(ctx.input.prompt.text == "God world")
answer(nil)
press("Reset filters")
assert(not find("More filters  ›").active and find("Whole Bible").active)
find("God world  ›")
press("Search")
press("John 3:16")
find("John 3  •  KJV")
assert(ctx.requests == 3)
on_leave(ctx)
assert(ctx.state.last.v == 16)

-- A failed connection triggers a card search. Repeating the search retries
-- online. A valid empty result must not be replaced with local matches.
start(480,800,true,false,true)
local url = root.."&limit=7&offset=0"
ctx.responses[url] = {ok=false,status=0,err="no_network"}
answer("God world")
find("John 3:16")
find("KJV  •  Offline")
assert(ctx.requests == 1)
press("Back")
ctx.responses[url] = '{"query":{"total":0,"returned":0},"matches":[],"results":{}}'
press("Search")
find("KJV  •  Results  0")
find("No verses match these filters.")
assert(ctx.requests == 2 and not labels["John 3:16"])
press("Back")
press("Clear search")
assert(not labels["God world  ›"] and not ctx.storage:exists("search-v1.json"))
press("Search")
assert(ctx.input.prompt.text == "")

-- Keep keyboard and result positions on Classic too. No field re-entry or
-- navigation through a separate source menu is needed.
start(480,800,false,false,true)
ctx.responses[url] = ctx.json:encode({
    query={kind="search",total=2,returned=2,translation="kjv",offset=0,has_more=false},
    results={kjv_43_3={abbreviation="kjv",book_nr=43,book_name="John",chapter=3,
        verses={{verse=16,text=john[16].text},{verse=17,text=john[17].text}}}},
})
answer("God world")
key("down")
key("ok")
find("John 3  •  KJV")
key("back")
key("down",3)
key("ok")
assert(find("John 3:17").active and ctx.requests == 1)
key("back")
key("down")
key("ok")
assert(ctx.input.prompt.text == "God world")
answer(nil)

-- Explicit Offline mode shares the same controls. Changing word mode
-- applies to the previous query without opening the keyboard again.
start(800,480,true,true)
press("Exact phrase")
press("Search")
answer("God world")
find("No verses match these filters.")
press("Back")
press("All words")
press("Search")
find("John 3:16")
find("John 3:17")
assert(ctx.requests == 0)

-- Classic has no pointer. Apply is reachable from the grid edge, separately
-- from checking a book. Use the same controls to page a saved search offline.
start(480,800,false,true)
assert(not labels["Back"])
key("down")
key("ok")
key("down",2)
key("ok")
find("New Testament")
key("down")
key("ok")
assert(find("John").active)
key("ok")
key("left")
key("ok")
key("up")
find("OK   Apply  •  2 selected books")
key("ok")
find("Search scope  •  Luke, John")
key("down",3)
key("ok")
find("More filters")
key("down",5)
key("ok")
answer("1")
key("back")
key("up",5)
key("ok")
answer("world")
find("John 3:16")
key("down")
find("John 3:17")
key("ok")
on_leave(ctx)
assert(ctx.state.last.v == 17 and ctx.requests == 0)
print("Touch and Classic search controls, multiple books, filters, reset and pagination passed")
