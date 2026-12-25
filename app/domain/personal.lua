-- A bookmark and a note share a verse identity, but can be removed independently.
-- Keep the previous collection in memory until the atomic private write succeeds.
local P = {}
local FILE = "personal-v1.json"
local records, readError

function P.load(ctx)
    local raw, err = ctx.storage:read(FILE)
    records, readError = {}, nil
    if not raw and err == "not_found" then return end
    local entries = raw and ctx.json:decode(raw)
    if type(entries) ~= "table" or #entries > 300 then
        readError = "Cannot read saved verses. Existing data has been left in place."
        return
    end
    for _, item in ipairs(entries) do
        if type(item) ~= "table" or type(item.tr) ~= "string" or type(item.book) ~= "string"
            or type(item.name) ~= "string" or type(item.ch) ~= "number" or type(item.v) ~= "number"
            or (item.note and type(item.note) ~= "string") then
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
    local chapter = {}
    for _, item in ipairs(records) do
        if item.tr == reader.tr and item.book == reader.book and item.ch == reader.ch then
            chapter[item.v] = item
        end
    end
    for _, v in ipairs(reader.verses) do
        local item = chapter[v.id]
        v.marked, v.note = item and item.marked, item and item.note ~= nil
    end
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
    if #fresh > 300 then return nil, "300 saved verses. Remove one before adding another." end
    local bytes, err = ctx.json:encode(fresh)
    if not bytes then return nil, err end
    local ok, why = ctx.storage:write(FILE, bytes)
    if not ok then return nil, "Changes were not saved. Check storage. " .. tostring(why) end
    records = fresh
    return true
end

return P
