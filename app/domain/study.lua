-- getBible Dictionaries v1 and Commentaries v1. Only one study operation is
-- active at a time. Public indexes live on the card, recent answers in private
-- storage. No passage, query or annotation is sent when offline is selected.
local json = require("domain.bible_json")
local Study = {}
local DICTIONARIES = "https://dictionaries.getbible.net/v1/"
local COMMENTARIES = "https://commentaries.getbible.net/v1/"
local TEMP = "getbible-study-response.json"
local CACHE = "study-v1-"
local SLOTS = 96
local MAX_TEXT = 98304
local active

function Study.cancel()
    local op = active
    active = nil
    if op and op.job then op.job:cancel() end
    if op and op.temporary then op.ctx.files:remove(TEMP) end
end

local function begin(ctx, offline, cb)
    Study.cancel()
    local op = {ctx = ctx, offline = offline, cb = cb}
    active = op
    return op
end

local function finish(op, result, err, cached)
    if op ~= active then return end
    active = nil
    if op.temporary then op.ctx.files:remove(TEMP) end
    op.cb(result, err, cached or false)
end

local function later(op, delay, run)
    local timer, err = op.ctx:after(delay, function()
        if op ~= active then return end
        op.job = nil
        run()
    end)
    if not timer then return finish(op, nil, "Could not continue study: " .. tostring(err)) end
    op.job = timer
end

local function request(op, url, name, receive, retry)
    local ctx = op.ctx
    if op.offline or not ctx.net then return finish(op, nil, "Not available offline.") end
    local opts = {url = url, timeout_ms = 60000}
    if name then opts.save = {to = "files", name = name} end
    local job, err = ctx.net:request(opts, function(_, response)
        if op ~= active then return end
        op.job = nil
        if response.status == 404 then return finish(op, nil, "No entry for this reference.") end
        if not response.ok or response.status ~= 200 or response.err or (name and not response.saved) then
            return finish(op, nil, "Study download failed: " .. tostring(response.err or response.status))
        end
        if name == TEMP then op.temporary = true end
        receive(response.body)
    end)
    if not job then
        -- The previous cancelled transfer may still occupy the device's only network slot.
        if err == "busy" and (retry or 0) < 8 then
            return later(op, 300, function() request(op, url, name, receive, (retry or 0) + 1) end)
        end
        return finish(op, nil, "Could not download study material: " .. tostring(err))
    end
    op.job = job
end

local function decode(ctx, text)
    if not text then return end
    local ok, doc = pcall(ctx.json.decode, ctx.json, text)
    if ok and type(doc) == "table" then return doc end
end

local function moduleId(id)
    return type(id) == "string" and #id <= 64 and id:match("^[a-z0-9_-]+$")
end

local function catalogue(ctx, kind, root, offline, cb)
    local op = begin(ctx, offline, cb)
    local name = CACHE .. kind
    local function parse(body)
        local doc = decode(ctx, body)
        if not doc or doc.schema ~= "getbible-" .. kind .. "-catalog-v1"
            or type(doc[kind]) ~= "table" or #doc[kind] ~= doc.module_count then return end
        local out = {}
        for _, row in ipairs(doc[kind]) do
            if type(row) == "table" and moduleId(row.id) and type(row.name) == "string"
                and type(row.language) == "string" and row.entry_count ~= 0 then
                out[#out + 1] = {
                    id = row.id, name = row.name, language = row.language,
                    strong_prefix = type(row.strong_prefix) == "string" and row.strong_prefix or nil,
                    license = type(row.license) == "string" and row.license or nil,
                }
            end
        end
        if #out > 0 then return out end
    end
    local stored = parse(ctx.storage:read(name))
    if stored then return finish(op, stored, nil, true) end
    request(op, root .. kind .. ".json", nil, function(body)
        local items = parse(body)
        if not items then return finish(op, nil, "Invalid " .. kind .. " catalogue.") end
        local saved = ctx.storage:write(name, body)
        local warning
        if not saved then warning = "Cannot save this catalogue for offline use." end
        finish(op, items, warning)
    end)
end

function Study.dictionaries(ctx, offline, cb)
    catalogue(ctx, "dictionaries", DICTIONARIES, offline, cb)
