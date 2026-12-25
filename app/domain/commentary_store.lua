-- Whole-commentary downloads run in the foreground on XTApp's single HTTP
-- slot. Resume uses published book revisions, never the 96-answer study ring.
local Api = require("domain.api")
local A = require("domain.commentary_archive")
local JSON = require("domain.bible_json")
local Store = {}
local ROOT = "https://commentaries.getbible.net/v1/"
local HASHES,TEMP = "gb-study-hashes.tmp","gb-study-payload.tmp"
local MAX = 8388608
local active

function Store.status(ctx,id)
    local index,_,n = A.index(ctx,id)
    if index then return {books=n,total=index.total,complete=index.complete} end
end

function Store.remove(ctx,id)
    local idx,data = A.paths(id)
    if not idx or active then return nil,"Unable to save" end
    for _,name in ipairs({data,idx}) do
        local ok,err = ctx.files:remove(name)
        if not ok and err ~= "not_found" then return nil,"Unable to save" end
    end
    return true
end

local function cleanup(op,keep)
    active = nil
    if op.ctx.device and op.ctx.device.keep_awake then op.ctx.device:keep_awake(0) end
    op.ctx.files:remove(TEMP)
    if not keep then op.ctx.files:remove(HASHES) end
end

function Store.cancel()
    local op = active
    if not op then return end
    if op.handle then op.handle:cancel() end
    cleanup(op)
end

local function valid(condition)
    if not condition then error("Invalid commentary download",0) end
end

-- A proxy may close a large transfer before the host receives a response.
-- Recover with bounded byte ranges. A 2xx card write failure is different
-- and must never trigger another transfer.
local function ranges(ctx,path,file)
    local at,total = 0
    repeat
        local last = math.min(at+98303,(total or MAX)-1)
        local res = coroutine.yield({url=ROOT..path..".json",timeout_ms=60000,
            headers={Range="bytes="..at.."-"..last}})
        if not res.ok or res.status ~= 206 or res.err then return nil end
        local header = (res.headers or {})["content-range"] or ""
        local first,stop,size = header:match("^bytes (%d+)%-(%d+)/(%d+)$")
        size = tonumber(size)
        if not size or size > MAX or total and total ~= size or tonumber(first) ~= at
            or tonumber(stop) ~= math.min(last,size-1) or type(res.body) ~= "string"
            or #res.body <= 0 or #res.body ~= tonumber(stop)-at+1 then return nil end
        local write = at == 0 and ctx.files.write or ctx.files.append
        if not write(ctx.files,file,res.body) then error("Save failed: io_error",0) end
        at,total = at+#res.body,size
    until at == total
    return file
end

