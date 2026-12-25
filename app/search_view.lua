-- The complete touch form fits on a single e-ink frame. Its rectangles are
-- also the hit targets. Wide screens put the four scopes in a single line.
local Panel = {}

local function button(g,m,item,box,focus,label)
    local x,y,w,h = box.x,box.y,box.w,box.h
    local dark = item.active or false
    g:rect(x,y,w,h,{radius=6,fill=dark})
    if focus then
        g:rect(x+3,y+3,w-6,h-6,{radius=4,line_width=2,color=dark and 0 or 15})
    end
    local text = item.label
    local face = m.normal
    if (face:measure(text) or w) > w-16 then face = m.small end
    if (face:measure(text) or w) > w-12 and h >= face.line_height*2+4 then
        local opts = {font=face,align="center",wrap="word",color=dark and 0 or 15,line_gap=0}
        local _,used,bytes = face:layout(text,w-12,h-4,opts)
        if bytes == #text then
            g:text_box(x+6,y+(h-used)//2,w-12,used,text,opts)
            return
        end
    end
    label(g,face,x+6,y+(h-face.line_height)//2,w-12,text,dark,"center",dark)
end

function Panel.draw(g,m,s,label)
    local height = m.footer + m.footHeight - m.top - 4
    local wide = m.w > height
    local gap = wide and 6 or 10
    local title = m.small.line_height + 6
    local rows, headings = 0, 0
    for _,group in ipairs(s.groups) do
        rows = rows + ((group.count == 4 and not wide) and 2 or 1)
        if group.title then headings = headings + 1 end
    end
    local buttonSpace = height - (rows-1)*gap - headings*title
    local y, row = m.top, 0
    m.targets, m.first, m.last, m.per = {}, 1, #s.items, #s.items
    for _,group in ipairs(s.groups) do
        if group.title then
            label(g,m.small,m.x,y+1,m.w,group.title,true)
            y = y + title
        end
        local columns = group.count == 4 and not wide and 2 or group.count
        local space = m.w-(columns-1)*gap
        -- Keep most of the first row for the editable phrase. Longer
        -- translations of Search can still use up to half the width.
        local submit
        if group.editor then
            local width = m.normal:measure(s.items[group.start].label) or space
            submit = math.min(space//2,math.max(space//3,width+32))
        end
        for i=0,group.count-1 do
            local col = i % columns
            local index = group.start + i
            local height = (row+1)*buttonSpace//rows - row*buttonSpace//rows
            local box = {x=m.x+col*space//columns+col*gap, y=y,
                w=(col+1)*space//columns-col*space//columns, h=height}
            if submit then
                if col == 0 then box.w = submit
                else box.x,box.w = m.x+submit+gap,space-submit end
            end
            m.targets[index] = box
            button(g,m,s.items[index],box,s.keyFocus and s.index==index,label)
            if col == columns-1 then row,y = row+1,y+height+gap end
        end
    end
end

return Panel
