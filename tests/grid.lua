-- Exercise the same drawing and input dispatch used by the reader.
package.path = "app/?.lua;" .. package.path
local View = require("view")
local ctx, g = require("tests.support").new()
local drawRect, marks = g.rect
function g:rect(x, y, w, h, style)
    if w == 16 and h == 3 and style and style.fill then marks[style.color] = true end
    drawRect(self, x, y, w, h, style)
end

local function render(s)
    marks = {}
    View.draw(ctx, g, s)
    local m = s._layout
    if #s.items > 0 then assert(m.first <= s.index and s.index <= m.last) end
    assert(m.row >= 44 and m.cell >= 48)
    return m
end
local function key(s, name, phase)
    return View.input(ctx, {type="key", key=name, phase=phase or "down"}, s)
end
local function touch(s, x, y, gesture)
    return View.input(ctx, {type="pointer", phase="up", gesture=gesture or "tap", x=x, y=y}, s)
end
local function tap(s, n)
    local m = s._layout
    local col, row = (n-1) % m.columns, (n-1) // m.columns
    return touch(s, m.left + col*m.cell + m.cell//2, m.top + row*m.row + m.row//2)
end

local function check(width, height)
    ctx.screen.width, ctx.screen.height = width, height
    local books = {kind="grid", title="Books", items={}, index=2}
    for i=1,39 do books.items[i] = {label="Book " .. i} end
    books.items[2].label = "1 Thessalonians"
    books.items[3].label = "Ézéchiel"
    local b = render(books)
    assert(b.last == 39 and b.first == 1)
    assert(g.texts[#g.texts]:find("1 Thessalonians",1,true))
    if width < height then assert(b.columns == (width < 700 and 3 or 4))
    else assert(b.columns >= 5) end
    assert(tap(books, 3) == "select" and books.index == 3)
    assert(tap(books, 39) == "select" and books.index == 39)
    assert(key(books, "back") == "handled" and key(books, "back", "up") == "back")
    assert(touch(books, b.x + b.w - 1, b.top - 3) == "back")
    assert(touch(books, b.left-1, b.top+1) == "handled" and books.index == 39)

    local s = {kind="grid", title="Psalms", items={}, numeric=true}
    for i=1,150 do s.items[i] = {label=tostring(i), saved=i<=2} end
    assert(key(s, "ok") == "handled")
    local m = render(s)
    assert(m.columns >= 6 and (width > height or m.columns <= 8))
    assert(marks[0] and marks[15] and g.texts[#g.texts]:find("Saved locally",1,true))
    assert(key(s,"left") == "handled" and s.index == 1)
    assert(key(s,"right") == "handled" and s.index == 2)
    assert(key(s,"down") == "handled" and s.index == 2 + m.columns)
    assert(key(s,"up") == "handled" and s.index == 2)
    local action, selected = key(s,"ok")
    assert(action=="select" and selected==2)

    -- Crossing either a column or a page boundary must keep the target visible.
    assert(tap(s, m.per) == "select" and s.index == m.per)
    key(s,"right")
    local second = render(s)
    assert(second.first==m.per+1 and s.index==second.first)
    key(s,"up")
    assert(render(s).first==1 and s.index==m.per-m.columns+1)
    key(s,"down")
    assert(render(s).first==second.first and s.index==second.first)
    key(s,"left")
    assert(render(s).first==1 and s.index==m.per)
    touch(s,m.x+m.w-1,m.footer+1)
    assert(render(s).first==second.first)
    touch(s,m.x,m.footer+1)
    assert(render(s).first==1)
    for _,gesture in ipairs({"swipe_up","swipe_left"}) do
        touch(s,0,0,gesture)
        assert(render(s).first==second.first)
        touch(s,0,0,gesture=="swipe_up" and "swipe_down" or "swipe_right")
        assert(render(s).first==1)
    end

    s.index=150
    local last=render(s)
    assert(last.last==150 and key(s,"right")=="handled" and s.index==150)
    assert(tap(s, 150-last.first+1)=="select" and s.index==150)
    assert(tap(s, 150-last.first+2)=="handled" and s.index==150)
    ctx.screen.width, ctx.screen.height = height, width
    assert(render(s).last==150 and s.index==150)
    s.items={}
    render(s)
    assert(key(s, "ok")=="handled" and tap(s,1)=="handled")
end

for _,wh in ipairs({{480,800},{552,768},{758,1024}}) do
    check(wh[1],wh[2])
    check(wh[2],wh[1])
end
print("Book and chapter grids passed on all screen sizes, orientations, keys and touch")
