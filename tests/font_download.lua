-- No real font or network is needed. The TrueType header and synthetic
-- payload exceed a single card write and end with a short fifth hash block.
package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
local SHA = require("domain.sha256")
local Download = require("domain.font_download")
local raw = string.pack(">I4I2I2I2I2",65536,12,128,3,64) .. ("\0glyf\255!"):rep(40960)
local font = {
    name = "NanumGothic-Regular.ttf",
    url = "https://raw.githubusercontent.com/getbible/xtapp/" .. ("ab"):rep(20) ..
        "/fonts/NanumGothic-Regular.ttf",
    bytes = #raw,
    -- Independently generated with Python hashlib: SHA-256 of the ordered
    -- binary SHA-256 digests of successive 65,536-byte blocks.
    checksum = "ff8a84fcfe522ad21275c0e4b4c2a50b42c013fcd9354ff64e29974394b4aeeb",
}

local function host(folder)
    local ctx = Support.new()
    folder = folder or Support.new().files
    folder.path = "/Fonts"
    function ctx.files:folder(name)
        assert(name=="Fonts")
        return folder
    end
    function ctx.hash:sha256(data)
        assert(#data<=1048576)
        local hash = SHA.new()
        hash:update(data)
        return (hash:finish():gsub("..",function(pair) return string.char(tonumber(pair,16)) end))
    end
    ctx.hex = {}
    function ctx.hex:encode(data)
        return (data:gsub(".",function(byte) return string.format("%02x",byte:byte()) end))
    end
    ctx.responses[font.url] = raw
    return ctx,folder
end

local function clean(ctx)
    assert(not ctx.net.busy and not next(ctx.files.data),"Leaked request or staging file")
end

local function install(ctx,folder,expected)
    local calls,name,err = 0
    Download.install(ctx,font,function(result,issue)
        calls,name,err = calls+1,result,issue
    end)
    ctx:drain()
    clean(ctx)
    assert(calls==1,"Missing or duplicate completion")
    if expected then
        assert(name and not err,err)
        assert(name:lower():match("%.ttf$") and folder.data[name:lower()]==raw)
        for path in pairs(folder.data) do
            assert(path==name:lower() or path==font.name:lower(),"Unexpected public file " .. path)
        end
    else
        assert(name==nil and err and not next(folder.data),"Published an invalid or incomplete font")
    end
    return name
end

local ctx,folder = host()
local installed = install(ctx,folder,true)
assert(ctx.requests>0 and ctx.urls[1]==font.url)
local offline = host(folder)
offline.state.offline,offline.responses = true,{}
assert(install(offline,folder,true)==installed and offline.requests==0)

-- Alter only the final byte, keeping the header and advertised size intact.
local changed = raw:sub(1,-2) .. "?"
ctx,folder = host()
ctx.responses[font.url] = changed
install(ctx,folder,false)
assert(ctx.requests>0)

-- A user's file can match the requested name and size but differ in content.
ctx,folder = host()
assert(folder:store(font.name,changed,math.maxinteger))
local alternate = install(ctx,folder,true)
assert(alternate:lower()~=font.name:lower() and folder.data[font.name:lower()]==changed)

ctx,folder = host()
assert(ctx.files:write("gb-font-1.tmp","existing file"))
Download.install(ctx,font,function() error("Cancelled request completed") end)
for _=1,32 do
    if ctx.net.busy or not ctx:tick() then break end
end
assert(ctx.net.busy,"Download did not start")
Download.cancel()
ctx:drain()
assert(ctx.files:read("gb-font-1.tmp")=="existing file")
assert(ctx.files:remove("gb-font-1.tmp"))
clean(ctx)
assert(not next(folder.data))

-- The card can fill during either the initial save or the public copy.
ctx,folder = host()
ctx.files.failWrite = true
install(ctx,folder,false)
ctx,folder = host()
folder.failWrite = true
install(ctx,folder,false)
print("Verified font install, offline reuse, collision, cancellation and card failures passed")

-- A download must be an explicit translation choice. Returning from the
-- system font picker is a fresh session, including when the user cancelled.
dofile("app/index.lua")
local function session(enabled,previous)
    local ctx,folder = host(previous and previous.folder)
    ctx.folder = folder
    local _,g = Support.new()
    if previous then
        ctx.state = ctx.json:decode(previous.json:encode(previous.state))
        ctx.files.data = previous.files.data
    end
    local packaged = ctx.package.read
    function ctx.package:read(name)
        if name == "fonts.json" then
            font.languages = {"ko"}
            return ctx.json:encode({font})
        end
        return packaged(self,name)
    end
    local size = ctx.fonts.size
    function ctx.fonts:size(px,sample)
        local face = size(self,px)
        if sample:find("하",1,true) and not enabled then face.px=nil end
        return face
    end
    ctx.system = {}
    function ctx.system:can_open(name) return name=="settings.font" end
    function ctx.system:open(name)
        assert(self:can_open(name))
        self.opened = true
        return true
    end
    local root="https://api.getbible.net/v2/"
    ctx.responses[root.."translations.txt"]="abbreviation\ttranslation\tlanguage\tsha\n" ..
        "kjv\tKing James\tEnglish\tabc\nkorean\t한국어\tKorean\tdef\n"
    ctx.responses[root.."korean/books.json"]=ctx.json:encode({
        ["43"]={nr=43,abbreviation="korean",name="요한복음"}
    })
    ctx.responses[root.."korean/43/chapters.json"]=ctx.json:encode({
        ["3"]={book_nr=43,abbreviation="korean",chapter=3}
    })
    ctx.responses[root.."korean/43/3.json"]=ctx.json:encode({
        abbreviation="korean",book_nr=43,book_name="요한복음",chapter=3,
        verses={{verse=1,text="믿음"},{verse=16,text="사랑"}}
    })
    local function draw(key)
        if key then
            assert(on_input(ctx,{type="key",key=key,phase=key=="back" and "up" or "down"}))
        end
        ctx:drain()
        on_draw(ctx,g)
        return table.concat(g.texts,"\n")
    end
    on_load(ctx)
    return ctx,draw
end

local app,draw = session(false)
assert(draw():find("Nicodemus",1,true))
draw("back")
draw("down")
draw("down")
local menu = draw("ok")
assert(menu:find("More translations",1,true) and not menu:find("한국어",1,true))
draw("down")
assert(draw("ok"):find("Download font",1,true))
assert(not next(app.folder.data))
assert(draw("ok"):find(font.name,1,true))
assert(app.folder.data[font.name:lower()]==raw and not app.system.opened)
draw("ok")
assert(app.system.opened and app.state.fontRequest=="korean")
on_leave()
local cancelled,back = session(false,app)
assert(back():find("Nicodemus",1,true))
assert(not cancelled.state.fontRequest and cancelled.state.translation=="kjv")
on_leave()

-- Re-select the translation by search, reusing the already verified card
-- copy. Browsing or switching never downloads the same font a second time.
local again,key = session(false,cancelled)
key()
key("back")
key("down")
key("down")
key("ok")
key("ok")
again.input:answer("korean")
assert(key():find("KOREAN",1,true))
key("down")
assert(key("ok"):find(font.name,1,true))
key("ok")
for _,url in ipairs(again.urls) do assert(url~=font.url) end
on_leave()
local korean,read = session(true,again)
assert(read():find("믿음",1,true))
assert(korean.state.translation=="korean" and not korean.state.fontRequest)
on_leave()
print("Font selection, activation, cancellation, search and session restore passed")
