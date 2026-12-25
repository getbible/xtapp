-- Test the card archive independently of menus or recently visited answers.
-- Run with a fixture directory for an optional replay of the published Abbott.
package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
local Store = require("domain.commentary_store")
local Study = require("domain.study")
local SHA = require("domain.sha256")
local json = require("tests.json")
local root = "https://commentaries.getbible.net/v1/"

local function digest(bytes)
    local hash = SHA.new()
    hash:update(bytes)
    return hash:finish()
end

local function host(card)
    local ctx = Support.new()
    ctx.files = card or ctx.files
    function ctx.hash:sha256(bytes)
        assert(#bytes <= 262144,"Oversized host hash call")
        return (digest(bytes):gsub("..",function(pair) return string.char(tonumber(pair,16)) end))
    end
    return ctx
end

local function routes(ctx,first,expected)
    local paths = {}
    for i=first+1,ctx.requests do
        local url = ctx.urls[i]
        assert(url:sub(1,#root)==root and url:sub(-5)==".json",url)
        paths[#paths+1] = url:sub(#root+1,-6)
    end
    local actual = table.concat(paths," ")
    assert(actual==expected,"Expected "..expected..", got "..actual)
end

local function download(ctx,module,expected,success,reuse,keep)
    local first,calls,result,issue = ctx.requests,0
    local function progress(book,total,ch,chapters)
        assert(book>=0 and book<=total and total==module.book_count)
        if ch then assert(ch>0 and ch<=chapters) end
    end
    Store.download(ctx,module,function(ok,err)
        calls,result,issue = calls+1,ok,err
    end,progress,reuse,keep)
    ctx:drain()
    routes(ctx,first,expected)
    assert(calls==1)
    if success then
        assert(result and not issue,issue)
        local saved = assert(Store.status(ctx,module.id))
        assert(saved.complete and saved.books==module.book_count and saved.total==saved.books)
    else
        assert(not result and issue)
    end
    for name in pairs(ctx.files.data) do
        if not keep then assert(not name:match("%.tmp$"),name) end
    end
    return issue
end

local function read(ctx,id,book,ch,v,offline)
    local first,reply = ctx.requests
    Study.comment(ctx,id,tostring(book),ch,v,offline,function(...)
        assert(not reply)
        reply = table.pack(...)
    end)
    ctx:drain()
    assert(ctx.requests==first,"Reading from the card used HTTP")
    assert(reply,"Missing offline result")
    return table.unpack(reply,1,reply.n)
end

if arg[1] then
    local ctx = host()
    for file,path in pairs({["abbott-books"]="abbott/books",abbott="abbott",hashes="hashes"}) do
        local f = assert(io.open(arg[1].."/"..file..".json","rb"))
        ctx.responses[root..path..".json"] = f:read("a")
        f:close()
    end
    local module = {id="abbott",bytes=#ctx.responses[root.."abbott.json"],book_count=27}
    download(ctx,module,"hashes abbott/books abbott",true)
    local offline = host(ctx.files)
    assert(read(offline,"abbott",40,1,1,true):find("pedigree",1,true))
    assert(read(offline,"abbott",66,22,17,true):find("The bride",1,true))
    print("Published Abbott module, first and last book offline passed")
    return
end

-- Write the same chapter bytes, including the final LF, for direct, book,
-- and whole-module responses. Chapter zero and gaps are legitimate coverage.
local function publish(ctx,id,rows,large)
    local books,coverage = {},{}
    local function add(path,bytes)
        ctx.responses[root..path..".json"] = bytes
        return bytes
    end
    for i,row in ipairs(rows) do
        local book,chapters = row.book,{}
        local prefix = '"commentary":"'..id..'","language":"en","book":'..book
        for j,ch in ipairs(row.chapters) do
            local where = '"book":'..book..',"chapter":'..ch
            local text = json.encode((row.text or "Note").."  Lu 2:14,16")
            local entry = '{'..where..',"verse":14,"verses":[14,16],"text":'..text..
                ',"references":[{"book":42,"chapter":2,"verse":14,"verses":[14,16],"text":"Lu 2:14,16","ref":"Luke 2:14,16"}]}'
            if ch==0 then entry = '{'..where..',"verse":0,"text":"Introduction"}' end
            if row.long==ch then
                -- Force streaming SHA and multiple CRC blocks without a huge single entry.
                local filler = '{'..where..',"verse":1,"text":"'..("a"):rep(8192)..'"},'
                entry = filler:rep(33)..entry
            end
            chapters[j] = add(id.."/"..book.."/"..ch,
                '{"schema":"getbible-commentary-chapter-v1",'..prefix..',"chapter":'..ch..',"entries":['..entry..']}\n')
        end
        books[i] = add(id.."/"..book,'{"schema":"getbible-commentary-book-v1",'..prefix..
            ',"chapters":['..table.concat(chapters,",")..']}\n')
        coverage[i] = {book=book,name="Book "..book,chapters=row.chapters}
    end
    add(id.."/books",json.encode({schema="getbible-commentary-books-v1",commentary=id,book_count=#books,books=coverage}).."\n")
    local all = add(id,'{"schema":"getbible-commentary-v1","commentary":"'..id..'","books":['..table.concat(books,",")..']}\n')
    local files = {}
    for url,body in pairs(ctx.responses) do
        if url~=root.."hashes.json" then files[url:sub(#root+1)] = digest(body) end
    end
    add("hashes",json.encode({schema="getbible-hashes-v1",algorithm="sha256",files=files}).."\n")
    return {id=id,book_count=#books,bytes=large and 8388609 or #all}
end

local function interrupt(ctx,module,path)
    Store.download(ctx,module,function() error("Late download callback") end,function() end)
    while ctx.urls[ctx.requests]~=root..path..".json" do assert(ctx:tick()) end
    Store.cancel()
    ctx:drain()
    for name in pairs(ctx.files.data) do assert(not name:match("%.tmp$"),name) end
    local partial = assert(Store.status(ctx,module.id))
    assert(not partial.complete and partial.total==module.book_count)
    return partial.books
end

local ctx = host()
local rows = {{book=43,chapters={0,3}},{book=45,chapters={5}}}

-- Simulate a proxy dropping the large index. Only accept consecutive
-- ranges, including the short final piece, before verifying the module.
local function rangeHost(invalid)
    local proxy = host()
    local module = publish(proxy,"small",rows)
    local manifest = root.."hashes.json"
    local body = proxy.responses[manifest] .. (" "):rep(100000)
    local request = proxy.net.request
    function proxy.net:request(opts,receive)
        if opts.url == manifest then
            local reply = {ok=false,status=0,err="io_error"}
            if opts.headers and opts.headers.Range then
                local a,b = opts.headers.Range:match("^bytes=(%d+)%-(%d+)$")
                a,b = tonumber(a),math.min(tonumber(b),#body-1)
                local range = "bytes "..(invalid and a+1 or a).."-"..b.."/"..#body
                reply = {ok=true,status=206,headers={["content-range"]=range},body=body:sub(a+1,b+1)}
            end
            proxy.responses[manifest] = reply
        end
        return request(self,opts,receive)
    end
    proxy.device = {radios=function() return {wifi_connected=false} end}
    return proxy,module
end
local proxy,mod = rangeHost(false)
-- The first transport failure also checks whether the browser rejected
-- User-Agent. Later failures follow the existing byte-range retry policy.
download(proxy,mod,"hashes hashes hashes hashes hashes small/books small",true)
proxy,mod = rangeHost(true)
download(proxy,mod,"hashes hashes hashes hashes",false)
assert(not Store.status(proxy,"small"))

-- A dropped manifest can use pinned book checksums for a first install.
-- Never expose unverified partial chapters, accept a different document,
-- or claim that the packaged snapshot confirms a refresh.
local function snapshotHost()
    local device = host()
    local title = publish(device,"snapshot",{{book=43,chapters={1,2}}},true)
    local path = root.."hashes.json"
    local files = json.decode(device.responses[path]).files
    local pin = json.encode({snapshot={module=files["snapshot.json"],books=files["snapshot/books.json"],
        ["43"]=digest(files["snapshot/43/1.json"]..files["snapshot/43/2.json"])}})
    function device.package:read(name)
        assert(name=="commentary-checksums.json")
        return pin
    end
    device.responses[path] = {ok=false,status=0,err="io_error"}
    device.device = {keep_awake=function(self,n) self.awake = n end}
    return device,title
end
local device,title = snapshotHost()
assert(interrupt(device,title,"snapshot/43/2")==0)
assert(device.device.awake==0 and not read(device,"snapshot",43,1,16,true))
download(device,title,"hashes snapshot/books snapshot/43/2",true)
assert(device.device.awake==0 and read(device,"snapshot",43,1,16,true))
download(device,title,"hashes hashes hashes hashes",false)
assert(Store.status(device,"snapshot").complete)
device,title = snapshotHost()
local path = root.."snapshot/43/2.json"
device.responses[path] = device.responses[path]:gsub("Note","Modified")
local attempt = "hashes snapshot/books snapshot/43/1 snapshot/43/2"
assert(download(device,title,attempt.." "..attempt,false):find("hash mismatch"))
assert(not Store.status(device,"snapshot").complete and not read(device,"snapshot",43,2,16,true))

local small = publish(ctx,"small",rows)
local other = publish(ctx,"other",{{book=42,chapters={2}}})
-- A favorites batch downloads one manifest, even across module boundaries.
download(ctx,small,"hashes small/books small",true,false,true)
download(ctx,other,"other/books other",true,true,false)
download(ctx,small,"hashes",true)
local cold = host(ctx.files)
cold.device = {radios=function() return {wifi_connected=false} end}
local text,err,cached,refs = read(cold,"small",43,3,16,false)
assert(text=="Note  Lu 2:14,16" and cached and not err,err)
assert(#refs==1 and refs[1].book=="42" and table.concat(refs[1].verses,",")=="14,16")
assert(text:sub(refs[1].spans[1],refs[1].spans[2])=="Lu 2:14,16")
-- A single-verse answer from an earlier session cannot mask a newer archive.
assert(cold.storage:write("study-v1-index",json.encode({next=2,keys={"c/small/43/3/14"}})))
assert(cold.storage:write("study-v1-1","c/small/43/3/14\t[]\nEarlier answer"))
assert(read(cold,"small",43,3,14,true)==text)
assert(not read(cold,"small",43,3,15,true))
assert(not read(cold,"small",43,2,14,true))
assert(read(cold,"small",43,0,0,true)=="Introduction")
cold.state.offline = true
assert(download(cold,small,"",false)=="Unavailable offline")
cold.state.favoriteCommentaries = {small="Saved"}
assert(Store.remove(cold,"small") and not Store.status(cold,"small"))
assert(cold.state.favoriteCommentaries.small=="Saved")
assert(read(cold,"small",43,3,14,true)=="Earlier answer")
assert(not read(cold,"small",45,5,14,true) and read(cold,"other",42,2,14,true))
assert(Store.remove(cold,"other") and not next(cold.files.data))

-- An obsolete catalogue size can force two fallbacks. The manifest and
-- verified books index remain authoritative throughout.
ctx = host()
local fallback = publish(ctx,"fallback",rows)
local limit = {ok=true,status=200,saved=false,err="limit_exceeded"}
ctx.responses[root.."fallback.json"] = limit
ctx.responses[root.."fallback/43.json"] = limit
download(ctx,fallback,"hashes fallback/books fallback fallback/43 fallback/43/0 fallback/43/3 fallback/45",true)
assert(read(ctx,"fallback",43,3,16,true)==text)

-- A large module keeps each verified book. Retry uses the card index after
-- cancellation, then refresh only requests books whose published hashes changed.
ctx = host()
local big = publish(ctx,"big",rows,true)
assert(interrupt(ctx,big,"big/45")==1)
assert(read(ctx,"big",43,3,16,true) and not read(ctx,"big",45,5,16,true))
local fresh = host(ctx.files)
fresh.responses,ctx = ctx.responses,fresh
local tail = "hashes big/books big/45"
download(ctx,big,tail,true)
rows[2].text = "Second revision"
publish(ctx,"big",rows,true)
download(ctx,big,tail,true)
assert(read(ctx,"big",45,5,14,true):find("Second revision",1,true))
rows[2].text = "Third revision"
publish(ctx,"big",rows,true)
local url = root.."big/45.json"
local good = ctx.responses[url]
ctx.responses[url] = good:gsub("Third revision","Wrong revision")
local mismatch = download(ctx,big,tail.." "..tail,false)
assert(mismatch:find("hash mismatch",1,true))
assert(read(ctx,"big",45,5,14,true):find("Second revision",1,true))
ctx.responses[url] = good
local append = ctx.files.append
function ctx.files:append() return nil,"io_error" end
assert(download(ctx,big,tail,false)=="Unable to save")
ctx.files.append = append
assert(read(ctx,"big",45,5,14,true):find("Second revision",1,true))
download(ctx,big,tail,true)
assert(read(ctx,"big",45,5,14,true):find("Third revision",1,true))

-- A single oversized book falls back to the exact published chapter list.
ctx = host()
local single = publish(ctx,"single",{{book=19,chapters={1,119},long=119}},true)
assert(interrupt(ctx,single,"single/19/119")==0)
assert(read(ctx,"single",19,1,16,true))
download(ctx,single,"hashes single/books single/19/119",true)
assert(read(host(ctx.files),"single",19,119,16,true)=="Note  Lu 2:14,16")
-- Silent damage to the final block must be detected before presenting text.
for name,body in pairs(ctx.files.data) do
    if name:match("%.dat$") then
        local at = assert(body:find("Note  Lu",262144,true))
        ctx.files.data[name] = body:sub(1,at-1).."Fake"..body:sub(at+4)
    end
end
assert(not read(host(ctx.files),"single",19,119,16,true))
assert(read(host(ctx.files),"single",19,1,16,true)==text)
assert(not Store.status(ctx,"single").complete)
download(ctx,single,"hashes single/books single/19/1 single/19/119",true)
assert(read(host(ctx.files),"single",19,119,16,true)==text)
print("Whole commentary, hash refresh, book and chapter resume, offline citations and removal passed")
