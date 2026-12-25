-- The feed identifies a passage in English. Resolve the canonical book
-- number via KJV, then read both name and text from the chosen translation.
local Edition = require("domain.edition")
local D = {}
local FEED = "https://raw.githubusercontent.com/trueChristian/daily-scripture/refs/heads/master/README.json"
local INVALID = "Invalid daily Scripture reference."
local MISSING = "Daily Scripture is unavailable in this translation."
local OFFLINE = "Daily Scripture is unavailable offline."
local STALE = "Daily Scripture is out of date."
local NETWORK = "Daily Scripture download failed."
local active

local function cacheName(ctx, tr)
    if tr == "kjv" then return "daily-v1.json" end
    if not Edition.supported(tr) then return nil end
    -- Private filenames are limited to 64 bytes. Keep long IDs in a
    -- distinct namespace and always check the stored translation on read.
    if #tr > 50 then return "daily-v1." .. ctx.hash:crc32(tr) .. ".json" end
    return "daily-v1-" .. tr .. ".json"
end

local function today(ctx)
    local now = ctx.clock:now()
    if now.valid == false or not now.year or not now.month or not now.day then return nil end
    return now.year * 10000 + now.month * 100 + now.day
end

local months = {jan=1, feb=2, mar=3, apr=4, may=5, jun=6, jul=7, aug=8, sep=9, oct=10, nov=11, dec=12}
local function feedDate(s)
    if type(s) ~= "string" then return nil end
    local year, month, day = s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)")
    if not year then
        day, month, year = s:match("(%d%d?)[%- ](%a+)[%-, ]+(%d%d%d%d)")
        month = month and months[month:sub(1, 3):lower()]
    end
    if year and month then return tonumber(year) * 10000 + tonumber(month) * 100 + tonumber(day) end
end

local function positive(n)
    if type(n) == "string" and n:match("^%d+$") then n = tonumber(n) end
    if math.type(n) == "integer" and n > 0 then return n end
end