-- Yield HTTP requests and short timers to the same driver used by the
-- streaming reader. Never interpret a successful HTTP status as a saved file.
local function fetch(ctx,path,file,optional,alternative)
    -- Use a simple GET. The API's browser CORS policy does not accept
    -- Cache-Control as a request header in the Studio simulator.
    local opts = {url=ROOT..path..".json",timeout_ms=60000}
    if file then opts.save = {to="files",name=file} end
    for attempt=1,3 do
        if ctx.state.offline or not ctx.net then error("Unavailable offline",0) end
        local res = coroutine.yield(opts)
        if res.ok and res.status == 200 and not res.err and (not file or res.saved) then
            local n = file and ctx.files:size(file) or (res.body and #res.body)
            valid(n and n > 0 and (not res.bytes or n == res.bytes))
            return file or res.body
        end
        if optional and (res.err == "limit_exceeded" or res.status == 404 or res.status == 413) then
            return nil
        end
        if res.status == 200 and res.err == "io_error" then error("Save failed: io_error",0) end
        if not res.ok and (res.err == "io_error" or res.err == "timeout" or res.err == "limit_exceeded") then
            if alternative then
                local backup = alternative()
                if backup then
                    ctx.files:remove(file)
                    return nil,backup
                end
            end
            -- Try a smaller published document when a bulk response drops.
            if optional and attempt >= 2 then return nil end
        end
        if attempt == 2 and file and not res.ok and (res.err == "io_error" or res.err == "timeout") then
            if ranges(ctx,path,file) then return file end
        end
        if attempt == 3 or not (res.err == "timeout" or res.err == "io_error"
            or res.status == 429 or (res.status or 0) >= 500) then
            error(res.err or "HTTP " .. tostring(res.status),0)
        end
        coroutine.yield(600*attempt)
    end
end

-- The published manifest is larger than the in-memory HTTP response limit.
-- Keep only digests for this title. A favorites batch shares the same file.
local function revisions(ctx,id,reuse,index)
    -- A packaged checksum can authenticate a new download, never establish
    -- that an existing title is current or roll back a different revision.
    local function fallback()
        if not ctx.package or (index and (index.complete or index.revision)) then return end
        local data = ctx.package:read("commentary-checksums.json")
        local titles = data and ctx.json:decode(data)
        local row = titles and titles[id]
        if not row or (index and index.pending ~= row.module) then return end
        row.grouped = true
        return row
    end
    if not reuse or not ctx.files:exists(HASHES) then
        local _,backup = fetch(ctx,"hashes",HASHES,false,fallback)
        if backup then return backup end
    end
    local peek,object,_,value = JSON.reader(ctx,HASHES,ctx.files:size(HASHES))
    local hashes,prefix = {},id.."/"
    local schema,algorithm
    object(function(k)
        if k == "schema" then schema = value()
        elseif k == "algorithm" then algorithm = value()
        elseif k == "files" then
            object(function(path)
                local key
                if path == id..".json" then key = "module"
                elseif path:sub(1,#prefix) == prefix and path:sub(-5) == ".json" then
                    key = path:sub(#prefix+1,-6)
                end
                if not key then return value(true) end
                local hash = value()
                valid(not hashes[key] and type(hash) == "string" and #hash == 64 and hash:match("^%x+$"))
                hashes[key] = hash:lower()
            end)
        else value(true) end
    end)
    valid(not peek() and schema == "getbible-hashes-v1" and algorithm == "sha256"
        and hashes.module and hashes.books)
    return hashes
end

local function coverage(ctx,id,hashes)
    local raw = fetch(ctx,id.."/books")
    A.check(ctx,raw,hashes.books)
    local doc = ctx.json:decode(raw)
    valid(type(doc) == "table" and doc.schema == "getbible-commentary-books-v1" and doc.commentary == id
        and type(doc.books) == "table" and #doc.books == doc.book_count and #doc.books > 0)
    local plan = {}
    for _,row in ipairs(doc.books) do
        local n = row.book
        valid(math.type(n) == "integer" and n >= 1 and n <= 83 and not plan[n] and hashes[tostring(n)]
            and type(row.chapters) == "table" and #row.chapters > 0)
        local prev = -1
        for _,ch in ipairs(row.chapters) do
            valid(math.type(ch) == "integer" and ch > prev and (hashes.grouped or hashes[n.."/"..ch]))
            prev = ch
        end
        plan[n] = row
    end
    return doc.books,plan
end

local function install(ctx,module,progress,reuse)
    local id = module.id
    local index,err = A.index(ctx,id)
    if err then error(err,0) end
    local hashes = revisions(ctx,id,reuse,index)
    if index and index.complete and index.revision == hashes.module then return end
    local books,plan = coverage(ctx,id,hashes)
    index = index or {id=id,books={}}
    local fresh = not next(index.books) and not index.partial
    index.total,index.complete,index.pending = #books,false,hashes.module
    -- Retain the previous revision of a changed book until the replacement
    -- is verified. An interrupted refresh cannot publish incomplete data.
    for k in pairs(index.books) do
        if not plan[tonumber(k)] then index.books[k] = nil end
    end
    if index.partial and index.partial.sha ~= hashes[index.partial.book] then index.partial = nil end
    A.save(ctx,index)
    local done = 0
    local function commit(n,chapters)
        local key = tostring(n)
        -- A compact book checksum covers the ordered list of all its
        -- chapter SHA-256 digests. No part becomes visible before it matches.
        if hashes.grouped then
            local list = {}
            for i,ch in ipairs(plan[n].chapters) do
                local rec = chapters[tostring(ch)]
                valid(type(rec[4]) == "string" and #rec[4] == 64)
                list[i],rec[4] = rec[4],nil
            end
            if index.partial and index.partial.book == key then
                index.partial = nil
                A.save(ctx,index)
            end
            A.check(ctx,table.concat(list),hashes[key])
        end
        A.commit(ctx,index,n,hashes[key],chapters)
        done = done+1
        progress(done,#books)
    end
    local function split(row)
        local n,key = row.book,tostring(row.book)
        local part = index.partial
        if not part or part.book ~= key then
            part = {book=key,sha=hashes[key],chapters={},grouped=hashes.grouped}
            index.partial = part
        end
        for i,ch in ipairs(row.chapters) do
            if not part.chapters[tostring(ch)] then
                progress(done,#books,i,#row.chapters)
                fetch(ctx,id.."/"..key.."/"..ch,TEMP)
                local rec = A.import(ctx,TEMP,index,hashes,{book=n,chapter=ch},"chapter")
                part.chapters[tostring(ch)] = rec
                part.bytes = tostring(tonumber(rec[1])+rec[2])
                A.save(ctx,index)
            end
        end
        commit(n,part.chapters)
    end
    progress(0,#books)
    if fresh and module.bytes and module.bytes <= (hashes.grouped and 262144 or MAX) and fetch(ctx,id,TEMP,true) then
        A.import(ctx,TEMP,index,hashes,plan,"whole",commit)
    else
        for _,row in ipairs(books) do
            local n,key = row.book,tostring(row.book)
            local old = index.books[key]
            if old and old.sha == hashes[key] then
                done = done + 1
                progress(done,#books)
            elseif (index.partial and index.partial.book == key)
                or (#books == 1 and module.bytes and module.bytes > MAX)
                or not fetch(ctx,id.."/"..key,TEMP,true) then
                split(row)
            else
                A.import(ctx,TEMP,index,hashes,{[n]=row},"book",commit)
            end
        end
    end
    valid(done == #books)
    index.complete,index.revision,index.partial,index.pending = true,hashes.module,nil,nil
    A.save(ctx,index)
end

function Store.download(ctx,module,done,progress,reuse,keep)
    Store.cancel()
    if not A.paths(module.id) then return done(nil,"Invalid commentary") end
    local op = {ctx=ctx}
    active = op
    local task = coroutine.create(function()
        local ok,err = pcall(install,ctx,module,progress,reuse)
        if not ok and err == "Commentary download hash mismatch" then
            -- A publication can race the manifest. Retry once against a new
            -- manifest and resume at the first unverified book.
            return install(ctx,module,progress,false)
        end
        if not ok then error(err,0) end
    end)
    local function finish(ok,err)
        cleanup(op,ok and keep)
        done(ok,err)
    end
    local function later(delay,fn)
        local timer,err = ctx:after(delay,function() if active == op then fn() end end)
        if not timer then return finish(nil,err) end
        op.handle = timer
    end
    local function step(response)
        if active ~= op then return end
        ctx.budget:extend()
        local ok,request = coroutine.resume(task,response)
        if active ~= op then return end
        if not ok then return finish(nil,tostring(request)) end
        if coroutine.status(task) == "dead" then return finish(true) end
        if type(request) ~= "table" then return later(request or 1,step) end
        local busy = 0
        local function send()
            if ctx.device and ctx.device.keep_awake then ctx.device:keep_awake(120000) end
            local handle,err = Api.request(ctx, request,function(_,reply) step(reply) end)
            if handle then op.handle = handle
            elseif err == "busy" and busy < 8 then
                busy = busy+1
                later(300,send)
            else finish(nil,err or "Download failed") end
        end
        send()
    end
    step()
end

return Store
