-- Real study parser, navigation and rendering against a compact chapter.
package.path = "app/?.lua;" .. package.path
local N = require("navigation")
local Menu = require("study_menu")
local ctx, g = require("tests.support").new(480, 400)
ctx.state.favoriteCommentaries = {tsk="Treasury"}
ctx.state.size = 24
local current
local show = N.show
function N.show(screen)
    current = screen
    return show(screen)
end
local function draw()
    ctx:drain()
    N.draw(g)
    return table.concat(g.texts, "\n")
end
local function key(name)
    assert(N.input({type="key", phase=name=="back" and "up" or "down", key=name}))
    return draw()
end
local function tap(x,y)
    assert(N.input({type="pointer", phase="up", gesture="tap", x=x, y=y}))
    return draw()
end

local a, b = "Lu 2:14; Ro 5:8", "15; Mt 9:13; 1Ti 1:15,16"
local text = "É. "..a.."\n"..b.."\nv. 26 vs v. 260\nfour\nfive\nsix\n"
    ..("A"):rep(24).." 2Co 5:19-21\n"
local entry = {book=43, chapter=3, verse=16, text=text, references={
    {text=a, ref="Luke 2:14", book=42, chapter=2, verse=14},
    {text=a, ref="Romans 5:8", book=45, chapter=5, verse=8},
    {text=b, ref="Matthew 9:13", book=40, chapter=9, verse=13},
    {text=b, ref="1 Timothy 1:15-16", book=54, chapter=1, verse=15, verses={15,16}},
    {text="v. 26", ref="John 3:26", book=43, chapter=3, verse=26},
    {text="v. 26", ref="Acts 18:26", book=44, chapter=18, verse=26},
    {text="2Co 5:19-21", ref="2 Corinthians 5:19-21", book=47, chapter=5, verse=19, verses={19,20,21}},
}}
local more = {book=43, chapter=3, verse=16, text="Again Lu 2:14. Jn 6:33, 17:21.", references={
    {text="Lu 2:14", ref="Luke 2:14", book=42, chapter=2, verse=14},
    {text="Jn 6:33, 17:21", ref="John 6:33", book=43, chapter=6, verse=33},
    {text="Jn 6:33, 17:21", ref="John 17:21", book=43, chapter=17, verse=21},
}}
ctx.responses["https://commentaries.getbible.net/v1/tsk/43/3.json"] = ctx.json:encode({
    schema="getbible-commentary-chapter-v1", commentary="tsk", book=43, chapter=3, entries={entry,more}})
local last, chosen
local function preview(ref)
    last = ref
    N.wait(ref.label, function(done)
        ctx:after(1, function() done(("Verse text. "):rep(50)) end)
    end, function(body)
        N.text(ref.label, "KJV", body, {
            label="Go to verse", run=function() chosen="go" end,
            alternate={label="Bookmark verse", run=function() chosen="save" end},
        })
    end)
end
local function open()
    N.init(ctx)
    local items = {}
    Menu.shortcuts(ctx,{book="43", name="John", ch=3, v=16, tr="kjv"}, items, preview)
    items[1].run()
    draw()
    assert(current.text == text.."\n\n"..more.text and #current.links == 9)
    return current
end

local screen = open()
local m = screen._layout
assert(m.page == 1 and m.following and #m.hits == 6)
-- Tap original text coordinates, including a multibyte prefix. "15" has no
-- API reference and cannot be routed to the next target by mistake.
tap(m.x + 4, m.top + m.body.line_height + m.lineGap + 4)
assert(current == screen and not last)
tap(m.x + m.body:measure("É. Lu 2:14; ") + 5, m.top + 6)
assert(last.label == "Romans 5:8" and current.parent == screen)
local buttons = current._layout
tap(buttons.x + buttons.w - 8, buttons.bottom + 16)
assert(chosen == "save")
tap(buttons.x + 10, buttons.bottom + 16)
assert(chosen == "go")
key("back")
assert(current == screen and screen.focus == 2)
key("down")
key("down")
key("ok")
assert(last.label == "1 Timothy 1:15-16" and table.concat(last.verses,",") == "15,16")
key("back")
key("down")
key("ok")
assert(current.kind == "menu" and #current.items == 2)
key("down")
key("ok")
assert(last.book == "44" and last.ch == 18 and last.v == 26)
key("back")
key("back")
assert(current == screen and screen.focus == 5)
key("down")
key("ok")
assert(last.label == "2 Corinthians 5:19-21")
key("back")
key("right")
assert(screen._layout.page == 2 and not screen.focus)
-- The same link continues on the next page and the remainder is tappable.
local hit = screen._layout.hits[1]
assert(hit.index == 6)
tap(hit.x + 1, hit.y + 3)
assert(last.label == "2 Corinthians 5:19-21" and #last.verses == 3)
key("back")
assert(current == screen and screen._layout.page == 2 and screen.focus == 6)
key("down")
key("ok")
assert(last.label == "Luke 2:14")
key("back")
key("left")
key("ok")
assert(current.kind == "menu" and #current.items == 9)

-- A six-key reader uses the same links after an offline restart. Preview
-- actions stay independent of pagination and the source commentary cursor.
ctx.state.offline, ctx.input.pointer = true, false
screen = open()
assert(ctx.requests == 1)
key("right")
key("up")
key("ok")
assert(last.label == "John 17:21" and current.parent == screen)
chosen = nil
key("ok")
assert(chosen == "go")
key("down")
key("right")
assert(current._layout.page == 2)
key("ok")
assert(chosen == "save")
key("up")
key("ok")
assert(chosen == "go")
key("back")
assert(current == screen and screen._layout.page == 2 and screen.focus == 9)
key("down")
key("ok")
assert(current.kind == "menu" and #current.items == 9 and ctx.requests == 1)

-- Reflow must preserve the selected citation in either orientation. Check
-- every link has a visible box at large type, including wrapped fragments.
for _, size in ipairs({{480,800},{552,768},{758,1024}}) do
    ctx.screen.width, ctx.screen.height = size[1], size[2]
    ctx.state.size = 32
    screen = open()
    local seen = {}
    repeat
        for _, box in ipairs(screen._layout.hits or {}) do seen[box.index] = true end
        if not screen._layout.following then break end
        key("right")
    until false
    for i=1,#screen.links do assert(seen[i]) end
    key("up")
    assert(screen.focus == 9)
    ctx.screen.width, ctx.screen.height = size[2], size[1]
    draw()
    assert(screen.focus == 9)
    key("ok")
    assert(last.label == "John 17:21")
    key("back")
    assert(current == screen and screen.focus == 9)
end
print("Inline citations, page wraps, cached links and preview actions passed on touch and keys.")
