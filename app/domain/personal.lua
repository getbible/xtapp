-- Notes retain the edition they were written against. Older stars share a
-- book, chapter and verse across editions, just like today's topic entries.
-- Keep the previous collection in memory until the atomic private write succeeds.
local P = {}
local FILE = "personal-v1.json"
local records, readError

local function positive(n)
    return math.type(n) == "integer" and n > 0
end

function P.load(ctx)
    local raw, err = ctx.storage:read(FILE)
    records, readError = {}, nil
    if not raw and err == "not_found" then return end
    local entries = raw and ctx.json:decode(raw)
    if type(entries) ~= "table" or #entries > 300 then
        readError = "Cannot read saved verses. Existing data has been left in place."
        return
    end
    for i, item in pairs(entries) do
        if not positive(i) or i > #entries or type(item) ~= "table" or type(item.tr) ~= "string"
            or type(item.book) ~= "string" or not item.book:match("^[1-9]%d*$") or not positive(tonumber(item.book))
            or type(item.name) ~= "string" or not positive(item.ch) or not positive(item.v)
            or (item.note ~= nil and type(item.note) ~= "string") then
            readError = "Invalid saved verse. Existing data has been left in place."
            return
        end
    end
    records = entries
end

function P.list()
    return records, readError
end

function P.find(ref)
    for i, record in ipairs(records) do
        if record.tr == ref.tr and record.book == ref.book and record.ch == ref.ch and record.v == ref.v then
            return record, i
        end
    end
end

function P.decorate(reader)
    local notes, stars = {}, {}
    for _, item in ipairs(records) do
        if item.book == reader.book and item.ch == reader.ch then
            if item.marked then stars[item.v] = true end
            if item.tr == reader.tr then notes[item.v] = item.note end
        end
    end
    for _, v in ipairs(reader.verses) do
        if v.note ~= notes[v.id] then reader._flow = nil end
        v.marked, v.note = stars[v.id], notes[v.id]
    end
end

local function commit(ctx, fresh)
    if #fresh > 300 then return nil, "300 saved verses. Remove one before adding another." end
    local bytes, err = ctx.json:encode(fresh)
    if not bytes then return nil, err end
    local ok, why = ctx.storage:write(FILE, bytes)
    if not ok then return nil, "Changes were not saved. Check storage. " .. tostring(why) end
    records = fresh
    return true
end

-- One old verse may be starred in several translations. Remove the shared
-- star in a single atomic write and retain all the original-language notes.
function P.unmark(ctx, ref)
    if readError then return nil, readError end
    local fresh = {}
    for _, item in ipairs(records) do
        if item.marked and item.book == ref.book and item.ch == ref.ch and item.v == ref.v then
            if item.note then
                fresh[#fresh+1] = {tr=item.tr,book=item.book,name=item.name,ch=item.ch,v=item.v,
                    marked=false,note=item.note}
            end
        else
            fresh[#fresh+1] = item
        end
    end
    return commit(ctx,fresh)
end

function P.save(ctx, ref, marked, note)
    if readError then return nil, readError end
    local _, index = P.find(ref)
    local fresh = {}
    if marked or note then
        fresh[1] = {tr=ref.tr, book=ref.book, name=ref.name, ch=ref.ch, v=ref.v,
                    marked=marked or false, note=note}
    end
    for i, item in ipairs(records) do
        if i ~= index then fresh[#fresh + 1] = item end
    end
    return commit(ctx,fresh)
end

return P
