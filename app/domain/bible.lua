-- One data/index pair per translation keeps a whole Bible well under the
-- 512-file app limit. Append the index entry last. A cancelled download or
-- an interrupted append can leave unused bytes, never a partial chapter.
local Api = require("domain.api")
local decode = require("domain.bible_json")
local connected = require("domain.connection")
local catalogue = require("domain.catalogue")
local Edition = require("domain.edition")
local B = {}
local ROOT = "https://api.getbible.net/v2/"
local TEMP = "gb-v2-download.tmp"
local CATALOG = "gb-v2-catalog.json"
local MAX_RECORD = 262144
local current, pending, editions

local function now(ctx)
    local clock = ctx.clock and ctx.clock:now()
    if clock and clock.valid then return clock.epoch_sec end
end

local function remember(ctx, rows, checked)
    editions = {files=ctx.files, rows=rows, checked=tonumber(checked), sha={}}
    for _, row in ipairs(rows or {}) do editions.sha[row.id] = row.sha end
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

-- A v3 preview index is a read-only fallback for offline access. Keep it
-- separate so no v2 writes or download counts ever use the old namespace.
local function index(ctx, tr, legacy)
    local base = (legacy and "gb-v3-" or "gb-v2-") .. tr
    if current and current.index == base .. ".idx" and current.files == ctx.files then return current end
    local store = {tr = tr, files = ctx.files, data = base .. ".dat", index = base .. ".idx",
                   entries = {}, count = 0}
    local size, err = ctx.files:size(store.index)
    if not size and err and err ~= "not_found" then return nil, err end
    if size and size > 0 then
        local bytes = ctx.files:size(store.data)
        local raw = read(ctx.files, store.index, 0, size)
        if not raw or not bytes then return nil, "Cannot read Bible index" end
        -- A revision marker applies only to complete records following it.
        -- Store the 40 hex digits once per revision, not once per chapter.
        for line in raw:gmatch("\n([^\n!]+)!") do
            local marker = line:match("^@(%x*)$")
            if marker then store.revision = marker ~= "" and marker or nil end
            local key, offset, length, hash = line:match("^([bcv%d.]+) (%d+) (%d+) (%-?%d+)$")
            local start, n = tonumber(offset), tonumber(length)
            if key and start <= bytes and n <= bytes - start and n <= MAX_RECORD then
                if key:sub(1, 1) == "v" and not store.entries[key] then
                    store.count = store.count + 1
                end
                store.entries[key] = {start, n, tonumber(hash), store.revision}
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

