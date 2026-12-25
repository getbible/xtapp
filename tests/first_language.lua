-- Exercise the first opening and a manual translation change through the
-- same public lifecycle and menu keys as the reader.
package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
local Edition = require("domain.edition")
local I = require("domain.i18n")
dofile("app/index.lua")

local feed = "https://raw.githubusercontent.com/trueChristian/daily-scripture/refs/heads/master/README.json"
local api = "https://api.getbible.net/v2/"
local ctx, g
local function fresh()
    ctx, g = Support.new()
    ctx.i18n = {locale="ru"}
    function ctx.clock:now() return {valid=true,year=2026,month=12,day=25} end
    ctx.responses[feed] = [[{"date":"2026-12-25","name":"John 1:5"}]]
    local function chapter(tr, name, text)
        local root = api .. tr .. "/"
        ctx.responses[root.."books.json"] = ctx.json:encode({
            ["43"]={nr=43,abbreviation=tr,name=name}
        })
        ctx.responses[root.."43/chapters.json"] = ctx.json:encode({
            ["1"]={book_nr=43,abbreviation=tr,chapter=1}
        })
        ctx.responses[root.."43/1.json"] = ctx.json:encode({
            abbreviation=tr,book_nr=43,book_name=name,chapter=1,
            verses={{verse=1,text=name},{verse=5,text=text}}
        })
    end
    chapter("kjv","John","And the light shineth")
    chapter("synodal","Иоанна","И свет во тьме светит")
    chapter("aov","Johannes","En die lig skyn")
end

local function draw(expected)
    ctx:drain()
    on_draw(ctx,g)
    local text = table.concat(g.texts,"\n")
    if expected then assert(text:find(expected,1,true), "Expected " .. expected .. " in " .. text) end
    assert(not ctx.input.prompt and not text:find("Download font",1,true))
end
local function key(name, expected)
    assert(on_input(ctx,{type="key",key=name,phase=name=="back" and "up" or "down"}))
    draw(expected)
end

-- Cover every SDK locale. The two Chinese scripts have separate Bibles,
-- and an Indonesian menu for Uma does not make it an Indonesian Bible.
fresh()
local aliases = {zh="zh-Hans",["zh-TW"]="zh-Hant",ms="en",id="en",bo="en",ar="en"}
for locale in ("zh zh-TW en ja ko tr de fr es it pt nl ru pl cs hu vi ms id th el bo sv ar"):gmatch("%S+") do
    ctx.i18n.locale = locale
    local tr = Edition.first(ctx)
    local lang = aliases[locale] or locale
    assert(I.language(ctx,tr)==lang,locale)
    if lang=="en" then assert(tr=="kjv") end
end
assert(ctx.requests==0)

-- Choose a third language, distinct from both the system and the fallback.
fresh()
ctx.responses[api.."translations.txt"] = "abbreviation\ttranslation\tlanguage\tsha\n" ..
    "aov\tOu Vertaling\tAfrikaans\tabc\nsynodal\tSynodal\tRussian\tdef\n"
on_load(ctx)
on_draw(ctx,g)
assert(table.concat(g.texts):find("Загрузка",1,true))
draw("И свет во тьме светит")
assert(ctx.requests==4 and ctx.urls[4]==api.."synodal/43/1.json")
key("back","Книги и главы")
key("down")
key("down")
key("ok","Ou Vertaling")
key("down")
key("ok","Открыть")
key("ok","En die lig skyn")
key("back","Boeke en hoofstukke")
on_leave(ctx)
assert(ctx.state.last.tr=="aov" and ctx.state.last.v==5 and ctx:save_state())

local before = ctx.requests
ctx.i18n.locale = "de"
on_load(ctx)
draw("En die lig skyn")
key("ok","Johannes 1:5")
on_leave(ctx)
assert(ctx.requests==before and ctx.state.translation=="aov")

-- Even if a font could be installed, startup must not offer or fetch it.
fresh()
local folder = Support.new().files
function ctx.files:folder() return folder end
local size = ctx.fonts.size
function ctx.fonts:size(px, sample)
    local face = size(self,px)
    for _,cp in utf8.codes(sample or "") do
        if cp>=0x400 and cp<=0x4ff then face.px = nil end
    end
    return face
end
for _=1,2 do
    on_load(ctx)
    draw("And the light shineth")
    on_leave(ctx)
    assert(ctx.state.last.tr=="kjv" and ctx.state.last.v==5)
end
for _,url in ipairs(ctx.urls) do
    assert(url==feed or url:find(api.."kjv/",1,true)==1,url)
end

fresh()
ctx.state.offline = true
on_load(ctx)
draw("Nicodemus")
on_leave(ctx)
assert(ctx.requests==0)
-- No first passage yet. A retry keeps the original locale choice.
ctx.state.offline = false
ctx.i18n.locale = "de"
on_load(ctx)
draw("И свет во тьме светит")
on_leave(ctx)
assert(ctx.state.translation=="synodal" and not ctx.state.last.pendingDaily)

-- A missing verse must not label English Scripture as Russian or start
-- a second request for the same feed.
fresh()
ctx.responses[api.."synodal/43/1.json"] = [[{"abbreviation":"synodal","book_nr":43,
    "chapter":1,"verses":[{"verse":1,"text":"В начале"}]}]]
on_load(ctx)
draw("And the light shineth")
key("back","Books and chapters")
assert(ctx.requests==5 and ctx.urls[5]==api.."kjv/43/1.json")
assert(ctx.storage:read("daily-v1.json") and not ctx.storage:read("daily-v1-synodal.json"))
on_leave(ctx)
assert(ctx.state.translation=="kjv")

fresh()
on_load(ctx)
on_draw(ctx,g)
key("back","John 3")
key("back","Books and chapters")
on_leave(ctx)
assert(not ctx.net.busy and ctx.state.last.pendingDaily)
print("Device language, manual translation persistence and silent startup fallbacks passed")
