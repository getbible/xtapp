-- The network API can only save into the app's own folder. Check the
-- complete transfer there before creating a new file in the shared Fonts
-- folder. A font already on the card always belongs to the reader.
local Download = {}
local BLOCK, LIMIT = 65536, 8388608
local active

local function check(value, reason)
    if not value then error(reason or "Download failed",0) end
    return value
end

local function cleanup(op)
    active = nil
    if op.handle then op.handle:cancel() end
    for _,path in ipairs(op.parts) do op.ctx.files:remove(path) end
    -- Only roll back a partial file created by this running operation.
    if op.created and op.folder:size(op.created) == op.written then
        op.folder:remove(op.created)
    end
end

function Download.cancel()
    if active then cleanup(active) end
end

-- XTApp has one-shot SHA-256. Hash the ordered raw block digests as in
-- scripts/fonts.mjs so even a large font never has to fit in the Lua heap.
local function verify(ctx, font, read)
    local digests = {}
    for offset=0,font.bytes-1,BLOCK do
        local size = math.min(BLOCK,font.bytes-offset)
        local chunk = read(offset,size)
        check(chunk and #chunk == size,"Unable to save")
        digests[#digests+1] = check(ctx.hash:sha256(chunk))
        if #digests % 4 == 0 then coroutine.yield() end
    end
    local checksum = ctx.hex:encode(check(ctx.hash:sha256(table.concat(digests))))
    if checksum == font.checksum then return digests end
end

local function existing(ctx, folder, font, name)
    if folder:size(name) ~= font.bytes then return false end
    return verify(ctx,font,function(at,len) return folder:read(name,at,len) end)
end

-- Requests larger than the host's save limit need exact, non-overlapping
-- ranges. Reject proxies returning the full body or a different revision.
local function stage(op, font)
    local ctx = op.ctx
    check(ctx.net and not ctx.state.offline,"Unavailable offline")
    local number = 0
    for offset=0,font.bytes-1,LIMIT do
        local size = math.min(LIMIT,font.bytes-offset)
        -- The app folder is user-visible. Only clean up files created by
        -- this transfer, including when Back cancels a pending request.
        local path
        repeat
            number = number + 1
            check(number <= 512,"Unable to save")
            path = "gb-font-" .. number .. ".tmp"
        until not ctx.files:exists(path)
        local request = {url=font.url,timeout_ms=60000,save={to="files",name=path}}
        local range
        if font.bytes > LIMIT then
            range = offset .. "-" .. (offset+size-1)
            request.headers = {Range="bytes=" .. range,["Accept-Encoding"]="identity"}
        end
        local reply = coroutine.yield(request)
        if reply.saved then op.parts[#op.parts+1] = path end
        check(reply.ok and reply.saved and not reply.err and reply.bytes == size,
            reply.err == "no_network" and "Unavailable offline" or "Download failed")
        if range then
            check(reply.status == 206 and reply.headers
                and reply.headers["content-range"] == "bytes " .. range .. "/" .. font.bytes)
        else
            check(reply.status == 200)
        end
        check(ctx.files:size(path) == size)
    end
end

local function install(op, font)
    local ctx = op.ctx
    local folder = check(ctx.files:folder("Fonts"),"Unable to save")
    op.folder = folder
    local name = font.name
    -- Reuse a matching upstream file or our own alternate filename. Never
    -- repair, truncate or overwrite an existing file, even on a retry.
    for i=0,8 do
        if i > 0 then name = "GetBible-" .. i .. "-" .. font.name end
        local size,err = folder:size(name)
        if not size then
            check(err == "not_found","Unable to save")
            break
        end
        if existing(ctx,folder,font,name) then return name end
        check(i < 8,"Unable to save")
    end

    stage(op,font)
    local function read(at,len)
        return ctx.files:read(op.parts[at // LIMIT + 1],at % LIMIT,len)
    end
    local blocks = check(verify(ctx,font,read))
    for i,digest in ipairs(blocks) do
        local offset = (i-1)*BLOCK
        local chunk = read(offset,math.min(BLOCK,font.bytes-offset))
        check(chunk and ctx.hash:sha256(chunk) == digest)
        local length,err = folder:size(name)
        if offset == 0 then
            check(not length and err == "not_found","Unable to save")
        else
            check(length == offset,"Unable to save")
        end
        check(folder:append(name,chunk),"Unable to save")
        op.created,op.written = name,offset+#chunk
        if i%4 == 0 then coroutine.yield() end
    end
    check(existing(ctx,folder,font,name),"Unable to save")
    op.created = nil
    return name
end

-- Yield between card operations as well as network requests. Back cancels
-- the pending callback, and a late network response cannot reopen a screen.
function Download.install(ctx, font, done)
    Download.cancel()
    local op = {ctx=ctx,parts={}}
    active = op
    local worker = coroutine.create(function() return install(op,font) end)
    local function finish(name,reason)
        cleanup(op)
        done(name,reason)
    end
    local step
    local function send(request, retry)
        if active ~= op then return end
        local handle,err = ctx.net:request(request,function(_,reply) step(reply) end)
        if not handle and err == "busy" and retry < 6 then
            handle,err = ctx:after(250,function() send(request,retry+1) end)
        end
        if not handle then return finish(nil,"Download failed") end
        op.handle = handle
    end
    step = function(reply)
        if active ~= op then return end
        op.handle = nil
        ctx.budget:extend()
        local ok,value = coroutine.resume(worker,reply)
        if not ok then return finish(nil,value) end
        if coroutine.status(worker) == "dead" then return finish(value) end
        if value then return send(value,0) end
        op.handle = ctx:after(1,function() step() end)
        if not op.handle then finish(nil,"Download failed") end
    end
    step()
end

return Download
