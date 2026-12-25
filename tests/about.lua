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
    for _=2,9 do press("down") end
    press("ok")
    for _=2,6 do press("down") end
    return press("ok")
end

ctx.state.offline = true
on_load(ctx)
render()
local text = about()
local introduction = {
    "GetBible is a front-end for the CrossWire Bible Society - Sword modules.",
    "GetBible's APIs are in perfect sync with the CrossWire modules.",
    "Each translation, dictionary and commentary has its own distribution terms."
}
assert(text:find("GetBible\n"..table.concat(introduction," "),1,true))
assert(not text:find("About",1,true) and not text:find("•  XTApp",1,true))
assert(not text:find("John 3") and not text:find("GPL") and not text:find("getbible/app"))
local titles = {
    "Documentation", "CrossWire Module Integration", "CrossWire Bible Society",
    "App Functionality Support", "Source code", "Apache License 2.0", "True Christian Church"
}
local urls = {
    "https://getbible.net/",
    "https://getbible.net/project/builders/",
    "https://wiki.crosswire.org/Frontends:getBible",
    "https://git.vdm.dev/getBible/support",
    "https://github.com/getbible/xtapp",
    "https://github.com/getbible/xtapp?tab=Apache-2.0-1-ov-file",
    "https://truechristian.church/"
}
for i,url in ipairs(urls) do
    if i > 1 then text = press("down") end
    assert(text:find("\n"..titles[i].."\n",1,true),titles[i])
    if i == 3 then assert(text:find("The SWORD Project",1,true)) end
    dark = i % 2 == 0
    assert(press("ok"):find(url,1,true))
    assert(code.url == url)
    ctx.screen.width, ctx.screen.height = ctx.screen.height, ctx.screen.width
    assert(render():find(url,1,true))
    press("back")
    assert(not code)
end
press("back")
press("up")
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
            for _,sentence in ipairs(introduction) do
                assert(visible:find(T(sentence),1,true),lang.." "..wh[1].."x"..wh[2])
            end
            assert(visible:find(T("Documentation"),1,true),lang)
            assert(visible:find("https://getbible.net/",1,true))
        end
        press("back")
        press("back")
        press("back")
    end
end
assert(ctx.requests == 0)
print("About, offline links, rotation and CrossWire attribution passed")

-- Only a selected translation's details may request its distribution notice.
-- A missing license field does not hide the original module attribution.
ctx.state.offline = false
local root = "https://api.getbible.net/v2/"
ctx.responses[root.."translations.txt"] = "#\tlanguage\ttranslation\tabbreviation\tsha\n" ..
    "1\tEnglish\tEdition A\talpha\taaaa\n2\tEnglish\tEdition B\tbeta\tbbbb\n"
ctx.responses[root.."alpha.json"] = {ok=true,status=200,err="limit_exceeded"}
ctx.responses[root.."translations.json"] = [[{
    "alpha":{"abbreviation":"alpha","distribution_license":"","distribution_version":"2.0",
        "distribution_about":"Credit A\\par Terms A","distribution_source":"Source A"},
    "beta":{"abbreviation":"beta","distribution_license":"Terms B"}}]]
local function row(n)
    for i=2,n do press("down") end
    press("ok")
    ctx:drain()
    return render()
end
on_load(ctx)
ctx:drain()
render()
press("back")
row(3)
assert(row(2):find("Translation details") and ctx.requests == 1)
local notice = row(3)
assert(notice:find("Credit A\nTerms A",1,true) and notice:find("License not specified",1,true))
assert(notice:find("Source A",1,true) and not notice:find("Terms B",1,true))
assert(ctx.requests == 3 and ctx.urls[2] == root.."alpha.json")
ctx.state.offline = true
press("back")
assert(row(1):find("Credit A",1,true) and ctx.requests == 3)
ctx,g = Support.new()
ctx.state.offline = true
on_load(ctx)
render()
press("back")
row(3)
row(2)
local bundled = row(3)
assert(bundled:find("King James Version",1,true) and bundled:find("GPL",1,true))
assert(ctx.requests == 0)
print("Per-edition rights, missing terms and offline starter notice passed")
