-- Drive the editor through the same navigation and input handlers as the
-- reader. The host owns the editable field and the full keyboard rectangle.
package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
local Editor = require("note_editor")
local N = require("navigation")

local function check(w,h,touch)
    local ctx,g = Support.new(w,h)
    local input = ctx.input
    input.pointer = touch
    N.init(ctx)
    local home = N.menu("Verse","",{{label="John 3:16"}})
    local saved,calls,fail = "My original note",0,false
    local function save(text)
        assert(not input.prompt,"The keyboard remained open during save")
        if fail then
            N.error("Unable to save")
            return false
        end
        saved,calls = text,calls+1
        N.show(home)
        return true
    end

    local hits,rect,textBox = {},g.rect,g.text_box
    function g:rect(x,y,width,height,...)
        if input.prompt and input.prompt.rect then
            assert(y+height<=h-input.keyboard_h,"Controls overlap the keyboard")
        end
        return rect(self,x,y,width,height,...)
    end
    function g:text_box(x,y,width,height,text,opts)
        hits[text] = {x=x+width//2,y=y+height//2,active=opts.color==0}
        return textBox(self,x,y,width,height,text,opts)
    end
    local function draw()
        ctx:drain()
        hits = {}
        N.draw(g)
    end
    local function key(name)
        assert(N.input({type="key",key=name,phase=name=="back" and "up" or "down"}))
        if not input.prompt or input.prompt.rect then draw() end
    end
    local function tap(label)
        local point = assert(hits[label],"Missing "..label)
        assert(N.input({type="pointer",gesture="tap",phase="up",x=point.x,y=point.y}))
        draw()
    end
    local function edit()
        Editor.open(ctx,"John 3:16",saved,save)
        draw()
        assert(hits["Edit note"] and hits["Delete note"] and hits["John 3:16"])
        if touch then
            assert(hits.Back and input.prompt.rect and input.prompt.enter=="save")
            local field = input.prompt.rect
            assert(hits["Delete note"].y>field.y+field.h)
        else
            assert(hits[saved] and not input.prompt and hits["Edit note"].active)
            key("ok")
        end
        assert(input.prompt.text==saved and input.prompt.max_bytes==256)
    end

    edit()
    input:answer(nil)
    draw()
    if not touch then key("back") end
    assert(hits.Verse and calls==0 and not input.prompt)

    edit()
    if touch then
        input:change("Édité")
        draw()
        assert(hits[#"Édité".." / 256 B"])
        input:change(("é"):rep(129))
        assert(input.prompt.text=="Édité","Invalid byte count replaced the draft")
        tap("Delete note")
        assert(hits.Cancel.active and hits.Confirm and not input.prompt)
        key("back")
        assert(input.prompt.text=="Édité" and calls==0)
    end
    fail = true
    input:answer("Keep this draft")
    draw()
    assert(hits.Error and not input.prompt and calls==0)
    key("back")
    if not touch then
        assert(hits["Keep this draft"])
        key("ok")
    end
    assert(input.prompt.text=="Keep this draft")
    fail = false
    input:answer("  Revised  ")
    draw()
    assert(saved=="Revised" and calls==1 and hits.Verse)

    edit()
    if touch then
        input:change("Unsaved")
        tap("Back")
        assert(hits.Verse and not input.prompt and calls==1)
        edit()
        tap("Delete note")
        tap("Cancel")
        assert(input.prompt.text==saved and calls==1)
        tap("Delete note")
        tap("Confirm")
    else
        -- Clearing the field and choosing Delete must both prompt first.
        input:answer("   ")
        draw()
        assert(hits.Cancel.active and hits.Confirm and calls==1)
        key("ok")
        key("down")
        assert(hits["Delete note"].active)
        key("ok")
        assert(hits.Cancel.active and hits.Confirm and calls==1)
        key("back")
        assert(hits["Delete note"].active and calls==1)
        key("ok")
        key("down")
        key("ok")
    end
    assert(calls==2 and saved==nil and hits.Verse and not input.prompt and ctx.requests==0)
end

for _,size in ipairs({{480,800},{800,480}}) do check(size[1],size[2],false) end
for _,size in ipairs({{480,800},{552,768},{758,1024}}) do
    check(size[1],size[2],true)
    check(size[2],size[1],true)
end
print("Classic and touch note editing, confirmation, Back and keyboard clearance passed")
