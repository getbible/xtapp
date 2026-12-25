-- Run from the repository root. This small, proportional mock checks our use of
-- the font layout API and the limits of the e-ink frame, not device rendering.
package.path = "app/?.lua;" .. package.path
local View = require("view")
local I = require("domain.i18n")
local ctx, g = require("tests.support").new()

local function key(s, name, phase)
    return View.input(ctx, {type="key", phase=phase or "down", key=name}, s)
end

local function touch(s, x, y, gesture)
    return View.input(ctx, {type="pointer", phase="up", gesture=gesture or "tap", x=x, y=y}, s)
end

local function checkMenu()
    local s = {kind = "menu", title = "getBible", subtitle = "John 3", items = {}}
    for i = 1, 71 do s.items[i] = {label = "Book " .. i, detail = "Description"} end
    View.draw(ctx, g, s)
    assert(key(s, "back") == "handled")
    assert(key(s, "back", "up") == "back")
    assert(key(s, "down") == "handled" and s.index == 2 and ctx.changed)
    assert(key(s, "ok") == "select")
    local m = s._layout
    assert(m.buttonHeight == m.small.line_height + 6 and m.buttonHeight < m.header)
    assert(m.button == m.small:measure("Back") + 20 and m.top >= 44)
    assert(touch(s, m.x + m.w - m.button - 6, m.top - 1) == "back")
    assert(touch(s, m.x + 20, m.top + 4) == "select" and s.index == 1)
    assert(touch(s, m.x + m.w - 2, m.y + 2) == "back")
    key(s, "right")
    View.draw(ctx, g, s)
    assert(s.index == m.per + 1)
    assert(touch(s, 10, 10, "swipe_right") == "handled" and s.index == 1)
    s.index = 71
    View.draw(ctx, g, s)
    assert(s._layout.last == 71)
    s.items = {}
    View.draw(ctx, g, s)
    assert(key(s, "ok") == "handled")
end

