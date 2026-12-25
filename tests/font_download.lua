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
assert(ctx.requests==1,"A card write error retried the download")
ctx,folder = host()
folder.failWrite = true
install(ctx,folder,false)
print("Verified font install, offline reuse, collision, cancellation and card failures passed")

-- Keep the host's asynchronous request, cancellation and storage behavior.
-- Only the HTTP replies vary. The last range is short, and the 96 KiB
-- boundaries deliberately do not coincide with every 64 KiB hash block.
local RANGE = 98304
local function interrupted(reason, change)
    local ctx,folder = host()
    local request = ctx.net.request
    function ctx.net:request(opts,receive)
        assert(opts.url==font.url)
        if ctx.requests==0 then
            assert(opts.save and opts.save.to=="files")
            ctx.responses[font.url] = {ok=false,status=0,err=reason,saved=false,bytes=0}
        else
            local first = (ctx.requests-1)*RANGE
            local last = math.min(first+RANGE,#raw)-1
            local range = first .. "-" .. last
            assert(first<=last and not opts.save,"Unexpected retry or extra range")
            assert(opts.headers and opts.headers.Range=="bytes=" .. range,"Wrong range " .. range)
            local reply = {
                ok=true,status=206,body=raw:sub(first+1,last+1),bytes=last-first+1,
                headers={["content-range"]="bytes " .. range .. "/" .. #raw},
            }
            if change then change(reply,first) end
            ctx.responses[font.url] = reply
        end
        return request(self,opts,receive)
    end
    return ctx,folder
end

ctx,folder = interrupted("io_error")
install(ctx,folder,true)
assert(ctx.requests==4,"Expected one failed save and three ranges")

-- Drop the second range once. A retry must keep the first 96 KiB and
-- request exactly the missing bytes, without duplicating progress.
ctx,folder = interrupted("io_error")
local previous,missed = ctx.net.request
local progress = {}
ctx.device = {keep_awake=function(self,ms) self.awake = ms end}
function ctx.net:request(opts,receive)
    if ctx.requests==2 and not missed then
        assert(ctx.files:size("gb-font-1.tmp")==RANGE)
        missed = opts.headers.Range
        return ctx:after(1,function() receive(ctx,{ok=false,status=0,err="timeout"}) end)
    end
    if ctx.requests==2 then assert(opts.headers.Range==missed) end
    return previous(self,opts,receive)
end
Download.install(ctx,font,function(name,err)
    assert(name==font.name and not err)
end,function(count,total)
    assert(total==#raw and ctx.device.awake>0)
    progress[#progress+1] = count
end)
ctx:drain()
clean(ctx)
assert(missed and ctx.device.awake==0 and #progress==3)
assert(progress[1]==RANGE and progress[2]==2*RANGE and progress[3]==#raw)
assert(folder.data[font.name:lower()]==raw)

-- A preview proxy can omit Content-Range. Keep checking the actual bytes.
ctx,folder = interrupted("timeout",function(reply) reply.headers = {} end)
install(ctx,folder,true)
assert(ctx.requests==4)

-- Reject the second part even after staging the first. A short body is
-- invalid even when the advertised byte count still matches the request.
for _,change in ipairs({
    function(reply) reply.headers["content-range"] = "bytes 0-98303/" .. #raw end,
    function(reply) reply.body = reply.body:sub(1,-2) end,
    function(reply) reply.status = 200 end,
}) do
    ctx,folder = interrupted("io_error",function(reply,first)
        if first==RANGE then change(reply) end
    end)
    install(ctx,folder,false)
    assert(ctx.requests==3,"Invalid range did not stop the transfer")
end

-- A same-length substitution passes HTTP validation. Only the complete
-- digest can detect this when the proxy hides the Content-Range header.
ctx,folder = interrupted("io_error",function(reply,first)
    reply.headers = {}
    if first==2*RANGE then reply.body = reply.body:sub(1,-2) .. "?" end
end)
install(ctx,folder,false)
assert(ctx.requests==4)

ctx,folder = interrupted("timeout")
Download.install(ctx,font,function() error("Cancelled range completed") end)
while ctx.requests<3 do assert(ctx:tick(),"Second range was never requested") end
assert(ctx.net.busy and next(ctx.files.data),"Expected a staged part and pending request")
Download.cancel()
ctx:drain()
clean(ctx)
assert(ctx.requests==3 and not next(folder.data))

ctx,folder = interrupted("no_network")
install(ctx,folder,false)
assert(ctx.requests==1,"No connection should prevent a range retry")
ctx,folder = host()
ctx.state.offline = true
install(ctx,folder,false)
assert(ctx.requests==0,"Offline mode must not make a request")
print("Font range fallback, validation, cancellation and offline behavior passed")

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

-- The Studio host can expose a Fonts handle and allow size lookups, yet
-- return not_supported on the first write. Do not fetch a file it cannot
-- install. The manual link must point to the same pinned file.
local studio,press = session(false)
assert(studio.folder:write("gb-font-check-1.tmp","leave this alone"))
local checks = 0
function studio.folder:write(name)
    assert(name=="gb-font-check-2.tmp")
    checks = checks+1
    return nil,"not_supported"
end
press()
for _,keyName in ipairs({"back","down","down","ok","down","ok"}) do press(keyName) end
for i=1,2 do
    local instructions = press("ok")
    assert(instructions:find(font.name,1,true) and instructions:find("preview settings",1,true))
    assert(not instructions:find("Unable to save",1,true))
    press("back")
end
assert(checks==1 and studio.folder:read("gb-font-check-1.tmp")=="leave this alone")
for _,url in ipairs(studio.urls) do assert(url~=font.url) end
press("ok")
local target
studio.qr = {}
function studio.qr:encode(url) target=url end
press("ok")
assert(target==font.url and studio.state.translation=="kjv" and not studio.state.fontRequest)
on_leave()
print("Read-only Studio font setup and pinned download link passed")
