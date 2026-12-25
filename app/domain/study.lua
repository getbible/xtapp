-- getBible Dictionaries v1 and Commentaries v1. Only one study operation is
-- active at a time. Public indexes live on the card, recent answers in private
-- storage. No passage, query or annotation is sent when offline is selected.
local Api = require("domain.api")
local json = require("domain.bible_json")
local connected = require("domain.connection")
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

local function finish(op, result, err, cached, refs)
    if op ~= active then return end
    active = nil
    if op.temporary then op.ctx.files:remove(TEMP) end
    if not result and op.legacy then
        return op.cb(op.legacy.text, nil, true, op.legacy.refs)
    end
    op.cb(result, err, cached or false, refs)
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
    local job, err = Api.request(ctx, opts, function(_, response)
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
                    bytes = math.type(row.bytes) == "integer" and row.bytes > 0 and row.bytes or nil,
                    book_count = math.type(row.book_count) == "integer" and row.book_count or nil,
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
local function lookupCache(op, key, commentary)
    local storage = op.ctx.storage
    local index = decode(op.ctx, storage:read(CACHE .. "index")) or {}
    if type(index.keys) ~= "table" or #index.keys > SLOTS
        or math.type(index.next) ~= "integer" or index.next < 1 or index.next > SLOTS then
        index = {keys = {}, next = 1}
    end
    for i, stored in ipairs(index.keys) do
        if stored == key then
            local slot = storage:read(CACHE .. i)
            if slot and slot:sub(1, #key) == key and #slot > #key + 1 then
                -- Only commentaries have a JSON reference list after the key.
                -- Older entries lack inline positions, or even the reference
                -- list. Keep them available until a refresh succeeds.
                local marker = slot:sub(#key + 1, #key + 1)
                if commentary and marker == "\t" then
                    local stop = slot:find("\n", #key + 2, true)
                    local refs = stop and decode(op.ctx, slot:sub(#key + 2, stop - 1))
                    if refs and stop < #slot then
                        if #refs == 0 or refs[1].spans then
                            finish(op, slot:sub(stop + 1), nil, true, refs)
                            return true
                        end
                        op.legacy = {text=slot:sub(stop + 1), refs=refs}
                    end
                elseif marker == "\n" then
                    if not commentary then
                        finish(op, slot:sub(#key + 2), nil, true)
                        return true
                    end
                    op.legacy = {text=slot:sub(#key + 2), refs={}}
                end
                if op.legacy and (op.offline or not connected(op.ctx)) then
                    finish(op, nil)
                    return true
                end
            end
            op.replace = i
        end
    end
    if op.offline then
        finish(op, nil, "Not cached. Open this entry online first.")
        return true
    end
    op.index, op.key = index, key
    return false
end

local function saveAnswer(op, answer, refs)
    local ctx, index = op.ctx, op.index
    local i = op.replace or index.next
    index.keys[i] = op.key
    if not op.replace then index.next = i % SLOTS + 1 end
    local packed = ctx.json:encode(index)
    local links = refs and ctx.json:encode(refs)
    local warning
    if not packed or (refs and not links)
        or not ctx.storage:write(CACHE .. i, op.key .. (links and "\t" .. links or "") .. "\n" .. answer)
        or not ctx.storage:write(CACHE .. "index", packed) then
        warning = "Cannot save this entry for offline use."
    end
    finish(op, answer, warning, false, refs)
end

-- The shared JSON reader yields before each new 32 KiB block.
local function scan(op, filename, fields, entries, complete, source)
    local ctx = op.ctx
    local function parse()
        local size = source and source.size or ctx.files:size(filename)
        if not size or size < 1 or size > 8388608 then error("Invalid response size", 0) end
        local peek, object, array, value = json.reader(ctx, filename, size,
            source and source.offset, source and source.checks)
        local data = {}
        object(function(key)
            if key == "entries" and entries then
                entries(object, array, value, peek)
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
            if source and result == "Damaged record" then
                require("domain.commentary_archive").damaged(ctx,source.id,source.book,source.chapter)
            elseif not source and filename ~= TEMP then ctx.files:remove(filename) end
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

-- The printed text may combine several citations. Each structured "ref"
-- labels one target, with the opening verse given separately for ranges.
local function target(row)
    if type(row) ~= "table" then return end
    local book, ch, v = tostring(row.book), row.chapter, row.verse
    if #book > 10 or not book:match("^[1-9]%d*$")
        or math.type(ch) ~= "integer" or ch <= 0
        or math.type(v) ~= "integer" or v <= 0 then return end
    local label = row.ref
    if type(label) ~= "string" or not label:find("%S") or #label > 256 or label:find("%c") then
        label = "#" .. book .. " " .. ch .. ":" .. v
    end
    local ref = {book=book, ch=ch, v=v, label=label, spans={}}
    if type(row.verses) == "table" then
        -- A citation may skip verses. Preserve its explicit set, never
        -- expanding an apparent range from its first and last numbers.
        local numbers, seen = {v}, {[v]=true}
        for _, n in ipairs(row.verses) do
            if math.type(n) == "integer" and n > 0 and not seen[n] then
                numbers[#numbers + 1], seen[n] = n, true
            end
        end
        if #numbers > 1 then
            table.sort(numbers)
            ref.verses = numbers
        end
    end
    return ref
end

-- The API repeats the same printed phrase for each target in a group.
-- TSK separates citations with semicolons and Barnes uses ", ". Some
-- printed tokens have no target at all, so match chapter and verse where
-- present. Never infer a destination by parsing the prose alone.
local function positions(text, offset, phrase, group)
    local sep = phrase:find(";", 1, true) and ";%s*" or phrase:find(",%s+[^,]*%d+:%d+") and ",%s+"
    local parts, at = {}, 1
    repeat
        local a, b
        if sep then a, b = phrase:find(sep, at) end
        local last = a and a-1 or #phrase
        local ch, v = phrase:sub(at, last):match("(%d+):(%d+)")
        parts[#parts+1] = {first=at, last=last, ch=tonumber(ch), v=tonumber(v)}
        at = b and b+1
    until not at
    local i = 1
    for _, part in ipairs(parts) do
        local ref = group[i]
        if not ref then break end
        local same = part.v == ref.v
        for _, v in ipairs(ref.verses or {}) do
            if v == part.v then same = true; break end
        end
        if (part.ch == ref.ch and same) or (not part.ch and #parts == #group) then
            part.spans, i = ref.spans, i + 1
        end
    end
    -- An ambiguous phrase (e.g. "v. 26" with two possible books) opens
    -- a short choice of its own targets rather than guessing a book.
    if i <= #group and #group > 1 then
        parts = {}
        for j, ref in ipairs(group) do parts[j] = {first=1, last=#phrase, spans=ref.spans} end
    end
    at = 1
    while true do
        local first, last = text:find(phrase, at, true)
        if not first then break end
        -- Do not turn "v. 2" into a link inside "v. 22" or "v. 2-4".
        if not text:sub(first-1, first-1):match("%w")
            and not text:sub(last+1, last+2):match("^[-,]?%d") then
            local base = offset + first - 1
            for _, part in ipairs(parts) do
                local spans = part.spans
                if spans then
                    spans[#spans+1], spans[#spans+2] = base + part.first, base + part.last
                end
            end
        end
        at = last + 1
    end
end

function Study.comment(ctx, module, book, chapter, verse, offline, cb, part)
    local op = begin(ctx, offline, cb)
    book = tostring(book)
    if not moduleId(module) or not book:match("^[1-9]%d*$") or #book > 10
        or math.type(chapter) ~= "integer" or chapter < 0 or math.type(verse) ~= "integer" or verse < 0 then
        return finish(op, nil, "Invalid commentary reference.")
    end
    local path = module .. "/" .. book .. "/" .. chapter
    -- An installed chapter takes precedence over the recent-answer ring,
    -- including when Wi-Fi is available or the original verse was never read.
    local source,err,covered = require("domain.commentary_archive").chapter(ctx,module,book,chapter)
    if err then return finish(op,nil,err) end
    if covered then return finish(op,nil,"No commentary for this verse.") end
    if not source and lookupCache(op, "c/" .. path .. "/" .. verse, true) then return end
    local answers, size = {}, 0
    local refs, seen = {}, {}
    local metadata = {schema = true, commentary = true, book = true, chapter = true}
    local fields = {book = true, chapter = true, verse = true, verses = true, text = true}
    local function covers(entry)
        if entry.verse == verse then return true end
        if type(entry.verses) == "table" then
            for _, n in ipairs(entry.verses) do
                if n == verse then return true end
            end
        end
        return false
    end
    local function entries(object, array, value, peek)
        array(function()
            local entry, links, parts = {}, {}, 1
            object(function(key)
                if key == "text" and source then
                    entry.text,parts = require("domain.long_text").read(ctx,value,part)
                    if not entry.text then entry.text = "" end
                elseif fields[key] then entry[key] = value()
                elseif key == "references" and peek() == "[" then
                    -- Skip a known miss in one pass. The optional "verses"
                    -- can follow "references", so otherwise defer decoding
                    -- until we have checked the complete entry.
                    if entry.verse and entry.verses and not covers(entry) then return value(true) end
                    array(function(raw) links[#links + 1] = raw end, true)
                else value(true) end
            end)
            if tostring(entry.book) ~= book or entry.chapter ~= chapter
                or type(entry.text) ~= "string" then error("Invalid commentary entry", 0) end
            if covers(entry) and entry.text:find("%S") then
                if parts > 1 then refs.parts = parts end
                if answers[#answers] ~= entry.text then
                    size = size + #entry.text
                    if size <= MAX_TEXT then answers[#answers + 1] = entry.text end
                end
                if size > MAX_TEXT then return end
                local groups = {}
                for i, raw in ipairs(links) do
                    if i % 64 == 0 then coroutine.yield() end
                    local row = decode(ctx, raw)
                    local ref = target(row)
                    if parts > 1 and ref then
                        local phrase = type(row.text) == "string" and row.text or ref.label
                        if not entry.text:find(phrase,1,true) then ref = nil end
                    end
                    if ref then
                        local verses = ref.verses and table.concat(ref.verses, ",") or ref.v
                        local id = ref.book .. "/" .. ref.ch .. "/" .. verses
                        if not seen[id] then
                            seen[id], refs[#refs + 1] = ref, ref
                        end
                        local phrase = type(row.text) == "string" and row.text:find("%S") and row.text or ref.label
                        local group = groups[phrase] or {}
                        groups[phrase] = group
                        if not group[id] then
                            group[id], group[#group+1] = true, seen[id]
                        end
                    end
                end
                local offset = size - #entry.text + 2*(#answers-1)
                for phrase, group in pairs(groups) do
                    positions(entry.text, offset, phrase, group)
                end
            end
        end, "manual")
    end
    local function readChapter()
        scan(op, source and source.path or TEMP, metadata, entries, function(doc)
            if doc.schema ~= "getbible-commentary-chapter-v1" or doc.commentary ~= module
                or tostring(doc.book) ~= book or doc.chapter ~= chapter then
                return finish(op, nil, "Invalid commentary chapter.")
            end
            if size > MAX_TEXT then return finish(op, nil, "Commentary exceeds the device limit.") end
            if #answers == 0 then return finish(op, nil, "No commentary for this verse.") end
            local answer = table.concat(answers, "\n\n")
            if source then return finish(op,answer,nil,true,refs) end
            saveAnswer(op,answer,refs)
        end,source)
    end
    if source then return readChapter() end
    request(op, COMMENTARIES .. path .. ".json", TEMP, readChapter)
end

return Study