end

function Study.commentaries(ctx, offline, cb)
    catalogue(ctx, "commentaries", COMMENTARIES, offline, cb)
end

-- A bounded ring. Check the full key inside the slot too, as power may have
-- been lost between replacing that file and committing the updated index.
local function lookupCache(op, key)
    local storage = op.ctx.storage
    local index = decode(op.ctx, storage:read(CACHE .. "index")) or {}
    if type(index.keys) ~= "table" or #index.keys > SLOTS
        or math.type(index.next) ~= "integer" or index.next < 1 or index.next > SLOTS then
        index = {keys = {}, next = 1}
    end
    for i, stored in ipairs(index.keys) do
        if stored == key then
            local slot = storage:read(CACHE .. i)
            if slot and slot:sub(1, #key + 1) == key .. "\n" and #slot > #key + 1 then
                finish(op, slot:sub(#key + 2), nil, true)
                return true
            end
        end
    end
    if op.offline then
        finish(op, nil, "Not cached. Open this entry online first.")
        return true
    end
    op.index, op.key = index, key
    return false
end

local function saveAnswer(op, answer)
    local ctx, index = op.ctx, op.index
    local i = index.next
    index.keys[i] = op.key
    index.next = i % SLOTS + 1
    local packed = ctx.json:encode(index)
    local warning
    if not packed or not ctx.storage:write(CACHE .. i, op.key .. "\n" .. answer)
        or not ctx.storage:write(CACHE .. "index", packed) then
        warning = "Cannot save this entry for offline use."
    end
    finish(op, answer, warning)
end

-- The shared JSON reader yields before each new 32 KiB block. Skip large
-- reference and backlink arrays without ever constructing their Lua tables.
local function scan(op, filename, fields, entries, complete)
    local ctx = op.ctx
    local function parse()
        local size = ctx.files:size(filename)
        if not size or size < 1 or size > 8388608 then error("Invalid response size", 0) end
        local peek, object, array, value = json.reader(ctx, filename, size)
        local data = {}
        object(function(key)
            if key == "entries" and entries then
                entries(object, array, value)
                data.entries = true
            elseif fields[key] then
                data[key] = value()
            else
                value(true)
            end
        end)
        if peek() or (entries and not data.entries) then error("Invalid study data", 0) end
        return data
    end
    local reader = coroutine.create(parse)
    local function step()
        ctx.budget:extend()
        local ok, result = coroutine.resume(reader)
        if not ok then
            if filename ~= TEMP then ctx.files:remove(filename) end
            return finish(op, nil, "Cannot read study data. Check the card and try again.")
        end
        if coroutine.status(reader) ~= "dead" then return later(op, 1, step) end
        complete(result)
    end
    step()
end

local function normalize(s)
    -- The endpoint uses e.g. H0430 while some Bible sources supply H430.
    -- Normalize for comparison only. The URL always uses the published id.
    return (s:lower():gsub("^([gh])0+(%d+)$", "%1%2"))
end

local function matches(item, term)
    local function equal(value)
        return type(value) == "string" and normalize(value) == term
    end
    if equal(item.id) or equal(item.key) or equal(item.search) then return true end
    if type(item.aliases) == "table" then
        for _, alias in ipairs(item.aliases) do
            if equal(alias) then return true end
        end
    end
    return false
end

local function definitions(op, module, ids)
    if #ids == 0 then return finish(op, nil, "No exact entry in this dictionary.") end
    local ctx, answers, size = op.ctx, {}, 0
    local function nextEntry(i)
        local id = ids[i]
        if not id then
            if #answers == 0 then return finish(op, nil, "No definition in this dictionary.") end
            return saveAnswer(op, table.concat(answers, "\n\n"))
        end
        request(op, DICTIONARIES .. module .. "/" .. ctx.url:encode(id) .. ".json", TEMP, function()
            local fields = {schema = true, dictionary = true, id = true, text = true}
            scan(op, TEMP, fields, nil, function(item)
                if item.schema ~= "getbible-dictionary-entry-v1" or item.dictionary ~= module
                    or item.id ~= id or type(item.text) ~= "string" then
                    return finish(op, nil, "Invalid dictionary entry.")
                end
                if item.text:find("%S") then
                    size = size + #item.text
                    if size > MAX_TEXT then return finish(op, nil, "Definition exceeds the device limit.") end
                    answers[#answers + 1] = item.text
                end
                nextEntry(i + 1)
            end)
        end)
    end
    nextEntry(1)
end

function Study.lookup(ctx, module, query, offline, cb)
    local op = begin(ctx, offline, cb)
    if not moduleId(module) or type(query) ~= "string" or #query > 192 or query:find("%c") then
        return finish(op, nil, "Invalid dictionary or search term.")
    end
    local term = normalize(query:match("^%s*(.-)%s*$"))
    if term == "" then return finish(op, nil, "Enter a word or Strong's number.") end
    if lookupCache(op, "d/" .. module .. "/" .. term) then return end
    local filename = "getbible-dict-" .. module .. ".json"
    local ids = {}
    local digits = term:match("^[gh](%d+)$")
    local needle = digits and (digits .. '"') or ctx.json:encode(term)
    local function visit(raw)
        -- Most records cannot match. Do not allocate a decoded table for
        -- each of Webster's 114,000 entries just to read one definition.
        if not raw:lower():find(needle, 1, true) and not raw:find("\\u", 1, true) then return end
        local item = decode(ctx, raw)
        if item and type(item.id) == "string" and #item.id > 0 and #item.id <= 240 and matches(item, term) then
            if #ids > 12 then return end
            ids[#ids + 1] = item.id
        end
    end
    local function search()
        local function entries(_, array) array(visit, true) end
        scan(op, filename, {schema = true, dictionary = true}, entries, function(doc)
            if doc.schema ~= "getbible-dictionary-index-v1" or doc.dictionary ~= module then
                ctx.files:remove(filename)
                return finish(op, nil, "Invalid dictionary index.")
            end
            if #ids > 12 then return finish(op, nil, "Too many definitions for this device.") end
            definitions(op, module, ids)
        end)
    end
    if ctx.files:exists(filename) then return search() end
    request(op, DICTIONARIES .. module .. "/index.json", filename, search)
end

function Study.comment(ctx, module, book, chapter, verse, offline, cb)
    local op = begin(ctx, offline, cb)
    book = tostring(book)
    if not moduleId(module) or not book:match("^[1-9]%d*$") or #book > 10
        or math.type(chapter) ~= "integer" or chapter < 0 or math.type(verse) ~= "integer" or verse < 0 then
        return finish(op, nil, "Invalid commentary reference.")
    end
    local path = module .. "/" .. book .. "/" .. chapter
    if lookupCache(op, "c/" .. path .. "/" .. verse) then return end
    local answers, size = {}, 0
    local metadata = {schema = true, commentary = true, book = true, chapter = true}
    local fields = {book = true, chapter = true, verse = true, verses = true, text = true}
    local function entries(object, array, value)
        array(function()
            local entry = {}
            object(function(key)
                if fields[key] then entry[key] = value() else value(true) end
            end)
            if tostring(entry.book) ~= book or entry.chapter ~= chapter
                or type(entry.text) ~= "string" then error("Invalid commentary entry", 0) end
            local match = entry.verse == verse
            if type(entry.verses) == "table" then
                for _, n in ipairs(entry.verses) do
                    if n == verse then match = true break end
                end
            end
            if match and entry.text:find("%S") and answers[#answers] ~= entry.text then
                size = size + #entry.text
                if size <= MAX_TEXT then answers[#answers + 1] = entry.text end
            end
        end, "manual")
    end
    request(op, COMMENTARIES .. path .. ".json", TEMP, function()
        scan(op, TEMP, metadata, entries, function(doc)
            if doc.schema ~= "getbible-commentary-chapter-v1" or doc.commentary ~= module
                or tostring(doc.book) ~= book or doc.chapter ~= chapter then
                return finish(op, nil, "Invalid commentary chapter.")
            end
            if size > MAX_TEXT then return finish(op, nil, "Commentary exceeds the device limit.") end
            if #answers == 0 then return finish(op, nil, "No commentary for this verse.") end
            saveAnswer(op, table.concat(answers, "\n\n"))
        end)
    end)
end

return Study