-- Merge the range in the link, the displayed reference and all feed rows.
-- A multi-chapter reference is limited to its opening chapter, like getBible.
function D.parse(ctx, feed)
    if type(feed) ~= "table" then return nil, INVALID end
    local date = feedDate(feed.date)
    if not date then return nil, INVALID end
    if date ~= today(ctx) then return nil, STALE end
    local link = feed.getbible or feed.url or feed.link
    local label = feed.name or feed.reference
    local slug, number, part, name, ch, range
    if type(link) == "string" then
        slug, number, part = link:match("^https?://[^/]+/[^/]+/([^/]+)/(%d+)/?([^/?#]*)")
        if slug then slug = slug:gsub("%%20", " ") end
    end
    if type(label) == "string" then name, ch, range = label:match("^(.-)%s+(%d+)%s*:%s*(.+)$") end
    name, ch = feed.book or slug or name, positive(feed.chapter or number or ch)
    if type(name) ~= "string" or #name > 96 or not ch then return nil, INVALID end
    local ids, seen, bad = {}, {}, false
    local function selectVerses(value)
        if type(value) == "table" then
            for _, item in ipairs(value) do selectVerses(item) end
            return
        end
        if type(value) ~= "string" and math.type(value) ~= "integer" then return end
        local list = tostring(value):gsub("–", "-"):gsub("—", "-"):gsub("%s*([%-:])%s*", "%1")
        local chapter = ch
        for entry in list:gmatch("[^,;%s]+") do
            local prefix, rest = entry:match("^(%d+):(.+)$")
            if prefix then chapter = positive(prefix) end
            local token = rest or entry
            if chapter == ch then
                local a, b = token:match("^(%d+)%-(%d+)$")
                local first, last = positive(a or token), positive(b or token)
                if a and (not first or not last or last < first or last - first > 1000) then
                    bad = true
                    return
                end
                if first and last then
                    if last > 2048 then bad = true; return end
                    for id = first, last do
                        if not seen[id] then ids[#ids + 1], seen[id] = id, true end
                    end
                end
            end
        end
    end
    selectVerses(feed.verse)
    selectVerses(feed.verses)
    selectVerses(part)
    selectVerses(range)
    if type(feed.scripture) == "table" then
        for _, row in ipairs(feed.scripture) do
            if type(row) == "table" and positive(row.chapter or row.chapter_nr or ch) == ch then
                selectVerses(row.nr)
            end
        end
    end
    if bad or #ids == 0 then return nil, INVALID end
    table.sort(ids)
    return {name = name, ch = ch, ids = ids, date = date}
end

local function ranges(ids)
    local chunks, i = {}, 1
    while i <= #ids do
        local first = ids[i]
        while ids[i+1] == ids[i] + 1 do i = i + 1 end
        chunks[#chunks+1] = first == ids[i] and tostring(first) or first .. "-" .. ids[i]
        i = i + 1
    end
    return table.concat(chunks, ",")
end

-- Refuse incomplete selections. A valid first verse is insufficient.
local function resolve(record)
    if type(record) ~= "table" or not positive(record.book) or not positive(record.ch)
        or not positive(record.date) or type(record.name) ~= "string"
        or type(record.verses) ~= "table" or type(record.ids) ~= "table"
        or #record.ids == 0 or #record.ids > #record.verses then return nil end
    local texts, selected = {}, {}
    for _, row in ipairs(record.verses) do
        if type(row) ~= "table" or not positive(row.id) or type(row.text) ~= "string" then return nil end
        texts[row.id] = row.text
    end
    for i, id in ipairs(record.ids) do
        if math.type(id) ~= "integer" or not texts[id] or (i > 1 and id <= record.ids[i-1]) then return nil end
        selected[i] = texts[id]
    end
    local prefix = record.name .. " " .. record.ch .. ":"
    record.v, record.date = record.ids[1], tonumber(record.date)
    record.reference, record.firstReference = prefix .. ranges(record.ids), prefix .. record.v
    record.text, record.firstText = table.concat(selected, " "), selected[1]
    return record
end

-- Lock-screen sessions must never make a request just to read this file.
-- Return the original date so yesterday's reading can be labelled accurately.
function D.saved(ctx, tr)
    tr = tr or "kjv"
    local path = cacheName(ctx, tr)
    local raw = path and ctx.storage:read(path)
    local record = raw and ctx.json:decode(raw)
    if type(record) ~= "table" then return nil end
    -- Versions that did not store a translation only wrote KJV.
    if record.tr == nil then record.tr = "kjv" end
    if record.tr == tr then return resolve(record) end
end

local aliases = {psalm="psalms", revelation="revelationofjohn", songofsongs="songofsolomon"}
local function slug(name)
    local key = name:lower():gsub("[^a-z0-9]", "")
    return aliases[key] or key
end

function D.cancel()
    local op = active
    active = nil
    if not op then return end
    if op.handle then op.handle:cancel() end
    if op.bible then op.bible.cancel() end
end

function D.fetch(ctx, offline, callback, tr, allowKjvFallback)
    D.cancel()
    tr = tr or "kjv"
    if not Edition.supported(tr) then return callback(nil, MISSING) end
    local date = today(ctx)
    if not date then return callback(nil, "Set the device date and time.") end
    local saved = D.saved(ctx, tr)
    if saved and saved.date == date then return callback(saved) end
    offline = offline or not ctx.net
    local source = tr ~= "kjv" and D.saved(ctx, "kjv")
    local known = source and source.date == date
    if not known and offline then return callback(nil, OFFLINE) end

    local op = {bible = require("domain.bible")}
    active = op
    local fallback
    local function finish(result, err)
        if active ~= op then return end
        if not result and fallback and err ~= STALE then
            local retry = fallback
            fallback = nil
            return retry()
        end
        active = nil
        callback(result, err)
    end
    local function readChapter(record, edition)
        local function save(verses)
            if active ~= op then return end
            if today(ctx) ~= record.date then return finish(nil, STALE) end
            -- Store the date as digits even with single-precision JSON encoders.
            record.tr, record.date, record.verses = edition, tostring(record.date), verses
            local bytes = ctx.json:encode(record)
            local result = resolve(record)
            if not result then return finish(nil, MISSING) end
            if not bytes or not ctx.storage:write(cacheName(ctx,edition), bytes) then
                return finish(result, "Could not save daily Scripture.")
            end
            finish(result)
        end
        op.bible.verses(ctx, edition, record.book, record.ch, offline, function(verses)
            if active ~= op then return end
            if not verses then return finish(nil, offline and OFFLINE or NETWORK) end
            -- Lock callbacks get one second. Keep the private cache write
            -- separate from the preceding chapter and index card writes.
            if offline or not ctx.lock or not ctx.lock.net then return save(verses) end
            op.handle = ctx:after(1, function() save(verses) end)
            if not op.handle then finish(nil, NETWORK) end
        end)
    end
    local function translate(record)
        -- Only the automatic opening may fall back to KJV. Keep the
        -- original coordinates so a missing passage needs no second feed
        -- request and cannot put English text in the translated cache.
        if allowKjvFallback then
            local original = {book=record.book, name=record.name, ch=record.ch,
                ids=record.ids, date=record.date}
            fallback = function()
                if known then return finish(source) end
                readChapter(original, "kjv")
            end
        end
        op.bible.books(ctx, tr, offline, function(books)
            if active ~= op then return end
            if not books then return finish(nil, offline and OFFLINE or NETWORK) end
            for _, item in ipairs(books) do
                if item.id == record.book then
                    record.name = item.name
                    return readChapter(record, tr)
                end
            end
            finish(nil, MISSING)
        end)
    end
    -- Reuse only the coordinates of today's KJV passage. A downloaded
    -- translation can be opened offline without contacting the feed again.
    if known then
        return translate({book=tostring(source.book), ch=source.ch, ids=source.ids, date=date})
    end
    local function receive(_, response)
        if active ~= op then return end
        op.handle = nil
        if not response.ok or response.status ~= 200 or response.err or type(response.body) ~= "string"
            or #response.body > 32768 then return finish(nil, NETWORK) end
        local record, why = D.parse(ctx, ctx.json:decode(response.body))
        if not record then return finish(nil, why) end
        op.bible.books(ctx, "kjv", false, function(books)
            if active ~= op then return end
            if not books then return finish(nil, NETWORK) end
            local wanted = slug(record.name)
            for _, item in ipairs(books) do
                if slug(item.name) == wanted then
                    record.book, record.name = item.id, item.name
                    if tr == "kjv" then return readChapter(record, tr) end
                    return translate(record)
                end
            end
            finish(nil, MISSING)
        end)
    end

    local attempts = 0
    local function start()
        if active ~= op then return end
        local handle, err = ctx.net:request({url=FEED, timeout_ms=ctx.lock and 12000 or 30000}, receive)
        if active ~= op then return end
        if err == "busy" and attempts < 10 then
            attempts = attempts + 1
            handle = ctx:after(300, start)
        end
        if not handle then return finish(nil, NETWORK) end
        op.handle = handle
    end
    start()
end

return D
