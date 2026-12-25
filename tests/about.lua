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
    "GetBible is an open-source platform and a recognised front end for the CrossWire Bible Society’s SWORD Project.",
    "United by a shared commitment to making God’s Word accessible to everyone, GetBible provides a unified collection of APIs that remain synchronised with their corresponding SWORD modules, preserving the integrity and consistency of the source material.",
    "Each Bible translation, dictionary and commentary remains subject to its respective copyright, licensing and distribution terms."
}
local function statement()
    return T(introduction[1]) .. " " .. T(introduction[2]) .. "\n\n" .. T(introduction[3])
end
assert(text:find("GetBible\n"..statement(),1,true))
assert(not text:find("About",1,true) and not text:find("•  XTApp",1,true))
assert(not text:find("John 3") and not text:find("GPL") and not text:find("getbible/app"))
local titles = {
    "CrossWire Bible Society", "CrossWire Module Integration", "App Functionality Support",
    "API Documentation", "Source code", "Apache License 2.0", "© True Christian Church"
}
local urls = {
    "https://wiki.crosswire.org/Frontends:getBible",
    "https://getbible.net/project/builders/",
    "https://git.vdm.dev/getBible/support",
    "https://getbible.net/",
    "https://github.com/getbible/xtapp",
    "https://github.com/getbible/xtapp?tab=Apache-2.0-1-ov-file",
    "https://truechristian.church/"
}
for i,url in ipairs(urls) do
    if i > 1 then text = press("down") end
    assert(text:find("\n"..titles[i].."\n",1,true),titles[i])
    if i == 1 then assert(text:find("The SWORD Project",1,true)) end
    if i == 7 then assert(text:find("GetBible XTApp · GetBible APIs",1,true)) end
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

-- Read through every page in each orientation. A long translation may
-- push the first link onto another page but must never hide a paragraph.
local function checkPages(lang)
    local expected, consumed = statement(), 0
    local links, pages = {}, 0
    render()
    repeat
        pages = pages+1
        assert(pages <= 10,lang)
        for _,line in ipairs(g.texts) do
            if line ~= "GetBible" and #line > 0 and expected:sub(consumed+1,consumed+#line) == line then
                consumed = consumed+#line
            end
            for i,title in ipairs(titles) do
                if line == T(title) then
                    assert(not links[i],lang.." repeated "..title)
                    links[i] = true
                end
            end
        end
        local page,count = g.texts[#g.texts]:match("^(%d+) / (%d+)$")
        assert(tonumber(page)==pages,lang)
        if page == count then break end
        press("right")
    until false
    assert(consumed == #expected,lang.." missing text")
    for i,title in ipairs(titles) do assert(links[i],lang.." missing "..title) end
    for _=2,pages do press("left") end
end

local seen = {}
for tr,lang in pairs(ctx.json:decode(ctx.package:read("languages.json"))) do
    if not seen[lang] then
        seen[lang] = true
        I.select(ctx,tr)
        about()
        for _, wh in ipairs({{480,800},{800,480},{552,768},{768,552},{758,1024},{1024,758}}) do
            ctx.screen.width,ctx.screen.height = wh[1],wh[2]
            checkPages(lang.." "..wh[1].."x"..wh[2])
        end
        press("back")
        press("back")
        press("back")
    end
end
assert(ctx.requests == 0)
print("About, offline links, rotation and CrossWire attribution passed")

-- Exercise the text-only page path on a short display. A swipe or OK
-- advances through the statement, and only tapping a link opens its QR.
do
    local View = require("view")
    local small,canvas = Support.new(480,320)
    local page = {kind="menu",title="GetBible",intro=statement():rep(2),introAt=1,
        items={{label="API Documentation",detail=urls[4]},{label="Support",detail=urls[3]}}}
    local function drawPage()
        View.draw(small,canvas,page)
        return page._layout
    end
    local function swipe(direction)
        View.input(small,{type="pointer",gesture=direction,phase="up"},page)
        return drawPage()
    end
    local layout = drawPage()
    assert(layout.last == 0 and layout.aboutPage == 1)
    assert(View.input(small,{type="key",key="ok",phase="down"},page) == "handled")
    assert(drawPage().aboutPage == 2)
    assert(swipe("swipe_right").aboutPage == 1)
    for _=2,#layout.aboutPages do
        layout = swipe("swipe_left")
        if layout.last > 0 then break end
    end
    assert(layout.last > 0)
    local action,index = View.input(small,{type="pointer",gesture="tap",phase="up",
        x=layout.x+10,y=layout.top+layout.row//2},page)
    assert(action == "select" and index == 1)
end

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
