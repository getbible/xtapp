-- One data/index pair per translation keeps a whole Bible well under the
-- 512-file app limit. Append the index entry last. A cancelled download or
-- an interrupted append can leave unused bytes, never a partial chapter.
local decode = require("domain.bible_json")
local B = {}
local ROOT = "https://api.getbible.net/v3/"
local TEMP = "gb-v3-download.tmp"
local CATALOG = "gb-v3-catalog.json"
local MAX_RECORD = 262144
local current, pending

local function valid(tr)
    return type(tr) == "string" and #tr <= 64 and tr:match("^[a-z0-9_%-]+$")
end

local function read(files, name, start, size)
    if not size or size < 1 or size > MAX_RECORD then return nil end
    local parts = {}
    while size > 0 do
        local count = math.min(65536, size)
        local data = files:read(name, start, count)
        if not data or #data ~= count then return nil end
        parts[#parts + 1] = data
        start, size = start + count, size - count
    end
    return table.concat(parts)
end

local function index(ctx, tr)
    if current and current.tr == tr and current.files == ctx.files then return current end
    local base = "gb-v3-" .. tr
    local store = {tr = tr, files = ctx.files, data = base .. ".dat", index = base .. ".idx",
                   entries = {}, count = 0}
    local size, err = ctx.files:size(store.index)
    if not size and err and err ~= "not_found" then return nil, err end
    if size and size > 0 then
        local bytes = ctx.files:size(store.data)
        local raw = read(ctx.files, store.index, 0, size)
        if not raw or not bytes then return nil, "Cannot read Bible index" end
        for key, offset, length, hash in raw:gmatch("\n([bcv%d.]+) (%d+) (%d+) (%-?%d+)!") do
            local start, n = tonumber(offset), tonumber(length)
            if start <= bytes and n <= bytes - start and n <= MAX_RECORD then
                if key:sub(1, 1) == "v" and not store.entries[key] then
                    store.count = store.count + 1
                end
                store.entries[key] = {start, n, tonumber(hash)}
            end
        end
    end
    current = store
    return store
end

local function recordKey(book, chapter)
    if chapter then return "v" .. book .. "." .. chapter end
    return book and "c" .. book or "b"
end

local function checksum(ctx, bytes)
    return ctx.hash:crc32(bytes)
end

local function save(ctx, store, key, items)
    local bytes, err = ctx.json:encode(items)
    if not bytes then return nil, err end
    if not store then return ctx.files:write(CATALOG, bytes) end
    local offset, why = ctx.files:size(store.data)
    if not offset and why and why ~= "not_found" then return nil, why end
    offset = offset or 0
    local hash = checksum(ctx, bytes)
    local line = "\n" .. key .. " " .. offset .. " " .. #bytes .. " " .. hash .. "!"
    if (ctx.files:size(store.index) or 0) + #line > MAX_RECORD then
        return nil, "Bible index full"
    end
    local ok, failure = ctx.files:append(store.data, bytes)
    if not ok then return nil, failure end
    ok, failure = ctx.files:append(store.index, line)
    if not ok then return nil, failure end
    if key:sub(1, 1) == "v" and not store.entries[key] then store.count = store.count + 1 end
    store.entries[key] = {offset, #bytes, hash}
    return true
end

local function load(ctx, store, key)
    local bytes
    if store then
        local entry = store.entries[key]
        if not entry then return nil end
        bytes = read(ctx.files, store.data, entry[1], entry[2])
        if not bytes or checksum(ctx, bytes) ~= entry[3] then return nil end
    else
        bytes = read(ctx.files, CATALOG, 0, ctx.files:size(CATALOG))
    end
    if not bytes then return nil end
    local items = ctx.json:decode(bytes)
    if type(items) ~= "table" or (#items == 0 and key:sub(1, 1) ~= "c") then return nil end
    for _, item in ipairs(items) do
        if type(item) ~= "table" or not item.id then return nil end
        if not store and (not valid(item.id) or type(item.language) ~= "string"
            or type(item.name) ~= "string") then return nil end
    end
    return items
end

function B.cancel()
    local op = pending
    pending = nil
    if not op then return end
    if op.job then op.job:cancel() end
    if op.timer then op.timer:cancel() end
    if op.saved then op.files:remove(TEMP) end
end

-- Stream the larger endpoints into the same indexed chapter store as an
-- individual read. A cancelled import can safely resume at a book boundary.
local function import(ctx, store, bulk, size)
    local function put(k, rows)
        local ok, why = save(ctx, store, k, rows)
        if not ok then error("Save failed: " .. tostring(why), 0) end
    end
    local function chapter(id, ch, rows)
        local k = recordKey(id, ch)
        if not load(ctx, store, k) then put(k, rows) end
        bulk.progress(id, ch)
    end
    local function book(id, chapters)
        local k = recordKey(id)
        local cached = load(ctx, store, k)
        if cached and #cached == #chapters then
            local same = true
            for i, row in ipairs(cached) do
                if row.id ~= chapters[i].id then same = false; break end
            end
            if same then return end
        end
        put(k, chapters)
    end
    return decode.bulk(ctx, TEMP, size, store.tr, bulk.books, bulk.whole, chapter, book)
end

-- The host allows one request at a time. A saved 2xx reply with io_error
-- means a card write failed. Retrying the network cannot fix that condition.
local function transfer(ctx, path, probe, parse, callback)
    local op = {files = ctx.files}
    pending = op
    local function finish(items, err, fallback)
        if pending ~= op then return end
        pending = nil
        if op.saved then op.files:remove(TEMP) end
        callback(items, err, false, fallback)
    end
    local function later(wait, fn)
        local timer, err = ctx:after(wait, fn)
        if not timer then return finish(nil, err or "Timer unavailable") end
        op.timer = timer
    end
    local start
    local failures, busy = 0, 0
    local function receive(ctx, response)
        if pending ~= op then return end
        op.job, op.saved = nil, response.saved
        local status = response.status or 0
        if probe then
            -- The API can omit Content-Length on HEAD. Ask for just one byte
            -- and use the size of the complete uncompressed representation.
            local headers = response.headers or {}
            local range = headers["content-range"] or ""
            local bytes = tonumber(range:match("^bytes 0%-0/(%d+)$") or "")
            local encoding = headers["content-encoding"]
            if not response.ok or status ~= 206 or not bytes or bytes < 1 or bytes > 8388608
                or (encoding and encoding ~= "identity") then
                return finish(nil, "Use book downloads", true)
            end
            probe = false
            return later(1, start)
        end
        if not response.ok or status ~= 200 or not response.saved then
            local reason = response.err or ("HTTP " .. tostring(status))
            if response.ok and status >= 200 and status < 300 and reason == "io_error" then
                return finish(nil, "Save failed: io_error")
            end
            local transient = reason == "io_error" or reason == "timeout" or status == 429 or status >= 500
            if transient and failures < 2 and not ctx.lock then
                failures = failures + 1
                return later(750 * failures, start)
            end
            return finish(nil, reason, status == 404 or reason == "limit_exceeded" or transient)
        end
        local size, err = ctx.files:size(TEMP)
        if not size or size == 0 or response.bytes and response.bytes ~= size then
            return finish(nil, err or "Incomplete download")
        end
        local parser = coroutine.create(function() return parse(size) end)
        local function step(ctx)
            if pending ~= op then return end
            if ctx.budget and not ctx.lock then ctx.budget:extend() end
            local ok, items, warning = coroutine.resume(parser)
            if not ok then
                local message = tostring(items)
                return finish(nil, message, message == "Invalid Bible response" or message == "Record too large")
            end
            if coroutine.status(parser) ~= "dead" then return later(1, step) end
            finish(items, warning)
        end
        step(ctx)
    end
    start = function(ctx)
        if pending ~= op then return end
        local options = {url = ROOT .. path .. ".json", timeout_ms = 60000}
        if probe then
            options.headers = {Range="bytes=0-0", ["Accept-Encoding"]="identity"}
        else
            options.save = {to = "files", name = TEMP}
        end
        local job, err = ctx.net:request(options, receive)
        if pending ~= op then return end
        if job then op.job = job
        elseif err == "busy" and busy < 10 then
            busy = busy + 1
            later(300, start)
        else finish(nil, err or "Network unavailable", probe) end
    end
    start(ctx)
end

function B.bulk(ctx, tr, books, whole, callback, progress)
    B.cancel()
    if not valid(tr) or not books[1] or not books[1].id:match("^[1-9]%d*$") then
        return callback(nil, "Invalid Bible reference")
    end
    local store, issue = index(ctx, tr)
    if not store then return callback(nil, issue) end
    if not ctx.net then return callback(nil, "Unavailable offline") end
    local path = whole and tr or tr .. "/" .. books[1].id
    local bulk = {books=books, whole=whole, progress=progress}
    transfer(ctx, path, whole, function(size) return import(ctx, store, bulk, size) end, callback)
end

local function fetch(ctx, tr, book, chapter, offline, callback, refresh)
    B.cancel()
    if tr and not valid(tr) or book and not tostring(book):match("^[1-9]%d*$")
        or chapter and not tostring(chapter):match("^[1-9]%d*$") then
        return callback(nil, "Invalid Bible reference", false)
    end
    local store, issue
    if tr then
        store, issue = index(ctx, tr)
        if not store then return callback(nil, issue, false) end
    end
    local key = recordKey(book, chapter)
    if offline or not refresh then
        local items = load(ctx, store, key)
        if items then return callback(items, nil, true) end
    end
    if offline or not ctx.net then return callback(nil, "Unavailable offline", false) end

    local path = "translations"
    if tr then path = tr .. "/books" end
    if book then path = tr .. "/" .. book .. "/" .. (chapter or "chapters") end
    transfer(ctx, path, false, function(size)
        local items = decode.parse(ctx, TEMP, size, tr, book, chapter)
        local stored, why = save(ctx, store, key, items)
        if not stored then return items, "Save failed: " .. tostring(why) end
        return items
    end, callback)
end

function B.translations(ctx, offline, callback, refresh)
    return fetch(ctx, nil, nil, nil, offline, callback, refresh)
end

function B.books(ctx, tr, offline, callback)
    return fetch(ctx, tr, nil, nil, offline, callback)
end

function B.chapters(ctx, tr, book, offline, callback)
    return fetch(ctx, tr, tostring(book), nil, offline, callback)
end

function B.verses(ctx, tr, book, chapter, offline, callback)
    return fetch(ctx, tr, tostring(book), chapter, offline, callback)
end

function B.cached(ctx, tr, book, chapter)
    local store = valid(tr) and index(ctx, tr)
    return not not (store and store.entries[recordKey(book, chapter)])
end

function B.downloaded(ctx, tr)
    local store = valid(tr) and index(ctx, tr)
    return store and store.count or 0
end

-- Enumerate the card itself, even if an online search opened a chapter
-- directly, bypassing the book and chapter catalogues.
function B.saved(ctx, tr)
    local store = valid(tr) and index(ctx, tr)
    local rows, names = {}, {}
    if not store or store.count == 0 then return rows end
    for _, book in ipairs(load(ctx, store, "b") or {}) do names[book.id] = book.name end
    for key in pairs(store.entries) do
        local book, ch = key:match("^v(%d+)%.(%d+)$")
        if book then
            if not names[book] then
                local verses = load(ctx, store, key)
                names[book] = verses and verses[1].bookName or "#" .. book
            end
            rows[#rows + 1] = {book = book, ch = tonumber(ch), name = names[book]}
        end
    end
    table.sort(rows, function(a, b)
        if a.book == b.book then return a.ch < b.ch end
        return tonumber(a.book) < tonumber(b.book)
    end)
    return rows
end

function B.remove(ctx, tr)
    if not valid(tr) then return nil, "Invalid translation" end
    B.cancel()
    current = nil
    local ok, err = ctx.files:remove("gb-v3-" .. tr .. ".idx")
    if not ok then return nil, err end
    return ctx.files:remove("gb-v3-" .. tr .. ".dat")
end

return B
