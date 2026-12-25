-- The packaged open Bible is stationary. Only the top leaf turns. Its
-- projected width narrows towards the gutter as the outer edge lifts.
local Loading = {}
local turns = {{31,17},{24,10},{12,5},{0,3},{-12,5},{-24,10},{-31,17}}

local function leaf(g,x,y,side,step)
    local angle = turns[step % (#turns+1)]
    if not angle then return end
    local span,tip = angle[1],angle[2]
    local function point(points,u,offset)
        -- Coordinates in the 88 px application mark. Bow both edges
        -- gently towards the top so the hinge stays on the binding.
        local px = 44 + span*u
        local py = 22 + (tip-22)*u - 14*u*(1-u) + offset
        points[#points+1] = x + math.floor(px*side/88 + 0.5)
        points[#points+1] = y + math.floor(py*side/88 + 0.5)
    end
    local edge = {}
    for i=0,6 do point(edge,i/6,0) end
    for i=6,0,-1 do point(edge,i/6,40) end
    local width = math.max(2,side//48)
    if span == 0 then
        g:line(edge[1],edge[2],edge[13],edge[14],{line_width=width})
        return
    end
    g:polygon(edge,{color=0,line_width=width*2})
    g:polygon(edge,{fill=true})
    for _,offset in ipairs({12,18,24}) do
        local line = {}
        for i=2,7 do point(line,i/9,offset) end
        g:polyline(line,{color=0,line_width=math.max(2,side//64)})
    end
end

function Loading.draw(ctx,g,m,s,label)
    local height = m.footer + m.footHeight - m.y
    local side = math.min(m.w,height) // 3
    local x = m.x + (m.w-side)//2
    local y = m.y + (height-side-m.normal.line_height-m.small.line_height)//2
    local mark = ctx.package:image("getbible")
    if mark then
        g:image(mark,x,y,{w=side,h=side})
        leaf(g,x,y,side,s.frame)
    end
    local baseline = y+side
    label(g,m.normal,m.x,baseline,m.w,s.title,true,"center")
    label(g,m.small,m.x,baseline+m.normal.line_height+6,m.w,s.text,false,"center")
end

return Loading
