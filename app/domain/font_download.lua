-- The network API can only save into the app's own folder. Check the
-- complete transfer there before creating a new file in the shared Fonts
-- folder. A font already on the card always belongs to the reader.
local Download = {}
local BLOCK, LIMIT = 65536, 8388608
local unsupportedHost
local active

local function check(value, reason)
    if not value then error(reason or "Download failed",0) end
    return value
end

-- Preserve the host's failure code in Studio without logging URLs,
-- response bodies, the user's files or their reading position.
local function warn(ctx, detail)
    if ctx.log then ctx.log:warn("Font download: " .. detail) end
end

local function storageError(ctx, operation, at, err)
    if err == "not_supported" then
        unsupportedHost = ctx.files
        error("not_supported",0)
    end
    warn(ctx, string.format("%s at %d: %s",operation,at,tostring(err or "unexpected file size")))
    error("Unable to save",0)
end

-- Studio can expose a readable Fonts folder but reject every write.
-- Check after the user selects an edition, before spending any bandwidth.
-- Use a separate non-font file and leave all existing entries alone.
local function checkWritable(ctx, folder)
    if unsupportedHost == ctx.files then error("not_supported",0) end
    for i=1,32 do
        local path = "gb-font-check-" .. i .. ".tmp"
        local size,err = folder:size(path)
        if not size and err == "not_found" then
            local ok,why = folder:write(path,"GB")
            if not ok then storageError(ctx,"Fonts test write",0,why) end
            if folder:size(path) ~= 2 or folder:read(path,0,2) ~= "GB" then
                storageError(ctx,"Fonts test read",0)
            end
            local removed,reason = folder:remove(path)
            if not removed then storageError(ctx,"Fonts test cleanup",0,reason) end
            return
        end
        if not size then storageError(ctx,"Fonts test lookup",0,err) end
    end
    error("Unable to save",0)
end

-- The card can change between callbacks. Only extend the file at the
-- expected offset and do not replace an existing file at byte zero.
local function append(ctx, folder, name, offset, data)
    local root = folder == ctx.files and "app" or "Fonts"
    local size,err = folder:size(name)
    if offset == 0 then
        if size or err ~= "not_found" then storageError(ctx,root .. " create",offset,err) end
    elseif size ~= offset then
        storageError(ctx,root .. " size",offset,err or size)
    end
    local ok,why
    if offset == 0 then
        ok,why = folder:write(name,data)
    else
        ok,why = folder:append(name,data)
    end
    if not ok then storageError(ctx,root .. " write",offset,why) end
end

local function cleanup(op)
    active = nil
    if op.handle then op.handle:cancel() end
    if op.awake then op.ctx.device:keep_awake(0) end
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
        local chunk,err = read(offset,size)
        if not chunk or #chunk ~= size then storageError(ctx,"verify read",offset,err) end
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

-- Some connections close large file transfers before a response arrives.
-- Retry in small pieces inside the same staging file. The final digest is
-- still required before anything goes into the shared Fonts folder.
local function stageRanges(op, font, path, offset, size)
    local ctx = op.ctx
    for pos=offset,offset+size-1,98304 do
        local last = math.min(pos+98303,offset+size-1)
        local range = pos .. "-" .. last
        local request = {url=font.url,timeout_ms=20000,headers={Range="bytes=" .. range}}
        local reply
        -- A slow link should cost one small retry, not the entire transfer.
        for attempt=1,3 do
            reply = coroutine.yield(request)
            if reply.ok or (reply.err ~= "io_error" and reply.err ~= "timeout") then break end
        end
        -- Browsers may hide Content-Range. Reject any contradictory header
        -- or unrequested bytes even when the server otherwise reports 206.
        local header = (reply.headers or {})["content-range"]
        if not reply.ok or reply.err or reply.status ~= 206
            or type(reply.body) ~= "string" or #reply.body ~= last-pos+1
            or (header and header ~= "bytes " .. range .. "/" .. font.bytes) then
            warn(ctx,string.format("range at %d, HTTP %d, %s",
                pos,reply.status or 0,reply.err or "unexpected range"))
            error(reply.err or "Download failed",0)
        end
        append(ctx,ctx.files,path,pos-offset,reply.body)
        if pos == offset then op.parts[#op.parts+1] = path end
        if op.progress then op.progress(last+1,font.bytes) end
    end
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
        if not reply.ok and not reply.saved and (reply.err == "io_error" or reply.err == "timeout") then
            stageRanges(op,font,path,offset,size)
        elseif not reply.ok or not reply.saved or reply.err or reply.bytes ~= size then
            warn(ctx, string.format("HTTP %d, %s, saved=%s, %d/%d bytes",
                reply.status or 0,reply.err or "no error",tostring(reply.saved),reply.bytes or 0,size))
            if reply.ok and reply.err == "io_error" then error("Unable to save",0) end
            error(reply.err or "Download failed",0)
        elseif range then
            check(reply.status == 206 and reply.headers
                and reply.headers["content-range"] == "bytes " .. range .. "/" .. font.bytes)
        else
            check(reply.status == 200)
        end
        local actual,err = ctx.files:size(path)
        if actual ~= size then storageError(ctx,"app length",size,err or actual) end
    end
end

local function install(op, font)
    local ctx = op.ctx
    local folder,reason = ctx.files:folder("Fonts")
    if not folder then storageError(ctx,"Fonts folder",0,reason) end
    op.folder = folder
    local name = font.name
    -- Reuse a matching upstream file or our own alternate filename. Never
    -- repair, truncate or overwrite an existing file, even on a retry.
    for i=0,8 do
        if i > 0 then name = "GetBible-" .. i .. "-" .. font.name end
        local size,err = folder:size(name)
        if not size then
            if err ~= "not_found" then storageError(ctx,"Fonts lookup",0,err) end
            break
        end
        if existing(ctx,folder,font,name) then return name end
        check(i < 8,"Unable to save")
    end

    checkWritable(ctx,folder)
    stage(op,font)
    local function read(at,len)
        return ctx.files:read(op.parts[at // LIMIT + 1],at % LIMIT,len)
    end
    local blocks = verify(ctx,font,read)
    if not blocks then
        warn(ctx,"checksum mismatch")
        error("Download failed",0)
    end
    for i,digest in ipairs(blocks) do
        local offset = (i-1)*BLOCK
        local chunk = read(offset,math.min(BLOCK,font.bytes-offset))
        check(chunk and ctx.hash:sha256(chunk) == digest)
        append(ctx,folder,name,offset,chunk)
        op.created,op.written = name,offset+#chunk
        if i%4 == 0 then coroutine.yield() end
    end
    if not existing(ctx,folder,font,name) then storageError(ctx,"Fonts verification",font.bytes) end
    op.created = nil
    return name
end

-- Yield between card operations as well as network requests. Back cancels
-- the pending callback, and a late network response cannot reopen a screen.
function Download.install(ctx, font, done, progress)
    Download.cancel()
    local op = {ctx=ctx,parts={},progress=progress}
    active = op
    local worker = coroutine.create(function() return install(op,font) end)
    local function finish(name,reason)
        cleanup(op)
        done(name,reason)
    end
    local step
    local function send(request, retry)
        if active ~= op then return end
        if ctx.device and ctx.device.keep_awake then
            ctx.device:keep_awake(120000)
            op.awake = true
        end
        local handle,err = ctx.net:request(request,function(_,reply) step(reply) end)
        if not handle and err == "busy" and retry < 6 then
            handle,err = ctx:after(250,function() send(request,retry+1) end)
        end
        if not handle then
            warn(ctx,err or "request rejected")
            return finish(nil,err or "Download failed")
        end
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
