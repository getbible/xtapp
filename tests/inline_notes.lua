-- Notes share a verse's touch target and reading cursor, but not its text.
package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
local View = require("view")
local Personal = require("domain.personal")
local long = ("é\n"):rep(83).."Fin."
local function check(width,height,paragraphs,size)
    local ctx,g = Support.new(width,height)
    local s = {kind="reader", title="John 3", subtitle="KJV", size=size, paragraphs=paragraphs,
        verses={{id=1,text="One."},{id=2,text="Two.",note="Small note."},
            {id=5,text="Three.",note=long},{id=7,text=("A longer verse. "):rep(80),note="End."}}}
    local function key(name)
        return View.input(ctx,{type="key",key=name,phase=name=="back" and "up" or "down"},s)
    end
    local function tap(row)
        assert(View.input(ctx,{type="pointer",gesture="tap",phase="up",
            x=row.x+row.inset+1,y=row.y+1},s)=="select")
        assert(s.index==row.i)
    end

    View.draw(ctx,g,s)
    local rows = s._layout.rows
    assert((rows[1].y==rows[2].y)==paragraphs)
    assert(rows[3].note and rows[3].i==2 and rows[3].text=="Small note.")
    assert(rows[2].y+rows[2].h<=rows[3].y and rows[3].y+rows[3].h<=rows[4].y)
    tap(rows[3])
    assert(key("ok")=="select" and s.index==2)
    tap(rows[4])
    assert(key("up")=="handled" and s.index==2)
    local pages,contents,notes = {},{},{}
    repeat
        View.draw(ctx,g,s)
        local m=s._layout
        assert(m.noteStyle.italic and m.noteStyle.font.line_height<m.body.line_height)
        for _,row in ipairs(m.rows) do
            assert(row.y>=m.top and row.y+row.h<=m.bottom)
            if row.note then
                notes[#notes+1]=row.text
                tap(row)
            else
                contents[#contents+1]=row.text
            end
        end
        pages[#pages+1]=table.concat(g.body)
        assert(#pages<30)
    until key("right")=="next"
    assert(table.concat(contents)=="One.Two.Three."..s.verses[4].text)
    assert(table.concat(notes)=="Small note."..long.."End.")
    assert(s.verses[3].note==long)
    for i=#pages,1,-1 do
        View.draw(ctx,g,s)
        assert(table.concat(g.body)==pages[i])
        assert(key("left")==(i==1 and "prev" or "handled"))
    end
end
for _,screen in ipairs({{480,800},{552,768},{758,1024}}) do
    for _,paragraphs in ipairs({true,false}) do
        for _,px in ipairs({20,24,30,36}) do
            check(screen[1],screen[2],paragraphs,px)
            check(screen[2],screen[1],paragraphs,px)
        end
    end
end

-- Through the public lifecycle, add, edit, resume inside and remove a note.
dofile("app/index.lua")
local ctx,g = Support.new()
local targets,original = {},g.text_box
function g:text_box(x,y,w,h,text,opts)
    targets[text] = {x=x+w//2,y=y+h//2,italic=opts.italic}
    return original(self,x,y,w,h,text,opts)
end
local function draw()
    targets={}
    ctx:drain()
    on_draw(ctx,g)
end
local function tap(text)
    local row=assert(targets[text],"Missing "..text)
    assert(on_input(ctx,{type="pointer",gesture="tap",phase="up",x=row.x,y=row.y}))
    draw()
end
local function key(name)
    assert(on_input(ctx,{type="key",key=name,phase=name=="back" and "up" or "down"}))
    draw()
end
ctx.state.offline = true
ctx.state.last = {tr="kjv",book="43",name="John",ch=3,v=1}
ctx.state.translation="kjv"
on_load(ctx)
draw()
key("ok")
tap("Add note")
ctx.input:answer("My first note.")
draw()
assert(targets["My first note."].italic)
tap("My first note.")
assert(not targets["Read note"] and not targets["Delete note"])
tap("Edit note")
assert(ctx.input.prompt.enter=="save" and ctx.input.prompt.text=="My first note.")
ctx.input:change("Unfinished changes")
tap("Delete note")
assert(not ctx.input.prompt)
tap("Cancel")
assert(ctx.input.prompt.text=="Unfinished changes")
ctx.input:change(("é"):rep(140))
assert(ctx.input.prompt.text=="Unfinished changes")
ctx.storage.failWrite=true
ctx.input:answer("Retain this draft")
draw()
assert(Personal.find(ctx.state.last).note=="My first note.")
key("back")
assert(ctx.input.prompt.text=="Retain this draft")
ctx.storage.failWrite=false
ctx.input:answer(long)
draw()
assert(not targets["My first note."])
key("right")
local continued=table.concat(g.body)
on_leave()
assert(ctx.state.last.v==1 and ctx.state.last.offset>1 and ctx:save_state())
on_load(ctx)
draw()
assert(table.concat(g.body)==continued and Personal.find(ctx.state.last).note==long)
key("ok")
tap("Edit note")
tap("Delete note")
tap("Confirm")
for _,row in pairs(targets) do assert(not row.italic) end
assert(not Personal.find(ctx.state.last) and ctx.requests==0)
print("Inline notes, paragraph flow, long UTF-8 continuations, editing and offline restore passed")
