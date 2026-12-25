-- Pending reader loads turn one page while the network owns the request.
package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
local N = require("navigation")
local I = require("domain.i18n")

local function check(width,height,touch)
    local ctx,g = Support.new(width,height)
    ctx.input.pointer = touch
    ctx.screen.occlusion = {top=14,left=8,right=4,bottom=6}
    I.select(ctx,"aov","af")
    N.init(ctx)
    local parent = N.menu("Books","KJV",{{label="Luke"},{label="John"}},2)
    local cancelCount,loaded = 0,0
    local function cancel() cancelCount = cancelCount + 1 end
    local function success(result,cached,extra)
        assert(result=="verses" and extra=="info")
        assert(cached == (loaded==0))
        loaded = loaded + 1
    end

    -- Observe every redraw request, even one followed by an immediate
    -- redraw of the previous screen during the same event.
    local images,edge = 0,nil
    local image,polygon = g.image,g.polygon
    function g:image(mark,x,y,opts)
        image(self,mark,x,y,opts)
        if y<100 then return end -- The error screen has a small header logo.
        images = images + 1
        assert(opts.w==opts.h and math.abs(2*x + opts.w - width - 4) <= 1)
        assert(math.abs(2*y + opts.h - height) < 90)
    end
    function g:polygon(points,opts)
        edge = table.concat(points,",")
        polygon(self,points,opts)
    end
    function ctx:invalidate()
        self.changed = true
        N.draw(g)
    end
    N.reading("John 3",function(done) done("verses",nil,true,"info") end,success,cancel)
    assert(loaded==1 and images==0 and not ctx:tick())

    local finish
    local function start(done) finish = done end
    N.reading("Luke 2",start,success,cancel)
    local leaves = {}
    for _=1,8 do
        edge = nil
        N.draw(g)
        if edge then leaves[edge] = true end
        assert(g.calls < 80 and g.texts[#g.texts-1]=="Luke 2" and g.texts[#g.texts]=="Laai tans…")
        assert((g.texts[1]=="Terug")==touch)
        ctx.changed = false
        assert(ctx:tick() and ctx.changed)
    end
    local positions = 0
    for _ in pairs(leaves) do positions = positions+1 end
    assert(positions==6 and images>8)
    finish("verses",nil,false,"info")
    assert(loaded==2 and cancelCount==0)

    local function idle()
        ctx.changed = false
        ctx:drain()
        assert(not ctx.changed and parent.index==2)
        N.draw(g)
        assert(table.concat(g.texts):find("Books",1,true))
    end
    idle()
    N.reading("Luke 3",start,success,cancel)
    N.input({type="key",phase="down",key="right"})
    N.input({type="pointer",phase="up",gesture="tap",x=width//2,y=height//2})
    N.input({type="key",phase="down",key="back"})
    assert(cancelCount==0)
    if touch then
        assert(N.input({type="pointer",phase="up",gesture="tap",x=width-45,y=42}))
    else
        assert(N.input({type="key",phase="up",key="back"}))
    end
    finish("verses",nil,false,"info")
    assert(cancelCount==1 and loaded==2)
    idle()

    N.reading("Luke 4",start,success,cancel)
    local previous = finish
    N.reading("Luke 5",start,success,cancel)
    previous(nil,"no_network")
    assert(cancelCount==2 and g.texts[#g.texts-1]=="Luke 5")
    N.cancelReading()
    N.cancelReading()
    finish("verses",nil,false,"info")
    assert(cancelCount==3 and loaded==2)
    idle()

    N.reading("Luke 6",start,success,cancel)
    finish(nil,"no_network")
    assert(table.concat(g.texts):find(I.t("Unavailable offline"),1,true))
    N.back()
    idle()
    ctx.after = function() return nil,"limit_exceeded" end
    N.reading("Luke 7",start,success,cancel)
    assert(g.texts[#g.texts-1]=="Luke 7")
    N.back()
    assert(cancelCount==4)
    idle()
end

check(480,800,false)
check(552,768,true)
check(758,1024,true)
check(800,480,true)
print("Reader loading indicator, cancellation and cached reads passed.")
