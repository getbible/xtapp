-- One append-only data file and a small atomic index per commentary. The
-- book directories live with the data, so opening a verse loads at most one.
local JSON = require("domain.bible_json")
local A = {}
local LIMIT = 262144
local function requireValid(ok)
    if not ok then error("Invalid commentary download",0) end
end

function A.paths(id)
    if type(id) ~= "string" or #id > 64 or not id:match("^[a-z0-9_-]+$") then return end
    local base = "gb-commentary-v1-" .. id
    return base .. ".idx", base .. ".dat"
end

local function read(files,path,offset,length)
    if not length or length < 1 or length > LIMIT then return end
    local pieces = {}
    while length > 0 do
        local n = math.min(65536,length)
        local bytes = files:read(path,offset,n)
        if not bytes or #bytes ~= n then return end
        pieces[#pieces+1] = bytes
        offset,length = offset+n,length-n
    end
    return table.concat(pieces)
end

local function document(ctx,path,at,n)
    local data = read(ctx.files,path,at,n)
    if not data then return end
    local doc = ctx.json:decode(data)
    if type(doc) == "table" then return doc end
end

-- JSON numbers may pass through a single-precision float on the reader.
-- Persist card offsets and signed CRCs as decimal strings.
local function range(at,n,size)
    at = tonumber(at)
    return math.type(at) == "integer" and math.type(n) == "integer"
        and at >= 0 and n > 0 and at <= size and n <= size-at
end

function A.index(ctx,id)
    local name,data = A.paths(id)
    if not name then return nil,"Invalid commentary" end
    local size,err = ctx.files:size(name)
    if not size and err == "not_found" then return nil end
    local doc = size and document(ctx,name,0,size)
    if not doc or doc.id ~= id or type(doc.books) ~= "table" or math.type(doc.total) ~= "integer"
        or doc.total < 1 or doc.total > 83 then return nil,"Cannot read commentary index" end
    local bytes = ctx.files:size(data) or 0
    local count = 0
    for key,record in pairs(doc.books) do
        if type(record) == "table" and range(record.at,record.size,bytes) then
            if record.sha then count = count + 1 end
        else
            doc.books[key], doc.complete = nil,false
        end
    end
    if doc.partial and (type(doc.partial) ~= "table" or type(doc.partial.chapters) ~= "table"
        or not range(0,tonumber(doc.partial.bytes),bytes)) then doc.partial = nil end
    doc.complete = doc.complete == true and count == doc.total
    return doc,nil,count
end

function A.save(ctx,index)
    local name = A.paths(index.id)
    local bytes = ctx.json:encode(index)
    if not bytes or not ctx.files:write(name,bytes) then error("Unable to save",0) end
end

-- Quarantine only the damaged revision. Other chapters in the same
-- book are still readable. Download will replace that book on the next run.
function A.damaged(ctx,id,book,chapter)
    local index = A.index(ctx,id)
    if not index then return end
    local part = index.partial
    if part and part.book == book and part.chapters[tostring(chapter)] then
        part.chapters[tostring(chapter)] = nil
    elseif index.books[book] then
        index.books[book].sha = nil
    end
    index.complete = false
    pcall(A.save,ctx,index)
end

function A.chapter(ctx,id,book,chapter)
    local index,err = A.index(ctx,id)
    if not index then return nil,err end
    local _,path = A.paths(id)
    local key,part = tostring(chapter),index.partial
    local rec = part and not part.grouped and part.book == book and part.chapters[key]
    local dir = index.books[book]
    if not rec and dir then
        local chapters = document(ctx,path,tonumber(dir.at),dir.size)
        if not chapters then return nil,"Cannot read commentary directory" end
        rec = chapters[key]
    end
    if not rec then return nil,nil,dir ~= nil or index.complete end
    if type(rec) ~= "table" or not range(rec[1],rec[2],ctx.files:size(path) or 0)
        or type(rec[3]) ~= "table" then return nil,"Invalid commentary index" end
    return {path=path,offset=tonumber(rec[1]),size=rec[2],checks=rec[3],id=id,book=book,chapter=chapter}
end

-- The host SHA function returns a raw digest. Only one chapter is ever
-- collected, and very large chapters use bounded incremental updates.
local function digest(ctx,bytes)
    local raw = ctx.hash:sha256(bytes)
    if not raw then error("Cannot verify commentary download",0) end
    return (raw:gsub(".",function(c) return ("%02x"):format(c:byte()) end))
end

function A.check(ctx,bytes,expected)
    if digest(ctx,bytes) ~= expected then error("Commentary download hash mismatch",0) end
end

local function append(files,path,bytes)
    if not files:append(path,bytes) then error("Unable to save",0) end
end

local function copy(ctx,path,source,offset,n,expected,grouped)
    local files = ctx.files
    local at,err = files:size(path)
    if not at and err ~= "not_found" then error("Unable to save",0) end
    local checks = {}
    local function put(bytes)
        for i=1,#bytes,32768 do
            checks[#checks+1] = tostring(ctx.hash:crc32(bytes:sub(i,i+32767)))
        end
        append(files,path,bytes)
    end
    local checksum
    if n <= LIMIT then
        local bytes = read(files,source,offset,n)
        requireValid(bytes)
        checksum = digest(ctx,bytes)
        if not grouped and checksum ~= expected then error("Commentary download hash mismatch",0) end
        put(bytes)
    else
        local sha = require("domain.sha256").new()
        for i=0,n-1,32768 do
            local chunk = read(files,source,offset+i,math.min(n-i,32768))
            requireValid(chunk)
            for j=1,#chunk,8192 do
                sha:update(chunk:sub(j,j+8191))
                coroutine.yield()
            end
        end
        checksum = sha:finish()
        if not grouped and checksum ~= expected then error("Commentary download hash mismatch",0) end
        for i=0,n-1,65536 do
            local chunk = read(files,source,offset+i,math.min(n-i,65536))
            requireValid(chunk)
            put(chunk)
            coroutine.yield()
        end
    end
    return {tostring(at or 0),n,checks,grouped and checksum or nil}
end

-- Each bulk object embeds the exact chapter document, including its LF.
-- Verify that document against its own published hash before indexing it.
function A.import(ctx,source,index,hashes,plan,kind,commit)
    local _,path = A.paths(index.id)
    local size = ctx.files:size(source)
    local peek,object,array,value,position = JSON.reader(ctx,source,size)
    local function container(schema,field,handle)
        local found,identity,doc = false,false,{}
        object(function(k)
            if k == field then
                requireValid(not found and identity and doc.schema == schema and peek() == "[")
                found = true
                handle(doc)
            elseif k == "schema" or k == "commentary" or k == "book" or k == "chapter" then
                requireValid(doc[k] == nil)
                doc[k] = value()
                if k == "commentary" then identity = doc[k] == index.id end
            else value(true) end
        end)
        requireValid(found)
        return doc
    end

    local function chapter(book,expected)
        requireValid(peek() == "{")
        local start = position()
        local doc = container("getbible-commentary-chapter-v1","entries",function() value(true) end)
        peek() -- include trailing whitespace up to the array delimiter
        requireValid(doc.book == book and doc.chapter == expected)
        return copy(ctx,path,source,start,position()-start,hashes[book.."/"..expected],hashes.grouped)
    end
    if kind == "chapter" then
        local rec = chapter(plan.book,plan.chapter)
        requireValid(not peek())
        return rec
    end

    local found = {}
    local function book()
        local chapters,number = {},nil
        container("getbible-commentary-book-v1","chapters",function(doc)
            local row = plan[doc.book]
            requireValid(row and not found[doc.book])
            number = doc.book
            local i = 0
            array(function()
                i = i+1
                local ch = row.chapters[i]
                requireValid(ch ~= nil)
                chapters[tostring(ch)] = chapter(number,ch)
            end,"manual")
            requireValid(i == #row.chapters)
        end)
        found[number] = true
        if kind == "book" then requireValid(not peek()) end
        commit(number,chapters)
    end
    if kind == "whole" then
        container("getbible-commentary-v1","books",function() array(book,"manual") end)
    else book() end
    requireValid(not peek())
    for id in pairs(plan) do requireValid(found[id]) end
end

function A.commit(ctx,index,book,sha,chapters)
    local _,path = A.paths(index.id)
    local bytes,offset = ctx.json:encode(chapters),ctx.files:size(path)
    if not bytes or not offset then error("Unable to save",0) end
    append(ctx.files,path,bytes)
    index.books[tostring(book)] = {at=tostring(offset),size=#bytes,sha=sha}
    if index.partial and index.partial.book == tostring(book) then index.partial = nil end
    A.save(ctx,index)
end

return A
