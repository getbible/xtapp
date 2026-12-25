-- All destinations are public, static links. The QR image is generated locally.
package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
local I = require("domain.i18n")
local T = I.t
dofile("app/index.lua")
local ctx, g = Support.new()
local code, dark
ctx.qr = {}
ctx.device = {display=function() return {dark=dark} end}
function ctx.qr:encode(url, opts)
    assert(not code)
    code = {url=url, width=opts.size, height=opts.size, release=function() code=nil end}
    return code
end
local drawImage = g.image
function g:image(image,x,y,opts)
    if code then
        assert(image == code and opts.invert == dark)
        assert(opts.w == code.width and opts.h == code.height)
    end
    drawImage(self,image,x,y,opts)
end

local function render()
    on_draw(ctx, g)
    return table.concat(g.texts, "\n")
end
local function press(key)
    assert(on_input(ctx,{type="key", key=key, phase=key=="back" and "up" or "down"}))
    return render()
end
local function about()
    press("back")
    for _=2,12 do press("down") end
    return press("ok")
end

ctx.state.offline = true
on_load(ctx)
render()
local text = about()
assert(text:find("CrossWire Bible Society",1,true) and text:find("SWORD front end",1,true))
assert(text:find("every Bible translation",1,true))
assert(not text:find("John 3") and not text:find("GPL") and not text:find("getbible/app"))
local urls = {
    "https://getbible.net/",
    "https://git.vdm.dev/getBible/support",
    "https://github.com/getbible/xtapp",
    "https://github.com/getbible/xtapp?tab=Apache-2.0-1-ov-file",
    "https://truechristian.church/",
    "https://wiki.crosswire.org/Frontends:getBible"
}
for i,url in ipairs(urls) do
    if i > 1 then press("down") end
    dark = i % 2 == 0
    assert(press("ok"):find(url,1,true))
    assert(code.url == url)
    ctx.screen.width, ctx.screen.height = ctx.screen.height, ctx.screen.width
    assert(render():find(url,1,true))
    press("back")
    assert(not code)
end
press("down")
assert(press("ok"):find("Select a verse",1,true))
press("back")
press("back")
press("back")

-- On rotation the paragraph must remain visible above the touch targets.
local seen = {}
for tr,lang in pairs(ctx.json:decode(ctx.package:read("languages.json"))) do
    if not seen[lang] then
        seen[lang] = true
        I.select(ctx,tr)
        about()
        for _, wh in ipairs({{480,800},{800,480},{552,768},{768,552},{758,1024},{1024,758}}) do
            ctx.screen.width,ctx.screen.height = wh[1],wh[2]
            local visible = render()
            assert(visible:find(T("The CrossWire Bible Society lists getBible as a SWORD front end."),1,true),lang)
            assert(visible:find(T("getBible keeps every Bible translation in sync with its CrossWire module."),1,true),lang)
            assert(visible:find("https://getbible.net/",1,true))
        end
        press("back")
        press("back")
    end
end
assert(ctx.requests == 0)
print("About, offline links, rotation and CrossWire attribution passed")