local function load(ctx, store, key, legacy)
    local bytes
    if store then
        local entry = store.entries[key]
        if not entry then return nil end
        bytes = read(ctx.files, store.data, entry[1], entry[2])
        if not bytes or checksum(ctx, bytes) ~= entry[3] then return nil end
    else
        local file = legacy and "gb-v3-catalog.json" or CATALOG
        bytes = read(ctx.files, file, 0, ctx.files:size(file))
    end
    if not bytes then return nil end
    local items, checked = ctx.json:decode(bytes), nil
    if not store and type(items) == "table" and items.rows then
        checked, items = items.checked, items.rows
    end
    if type(items) ~= "table" or (#items == 0 and key:sub(1, 1) ~= "c") then return nil end
    local kept = 0
    for _, item in ipairs(items) do
        if type(item) ~= "table" or not item.id then return nil end
        if not store then
            if not Edition.valid(item.id) or type(item.language) ~= "string"
                or type(item.name) ~= "string" or (item.sha and
                (type(item.sha) ~= "string" or not item.sha:match("^%x+$"))) then return nil end
            -- Compact legacy catalogues in memory without rewriting the card.
            if Edition.supported(item.id, item.direction) then
                item.license = nil
                kept = kept + 1
                items[kept] = item
            end
        end
    end
    if not store then
        if kept == 0 then return nil end
        for i = #items, kept + 1, -1 do items[i] = nil end
    end
    return items, checked
end

-- Keep the book hashes and at most one chapter list in memory. Bulk v2
-- payloads omit chapter hashes, so their revision is the enclosing book.
local function hashes(ctx, store, key)
    local cached = key == "b" and store.books or store.chapters
    if cached and cached.key == key then return cached end
    local result = {key=key}
    for _, row in ipairs(load(ctx, store, key) or {}) do
        if row.sha then result[tostring(row.id)], result.known = row.sha, true end
    end
    if key == "b" then store.books = result else store.chapters = result end
    return result
end

local function revision(ctx, store, key)
    local edition = editions and editions.files == store.files and editions.sha[store.tr]
    if key == "b" then return edition end
    local book, ch = key:match("^v(%d+)%.(%d+)$")
    if book then
        local sha = hashes(ctx, store, "c" .. book)[ch]
        if sha then return sha end
    end
    return hashes(ctx, store, "b")[book or key:sub(2)] or edition
end

local function stale(ctx, store, key)
    local entry = store.entries[key]
    if not entry then return false end
    local sha = revision(ctx, store, key)
    return sha and entry[4] ~= sha
end

local function save(ctx, store, key, items)
    local checked = not store and tostring(now(ctx) or 0)
    local bytes, err = ctx.json:encode(store and items or {rows=items, checked=checked})
    if not bytes then return nil, err end
    if not store then
        local ok, why = ctx.files:write(CATALOG, bytes)
        if ok then remember(ctx, items, checked) end
        return ok, why
    end
    local offset, why = ctx.files:size(store.data)
    if not offset and why and why ~= "not_found" then return nil, why end
    offset = offset or 0
    local hash, sha = checksum(ctx, bytes), revision(ctx, store, key)
    local old = store.entries[key]
    local reuse = old and old[2] == #bytes and old[3] == hash
        and read(ctx.files, store.data, old[1], old[2]) == bytes
    if reuse then offset = old[1] end
    local line = "\n" .. key .. " " .. offset .. " " .. #bytes .. " " .. hash .. "!"
    if sha ~= store.revision then line = "\n@" .. (sha or "") .. "!" .. line end
    if (ctx.files:size(store.index) or 0) + #line > MAX_RECORD then
        return nil, "Bible index full"
    end
    if not reuse then
        local ok, failure = ctx.files:append(store.data, bytes)
        if not ok then return nil, failure end
    end
    local ok, failure = ctx.files:append(store.index, line)
    if not ok then return nil, failure end
    if key:sub(1, 1) == "v" and not store.entries[key] then store.count = store.count + 1 end
    store.entries[key] = {offset, #bytes, hash, sha}
    store.revision = sha
    if key == "b" then store.books = nil end
    if key:sub(1, 1) == "c" then store.chapters = nil end
    return true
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
        if stale(ctx, store, k) or not load(ctx, store, k) then put(k, rows) end
        bulk.progress(id, ch)
    end
    local function book(id, chapters)
        local k = recordKey(id)
        local cached = load(ctx, store, k)
        if cached and not stale(ctx, store, k) and #cached == #chapters then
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
local function transfer(ctx, path, range, parse, callback, revalidate)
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
        if range == catalogue.range then return finish(parse(response)) end
        if range then
            -- The API can omit Content-Length on HEAD. Ask for just one byte
            -- and use the size of the complete uncompressed representation.
            local headers = response.headers or {}
            local contentRange = headers["content-range"] or ""
            local bytes = tonumber(contentRange:match("^bytes 0%-0/(%d+)$") or "")
            local encoding = headers["content-encoding"]
            if not response.ok or status ~= 206 or not bytes or bytes < 1 or bytes > 8388608
                or (encoding and encoding ~= "identity") then
                return finish(nil, "Use book downloads", true)
            end
            range = nil
            return later(1, start)
        end
        if not response.ok or status ~= 200 or not response.saved then
            local reason = response.err or ("HTTP " .. tostring(status))
            if response.ok and status >= 200 and status < 300 and reason == "io_error" then
                return finish(nil, "Save failed: io_error")
            end
            local transient = reason == "io_error" or reason == "timeout" or status == 429 or status >= 500
            if transient and failures < 2 and not ctx.lock and not revalidate then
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
        local options = {url = ROOT .. path, timeout_ms = revalidate and 8000 or 60000}
        if revalidate then options.headers = {["Cache-Control"]="no-cache"} end
        if range then
            options.headers = {Range=range, ["Accept-Encoding"]="identity"}
        else
            options.save = {to = "files", name = TEMP}
        end
        local job, err = Api.request(ctx, options, receive)
        if pending ~= op then return end
        if job then op.job = job
        elseif err == "busy" and busy < 10 then
            busy = busy + 1
            later(300, start)
        else finish(nil, err or "Network unavailable", range ~= nil) end
    end
    start(ctx)
end

function B.bulk(ctx, tr, books, whole, callback, progress, revalidate)
    B.cancel()
    if not Edition.supported(tr) or not books[1] or not books[1].id:match("^[1-9]%d*$") then
        return callback(nil, "Invalid Bible reference")
    end
    local store, issue = index(ctx, tr)
    if not store then return callback(nil, issue) end
    if not ctx.net then return callback(nil, "Unavailable offline") end
    local path = whole and tr or tr .. "/" .. books[1].id
    local bulk = {books=books, whole=whole, progress=progress}
    transfer(ctx, path .. ".json", whole and "bytes=0-0" or nil,
        function(size) return import(ctx, store, bulk, size) end, callback, revalidate)
end

local function fetch(ctx, tr, book, chapter, offline, callback, refresh)
    B.cancel()
    if tr and not Edition.supported(tr) or book and not tostring(book):match("^[1-9]%d*$")
        or chapter and not tostring(chapter):match("^[1-9]%d*$") then
        return callback(nil, "Invalid Bible reference", false)
    end
    if not editions or editions.files ~= ctx.files then
        remember(ctx, load(ctx, nil, "b"))
    end
    -- Only check an existing v2 catalogue on foreground use. A failed check
    -- leaves its successful timestamp intact and backs off for this session.
    local online = not offline and not ctx.lock and connected(ctx)
    local time = online and not refresh and now(ctx)
    if time and editions.rows and time - (editions.checked or 0) >= 7 * 86400
        and (not editions.failed or time - editions.failed >= 3600) then
        return fetch(ctx, nil, nil, nil, false, function(rows, err)
            if not rows or err then editions.failed = time end
            if not tr then return callback(editions.rows, nil, editions.failed ~= nil) end
            fetch(ctx, tr, book, chapter, false, callback)
        end, true)
    end
    local store, issue
    if tr then
        store, issue = index(ctx, tr)
        if not store then return callback(nil, issue, false) end
    end
    local key = recordKey(book, chapter)
    -- Refresh a saved parent first. A failed parent lookup returns the
    -- existing data without claiming that the child is up to date.
    if online and book and not refresh then
        local parent
        if stale(ctx, store, "b") then parent = "b"
        elseif chapter and stale(ctx, store, "c" .. book) and hashes(ctx,store,"c"..book).known then
            parent = "c" .. book
        end
        if parent then
            return fetch(ctx, tr, parent ~= "b" and book or nil, nil, false, function(rows, err)
                if not rows or err or stale(ctx, store, parent) then
                    local saved = load(ctx, store, key)
                    if saved then return callback(saved, nil, true) end
                    return callback(nil, err or "Download failed", false)
                end
                fetch(ctx, tr, book, chapter, false, callback)
            end)
        end
    end
    local previous
    if offline or not refresh then
        local items = not store and editions.rows or nil
        if store then items = load(ctx, store, key) end
        if not items and not online and not ctx.lock then
            if not tr then
                items = load(ctx, nil, key, true)
            elseif ctx.files:exists("gb-v3-" .. tr .. ".idx") then
                local previous = index(ctx, tr, true)
                if previous then items = load(ctx, previous, key) end
            end
        end
        if items then
            if not online or not store or not stale(ctx, store, key) then
                return callback(items, nil, true)
            end
            previous = items
        end
    end
    if offline or not ctx.net then return callback(nil, "Unavailable offline", false) end

    -- A downloaded book has no chapter hash list. Replace that book in
    -- one request and reuse identical chapter bytes in the card file.
    if previous and book and stale(ctx, store, "c"..book) and not hashes(ctx,store,"c"..book).known
        and hashes(ctx,store,"b")[book] then
        local name
        for _, row in ipairs(load(ctx, store, "b") or {}) do
            if row.id == book then name = row.name; break end
        end
        if name then
            return B.bulk(ctx, tr, {{id=book, name=name}}, false, function(count)
                local saved = count and load(ctx, store, key)
                callback(saved or previous, nil, true)
            end, function() end, true)
        end
    end

    local path = "translations.txt"
    if tr then path = tr .. "/books.json" end
    if book then path = tr .. "/" .. book .. "/" .. (chapter or "chapters") .. ".json" end
    transfer(ctx, path, nil, function(size)
        local items
        if tr then items = decode.parse(ctx, TEMP, size, tr, book, chapter)
        else items = catalogue.parse(read(ctx.files, TEMP, 0, size)) end
        local stored, why = save(ctx, store, key, items)
        if not stored then return items, "Save failed: " .. tostring(why) end
        return items
    end, function(items, err)
        if previous and (not items or err) then return callback(previous, nil, true) end
        callback(items, err, false)
    end, refresh or previous ~= nil)
end

function B.translations(ctx, offline, callback, refresh)
    return fetch(ctx, nil, nil, nil, offline, callback, refresh)
end

local function noticeFile(id)
    return "gb-v2-notice-" .. id .. ".json"
end

function B.notice(ctx, t, offline, callback)
    B.cancel()
    if type(t) ~= "table" or not Edition.supported(t.id) or (t.sha and type(t.sha) ~= "string") then
        return callback(nil, "Invalid translation", false)
    end
    local file = noticeFile(t.id)
    local bytes = read(ctx.files, file, 0, ctx.files:size(file))
    local saved = bytes and ctx.json:decode(bytes)
    local previous = type(saved) == "table" and saved.id == t.id and saved.row
    if type(previous) ~= "table" or (type(previous.license) ~= "string"
        and type(previous.about) ~= "string") then previous = nil end
    if previous and (not t.sha or saved.sha == t.sha) then return callback(previous, nil, true) end
    -- A new catalogue revision does not invalidate the notice accompanying
    -- text already on the reader. Mark a previous copy for display as saved.
    local function fallback(err)
        if previous then return callback(previous, nil, true, true) end
        callback(nil, err, false)
    end
    if offline or not connected(ctx) then return fallback("Unavailable offline") end
    local function complete(row, err)
        if not row then return fallback(err) end
        local packed, why = ctx.json:encode({id=t.id, sha=t.sha, row=row})
        local ok
        if packed then ok, why = ctx.files:write(file, packed) end
        if not ok then err = "Save failed: " .. tostring(why) end
        callback(row, err, false)
    end
    transfer(ctx, t.id .. ".json", catalogue.range, function(response)
        if not response.ok then return nil, response.err or "Download failed" end
        return catalogue.tail(ctx, response)
    end, function(row, err)
        if row or err then return complete(row, err) end
        if not connected(ctx) then return fallback("Unavailable offline") end
        transfer(ctx, "translations.json", nil, function(size)
            return catalogue.find(ctx, TEMP, size, t.id)
        end, complete, true)
    end, true)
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

function B.cached(ctx, tr, book, chapter, requireCurrent)
    local store = Edition.supported(tr) and index(ctx, tr)
    local key = recordKey(book, chapter)
    return not not (store and store.entries[key] and (not requireCurrent or not stale(ctx, store, key)))
end

-- The picker may also open read-only preview data. Check both indexes
-- once per grid, keeping legacy entries out of v2 download counts.
function B.available(ctx, tr, book, rows)
    local found = {}
    if not Edition.supported(tr) then return found end
    local store = index(ctx,tr)
    local legacy
    if (ctx.state.offline or not connected(ctx)) and ctx.files:exists("gb-v3-" .. tr .. ".idx") then
        legacy = index(ctx,tr,true)
    end
    for _,row in ipairs(rows) do
        local key = recordKey(book,row.id)
        if (store and store.entries[key]) or (legacy and legacy.entries[key])
            or (tr == "kjv" and book == "43" and row.id == 3) then
            found[row.id] = true
        end
    end
    return found
end

function B.downloaded(ctx, tr)
    local store = Edition.supported(tr) and index(ctx, tr)
    return store and store.count or 0
end

-- Enumerate the card itself, even if an online search opened a chapter
-- directly, bypassing the book and chapter catalogues.
function B.saved(ctx, tr)
    local store = Edition.supported(tr) and index(ctx, tr)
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
    if not Edition.valid(tr) then return nil, "Invalid translation" end
    B.cancel()
    current = nil
    local file = noticeFile(tr)
    if ctx.files:exists(file) then
        local ok, err = ctx.files:remove(file)
        if not ok then return nil, err end
    end
    local base = "gb-v2-" .. tr
    local ok, err = ctx.files:remove(base .. ".idx")
    if not ok then return nil, err end
    return ctx.files:remove(base .. ".dat")
end

return B
