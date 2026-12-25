-- Exercise the reader and the lock screen through public XTApp callbacks.
-- A missing-glyph box has a width, so "measure succeeded" is not evidence
-- that a Korean translation is readable on the current host.
package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
local Edition = require("domain.edition")
dofile("app/index.lua")

local function hangul(text)
    for _,cp in utf8.codes(text or "") do
        if cp>=0xac00 and cp<=0xd7a3 then return true end
    end
    return false
end

local function device(supported,previous)
    local ctx,g = Support.new()
    if previous then
        ctx.files.data,ctx.storage.data = previous.files.data,previous.storage.data
        ctx.state = ctx.json:decode(previous.json:encode(previous.state))
        ctx.state.offline = true
    end
    local size = ctx.fonts.size
    local system = size(ctx.fonts,24)
    system.name,system.px = "medium",nil
    ctx.fonts.small,ctx.fonts.medium,ctx.fonts.large = system,system,system
    assert(system:measure("사랑")>0)
    function ctx.fonts:size(px,sample)
        if sample then assert(#sample<=256 and utf8.len(sample)) end
        if hangul(sample) and not supported then return system end
        local face = size(self,px,sample)
        face.sample = sample
        return face
    end
    local textBox = g.text_box
    function g:text_box(x,y,w,h,text,opts)
        if hangul(text) then
            assert(supported,"Drew unsupported Hangul")
            assert(opts.font.px and hangul(opts.font.sample),"Rendered without a Hangul font sample")
        end
        return textBox(self,x,y,w,h,text,opts)
    end
    ctx.system = {}
    function ctx.system:can_open(target) return target=="settings.font" end
    function ctx.system:open(target)
        assert(self:can_open(target))
        self.opened = target
        return true
    end
    return ctx,g
end

local function draw(ctx,g)
    ctx:drain()
    on_draw(ctx,g)
    return table.concat(g.texts,"\n")
end

-- Every packaged left-to-right edition needs a valid glyph sample, even
-- when its UI falls back to English. Right-to-left text is rejected before
-- it reaches the host. Unknown scripts stay hidden until mapped.
do
    local ctx = device(true)
    local map = ctx.json:decode(ctx.package:read("languages.json"))
    for id in pairs(map) do
        assert(Edition.readable(ctx,id) == Edition.supported(id),id)
    end
    assert(not Edition.readable(ctx,"unmapped"))
    for _,missing in ipairs({18,24,30}) do
        local limited = device(true)
        limited.state.size = 30
        local size = limited.fonts.size
        function limited.fonts:size(px,sample)
            if px==missing and hangul(sample) then return self.small end
            return size(self,px,sample)
        end
        assert(not Edition.readable(limited,"korean"))
        assert(Edition.readable(limited,"kjv"))
    end
end

-- Japanese stays readable while the Korean font comes and goes. The old
-- catalogue also includes an RTL edition that must stay hidden throughout.
local first,canvas = device(true)
local catalogue = first.json:encode({rows={
    {id="kjv",name="King James",language="English"},
    {id="korean",name="Korean edition",language="Korean"},
    {id="koreankjv",name="Hangul KJV",language="Korean"},
    {id="japkougo",name="Japanese edition",language="Japanese"},
    {id="arabicsv",name="Smith and Van Dyke",language="Arabic"},
}})
assert(first.files:write("gb-v2-catalog.json",catalogue))

-- Cache the real reader response before the card goes offline.
first.state = {
    translation="korean",size=30,last={tr="korean",lang="ko",book="43",name="요한복음",ch=3,v=16},
    sleepMode="favorite",favorite={tr="korean",text="사랑",reference="요한복음 3:16"}
}
first.responses["https://api.getbible.net/v2/korean/43/3.json"] = first.json:encode({
    abbreviation="korean",book_nr=43,book_name="요한복음",chapter=3,
    verses={{verse=1,text="믿음"},{verse=16,text="사랑"}}
})
on_load(first)
assert(draw(first,canvas):find("사랑",1,true))
on_leave()
assert(first.state.last.v==16)

local function reopen(previous,supported)
    local ctx,g = device(supported,previous)
    local function key(name)
        assert(on_input(ctx,{type="key",key=name,phase=name=="back" and "up" or "down"}))
        return draw(ctx,g)
    end
    local function choose(index)
        for _=2,index do key("down") end
        return key("ok")
    end
    on_load(ctx)
    local text = draw(ctx,g)
    assert(not text:find("Download font",1,true) and not ctx.system.opened)
    assert(text:find(supported and "사랑" or "Nicodemus",1,true),text)
    key("back")
    local list = choose(3)
    assert(list:find("King James",1,true) and list:find("Japanese edition",1,true),list)
    assert(not list:find("Smith and Van Dyke",1,true),list)
    assert((list:find("Korean edition",1,true)~=nil)==supported,list)
    assert((list:find("Hangul KJV",1,true)~=nil)==supported,list)
    assert(list:find(supported and "4  •  KOREAN" or "2  •  KJV",1,true),list)
    if supported then
        -- Browsing KJV should not force Korean controls into a Latin face.
        assert(choose(2):find("번역 세부사항",1,true))
        key("back")
    else
        -- Filtering the original catalogue must not bypass the font check.
        key("ok")
        ctx.input:answer("korean")
        local filtered = draw(ctx,g)
        assert(filtered:find("No results",1,true) and not filtered:find("Korean edition",1,true),filtered)
        key("back")
    end
    key("back")
    if not supported then
        for _=4,9 do key("down") end
        assert(key("ok"):find("Font",1,true))
        choose(2)
        assert(ctx.system.opened=="settings.font")
    end
    on_leave()
    assert(ctx.requests==0 and ctx.files:read("gb-v2-catalog.json")==catalogue)
    assert(ctx.state.favorite.text=="사랑" and ctx.state.favorite.tr=="korean")
    return ctx
end

first.state.last.lang = "en" -- Old saved language metadata must not override Korean.
local blocked = reopen(first,false)
local restored = reopen(blocked,true)
assert(restored.state.last.tr=="korean" and restored.state.last.v==16)

-- With no Hangul font, show today's KJV from the card without opening
-- setup. Closing it untouched must preserve the Korean verse and offset.
do
    local ctx,g = device(false,restored)
    ctx.storage.data = {} -- Keep the daily cache local to this session.
    function ctx.clock:now() return {valid=true,year=2026,month=12,day=25} end
    ctx.state.last.offset = 2
    assert(ctx.storage:write("daily-v1.json",ctx.json:encode({
        tr="kjv",date="20261225",book="54",name="1 Timothy",ch=1,ids={5},
        verses={{id=5,text="Daily reading."},{id=6,text="Next verse."}}
    })))
    on_load(ctx)
    assert(draw(ctx,g):find("Daily reading.",1,true))
    assert(ctx.requests==0 and not ctx.system.opened)
    on_leave()
    assert(ctx.state.translation=="korean" and ctx.state.last.v==16 and ctx.state.last.offset==2)
    on_load(ctx)
    draw(ctx,g)
    on_input(ctx,{type="key",key="down",phase="down"})
    on_leave()
    assert(ctx.state.translation=="kjv" and ctx.state.last.book=="54" and ctx.state.last.v==6)
end

-- Start in English with a fresh online catalogue. The new book name and
-- loading title need Hangul before the language of the controls changes.
do
    local ctx,g = device(true)
    local root = "https://api.getbible.net/v2/"
    ctx.responses[root.."translations.txt"] = "abbreviation\ttranslation\tlanguage\tsha\n" ..
        "kjv\tKing James\tEnglish\tabc\nkorean\t한국어\tKorean\tdef\n"
    ctx.responses[root.."korean/books.json"] = ctx.json:encode({
        ["43"]={nr=43,abbreviation="korean",name="요한복음"}
    })
    ctx.responses[root.."korean/43/chapters.json"] = ctx.json:encode({
        ["3"]={book_nr=43,abbreviation="korean",chapter=3}
    })
    ctx.responses[root.."korean/43/3.json"] = first.responses[root.."korean/43/3.json"]
    local function key(name)
        assert(on_input(ctx,{type="key",key=name,phase=name=="back" and "up" or "down"}))
        on_draw(ctx,g)
        return draw(ctx,g)
    end
    on_load(ctx)
    draw(ctx,g)
    key("back")
    key("down")
    key("down")
    assert(key("ok"):find("한국어",1,true))
    key("down")
    key("down")
    assert(key("ok"):find("Translation details",1,true))
    assert(key("ok"):find("믿음",1,true))
    assert(key("back"):find("검색",1,true))
    on_leave()
end

-- The lock session can start independently of the reader. The favorite's
-- script still determines its fonts when the current translation is KJV.
dofile("app/lock.lua")
for _,supported in ipairs({false,true}) do
    local ctx,g = device(supported,restored)
    ctx.state.translation = "kjv"
    ctx.lock,ctx.net,ctx.input = {net=false},nil,nil
    function ctx.package:image() return nil end
    -- A TTF can open at reader sizes but exhaust the large-size slots
    -- during a lock wake. Keep using a real Hangul face for the verse.
    local size = ctx.fonts.size
    function ctx.fonts:size(px,sample)
        local face = size(self,px,sample)
        if px > 30 then face.px = nil end
        return face
    end
    on_load(ctx)
    assert(draw(ctx,g):find(supported and "사랑" or "John 3:16",1,true))
    assert(ctx.state.favorite.text=="사랑" and ctx.requests==0)
end
print("Font-dependent picker, offline restore, settings and sleep favorite passed")