-- An asynchronously filled reference list must not shift rows while the
-- user is selecting one. Each network edge is reached by keys or by touch.
local function checkMenuPages()
    local page, previews = 0, 0
    local s = {kind="menu", title="Bookmarks", detailLines=3, items={},
        previous=function() page=page-1 end, following=function() page=page+1 end}
    for i=1,27 do s.items[i] = {label="John 3:"..i} end
    View.draw(ctx,g,s)
    local m = s._layout
    assert(View.menuCapacity(ctx,3)==m.per)
    local original = g.text_box
    function g:text_box(x,y,w,h,value,opts)
        if opts.wrap=="word" then
            previews = previews+1
            assert(opts.overflow=="ellipsis" and h==3*opts.font.line_height+4)
            assert(y+h<=m.bottom)
        end
        return original(self,x,y,w,h,value,opts)
    end
    s.items[1].detail = ("A reference preview. "):rep(60)
    s.items[2].detail = "Short."
    View.draw(ctx,g,s)
    g.text_box = original
    assert(s._layout.row==m.row and s._layout.per==m.per and previews==2)
    assert(touch(s,m.x+18,m.top+2*m.row-8)=="select" and s.index==2)
    key(s,"up")
    assert(page==0 and s.index==1)
    key(s,"up")
    assert(page==-1)
    touch(s,m.x,m.footer+4)
    assert(page==-2)
    s.index = #s.items
    View.draw(ctx,g,s)
    key(s,"down")
    assert(page==-1)
    touch(s,0,0,"swipe_left")
    assert(page==0)

    s.detailLines, s.resultOffset, s.resultTotal = 2, 30, 289
    View.draw(ctx,g,s)
    assert(View.menuCapacity(ctx,2)==s._layout.per)
    local visible = (30 + s._layout.first) .. "–57"
    assert(g.texts[#g.texts]==visible.." / 289")
    s.resultTotal = nil
    View.draw(ctx,g,s)
    assert(g.texts[#g.texts]==visible)
end

local function checkChapter(size)
    local s = {kind = "reader", title = "John 3", subtitle = "KJV", size = size, verses = {}}
    local original = {}
    for i = 1, 37 do
        local value = ("Text 中文 É "):rep(i == 5 and 383 or i % 15 + 4)
        original[i] = value
        s.verses[i] = {id = i + 1, text = value, marked = i % 2 == 0}
    end
    View.draw(ctx, g, s)
    assert(s._layout.buttonHeight == s._layout.small.line_height + 6)
    assert(key(s, "left") == "prev")
    assert(key(s, "back", "up") == "menu")
    assert(touch(s, 24, 22) == "books")
    local layout = s._layout
    assert(layout.y >= 8 and layout.footHeight < 50)
    assert(touch(s, layout.x + layout.w - 1, 22) == "menu")
    assert(touch(s, layout.x + layout.w - layout.button - 5, 22) == "settings")
    local search = layout.x + layout.w - 3 * layout.button
    assert(touch(s, search - 1, 22) == "books")
    assert(touch(s, search, 22) == "search")
    assert(touch(s, search + layout.button - 1, layout.top - 1) == "search")
    assert(touch(s, search + layout.button, 22) == "settings")
    assert(key(s, "right") == "handled")
    assert(key(s, "right") == "handled") -- Repeat before refresh must not skip a chapter.
    View.draw(ctx, g, s)
    assert(s._flow.number == 2)
    key(s, "left")
    local pages = {}
    repeat
        View.draw(ctx, g, s)
        local m = s._layout
        assert(touch(s, m.x + m.w // 2, m.top + 2) == "select")
        assert(s.index == m.first)
        assert(key(s, "ok") == "select")
        pages[#pages + 1] = table.concat(g.body)
        assert(#pages < 500)
        local action = touch(s, m.x + m.w - 5, m.footer + 2)
    until action == "next"
    assert(table.concat(pages) == table.concat(original), "No duplicated or dropped bytes")
    for i = #pages, 1, -1 do
        View.draw(ctx, g, s)
        assert(table.concat(g.body) == pages[i])
        assert(key(s, "left") == (i == 1 and "prev" or "handled"))
    end
    s.index = 26
    View.draw(ctx, g, s)
    assert(s._layout.first <= 26 and s._layout.last >= 26)
    s.lastPage = true
    View.draw(ctx, g, s)
    assert(s.index == 37 and key(s, "down") == "next")
    -- A split final verse first returns to its opening page.
    local turns = 0
    repeat
        key(s, "up")
        View.draw(ctx, g, s)
        turns = turns + 1
        assert(turns <= #pages + 1)
    until s.index ~= 37
    assert(s.index == 36)
end

local function checkStudy()
    local s = {kind = "text", title = "Dictionary", text = ("Word 文本. "):rep(6800)}
    local pages = {}
    repeat
        View.draw(ctx, g, s)
        pages[#pages + 1] = table.concat(g.body)
        assert(#pages < 600)
        if not s._layout.following then break end
        key(s, "down")
    until false
    assert(table.concat(pages) == s.text)
    assert(key(s, "down") == "handled")
    ctx.screen.width, ctx.screen.height = ctx.screen.height, ctx.screen.width
    View.draw(ctx, g, s)
    assert(s._flow.number > 1)
    ctx.screen.width, ctx.screen.height = ctx.screen.height, ctx.screen.width
    s.text = "Some א Hebrew"
    View.draw(ctx, g, s)
    assert(g.body[1] == "Some [RTL] Hebrew" and s.text == "Some א Hebrew")
end

local function checkParagraphs()
    local s = {kind="reader", title="John 3", subtitle="KJV", paragraphs=true, index=1, daily={16, 23},
        verses={{id=12,text="One."}, {id=16,text="Two."}, {id=20,text="Three."},
            {id=23,text="New.",paragraph=true}, {id=25,text=("Long verse. "):rep(1000)}}}
    local bars, rect = {}, g.rect
    function g:rect(x, y, w, h, opts)
        if w == 2 and h > 5 then bars[#bars+1] = {x=x, y=y} end
        rect(self, x, y, w, h, opts)
    end
    View.draw(ctx, g, s)
    g.rect = rect
    local rows = s._layout.rows
    assert(rows[1].y == rows[3].y and rows[4].y > rows[3].y)
    assert(#bars == 2 and bars[1].x == rows[2].x - 4 and bars[2].x == rows[4].x - 4)
    for i = 1, 4 do
        local row = rows[i]
        assert(touch(s, row.x, row.y + 1) == "select" and s.index == i)
        assert(touch(s, row.x + row.inset + 4, row.y + row.h // 2) == "select" and s.index == i)
    end
    assert(touch(s, rows[2].x - 5, rows[1].y + 1) == "select" and s.index == 1)
    assert(key(s, "right") == "handled")
    View.draw(ctx, g, s)
    local offset = s._flow.starts[s._flow.number][2]
    assert(s.index == 5 and offset > 1)
    ctx.screen.width, ctx.screen.height = ctx.screen.height, ctx.screen.width
    View.draw(ctx, g, s)
    local flow = s._flow
    assert(s.index == 5 and flow.starts[flow.number][2] <= offset)
    assert(s._layout.following[2] > offset)
    ctx.screen.width, ctx.screen.height = ctx.screen.height, ctx.screen.width
    s.paragraphs = false
    s.index = 1
    View.draw(ctx, g, s)
    assert(s._layout.rows[2].y > s._layout.rows[1].y)
end

for _, size in ipairs({{480, 800}, {552, 768}, {758, 1024}}) do
    for _, rotate in ipairs({false, true}) do
        ctx.screen.width, ctx.screen.height = size[rotate and 2 or 1], size[rotate and 1 or 2]
        View.prepare(ctx, 24)
        checkMenu()
        checkMenuPages()
        checkParagraphs()
        for _, px in ipairs({20, 24, 30, 36}) do checkChapter(px) end
        checkStudy()
    end
end

-- Classic and Pro report the same screen dimensions. Only the input
-- capability determines how much room the reference can use.
ctx.input.pointer = false
local classic = {kind="reader", title="1 Thessalonians 4", subtitle="KJV", verses={{id=1,text="A verse."}}}
for _, size in ipairs({{480,800},{800,480}}) do
    ctx.screen.width, ctx.screen.height = size[1],size[2]
    View.draw(ctx,g,classic)
    assert(classic._layout.button == 0 and touch(classic,size[1]-20,20) == nil)
    assert(key(classic,"back","up") == "menu")
    local menu = {kind="menu",title="Settings",items={{label="Text size"}}}
    View.draw(ctx,g,menu)
    assert(menu._layout.button == 0 and not table.concat(g.texts," "):find("Back"))
    assert(key(menu,"back","up") == "back")
end
ctx.input.pointer = true
ctx.screen.width, ctx.screen.height = 800, 480
local reader = {kind="reader", title="Johannes 3", verses={{id=16,text="Passage"}}}
I.select(ctx, "afrikaans", "af")
View.draw(ctx, g, reader)
local visible = table.concat(g.texts, " ")
for _, label in ipairs({"Bladsy 1", "Vers 16", "Vorige", "Volgende"}) do
    assert(visible:find(label, 1, true), "Missing " .. label)
end
View.draw(ctx, g, {kind="menu", title="Test", items={}})
assert(table.concat(g.texts, " "):find("Terug", 1, true))
ctx.screen.width, ctx.screen.height = 480, 800
I.select(ctx, "test", "el")
View.draw(ctx, g, reader)
assert(reader._layout.button <= ctx.screen.width * 2 // 5)
assert(touch(reader, 473, 3) == "menu")
assert(touch(reader, 473, 773) == "next")
print("View tests passed for Classic, Pro, Neo and X6 display sizes, portrait and landscape.")
