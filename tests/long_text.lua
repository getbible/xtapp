package.path = "app/?.lua;" .. package.path
local Long = require("domain.long_text")
local JSON = require("domain.bible_json")
local ctx = require("tests.support").new()
local decode = ctx.json.decode
function ctx.json:decode(bytes)
    -- One card chunk plus the carry of a split surrogate pair and quotes.
    assert(#bytes <= 32768+11+2)
    return decode(self,bytes)
end

-- Exercise every possible cut inside raw UTF-8, escapes and surrogate pairs.
local function pieces(s, width)
    return function(send)
        for pos=1,#s,width do send(s:sub(pos,pos+width-1)) end
    end
end
local raw = [=["Àß 🐟 \u00e9 \uD83D\uDE07 \" \\ \/ \t\n\r\b\f \u0000"]=] .. "\n\t "
for width=1,#raw do
    local text, count = Long.read(ctx,pieces(raw,width))
    assert(text == 'Àß 🐟 é 😇 " \\ / \t\n\r\b\f \0' and count == 1)
end
assert(Long.read(ctx,pieces('""',1)) == "")
for _, bad in ipairs({"", "null", "3", '""x', '"a" "b"', '"x', '"\\q"', '"\\u000"',
    '"\\uD800"', '"\\uDE07"', '"\\uD800\\u0001"', '"\\u00xx"', '"\n"', '"\x80"', '"\xc3"'}) do
    for _,width in ipairs({1,32}) do
        assert(not pcall(Long.read,ctx,pieces(bad,width)), "Accepted bad commentary text")
    end
end

-- Read the field inside a real JSON document. Use the same coroutine,
-- offsets and block boundaries as a chapter stored in the app's data file.
local function chapter(data, part)
    ctx.files.data["test.dat"] = "offset" .. data .. "next"
    local function run()
        local peek,object,array,value = JSON.reader(ctx,"test.dat",#data,6)
        local text, count
        object(function(key)
            if key ~= "entries" then return value(true) end
            array(function()
                object(function(k)
                    if k ~= "text" then return value(true) end
                    assert(not text)
                    text,count = Long.read(ctx,value,part)
                end)
            end,"manual")
        end)
        assert(not peek())
        return text,count
    end
    local co = coroutine.create(run)
    local ticks = 0
    while true do
        local ok, text, count = coroutine.resume(co)
        assert(ok,text)
        if coroutine.status(co) == "dead" then
            assert(ticks == (#data-1)//32768)
            return text,count
        end
        ticks = ticks+1
    end
end

local function verify(data,expected,first)
    local text,count = chapter(data)
    assert(count >= 1 and (count == 1) == (#expected <= 98304))
    if first then assert(text == first) end
    local pos = 1
    for part=1,count do
        local total = count
        if part > 1 then text,total = chapter(data,part) end
        assert(total == count and #text > 0 and #text <= 98304 and utf8.len(text))
        assert(expected:sub(pos,pos+#text-1) == text)
        pos = pos + #text
    end
    assert(pos == #expected+1)
    local missing, total = chapter(data,count+1)
    assert(missing == nil and total == count)
    return count
end

local function sample(text,first)
    local data = require("tests.json").encode({entries={{text=text}}})
    verify(data,text,first)
end
sample(("abc\n"):rep(24576))
local prefix = ("x"):rep(98303)
sample(prefix .. "🐟end",prefix)
local paragraph = ("y"):rep(95000) .. "\n\n"
sample(paragraph .. ("another line\n"):rep(20000),paragraph)
sample(("\t🐟\\é"):rep(38000))
if arg[1] then
    local file = assert(io.open(arg[1],"rb"))
    local data = file:read("a")
    file:close()
    local text = require("tests.json").decode(data).entries[1].text
    print("Verified long commentary", #text, "bytes in", verify(data,text), "parts")
end
print("Streamed commentary text, exact reconstruction, UTF-8 breaks and invalid input passed")
