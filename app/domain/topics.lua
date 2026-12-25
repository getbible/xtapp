-- Public getBible Bookmarks v1. One atomic snapshot holds the shared
-- references and the topic names for languages the reader has opened.
local Api = require("domain.api")
local connected = require("domain.connection")
local Topics = {}
local ROOT = "https://bookmarks.getbible.net/v1/"
local FILE = "topics-v1.json"
local active
local cachedRows = setmetatable({}, {__mode="v"})

function Topics.cancel()
    local op = active
    active = nil
    if op and op.job then op.job:cancel() end
end

function Topics.cached(ctx)
    return ctx.storage:exists(FILE)
end

function Topics.remove(ctx)
    Topics.cancel()
    cachedRows.rows = nil
    return ctx.storage:remove(FILE)
end

local function positive(n)
    return math.type(n) == "integer" and n > 0
end

local function text(s)
    return type(s) == "string" and s:find("%S") and not s:find("%c") and utf8.len(s)
end

local function validIndex(i)
    return type(i) == "table" and i.schema_version == 1 and positive(i.catalog_version)
        and text(i.checksum) and type(i.locales) == "table" and type(i.counts) == "table"
        and positive(i.counts.topics) and positive(i.counts.verses)
end

local function validTopics(index, rows)
    if type(rows) ~= "table" or #rows ~= index.counts.topics then return false end
    local seen, count = {}, 0
    for _, t in ipairs(rows) do
        if type(t) ~= "table" or not text(t.id) or not t.id:match("^[a-z0-9%-]+$")
            or seen[t.id] or not text(t.name) or type(t.verses) ~= "table" or #t.verses == 0 then
            return false
        end
        seen[t.id] = true
        for _, v in ipairs(t.verses) do
            if type(v) ~= "table" or #v ~= 3 or not positive(v[1])
                or not positive(v[2]) or not positive(v[3]) then return false end
            count = count + 1
        end
    end
    return count == index.counts.verses
end

-- The API uses lower-case locale codes. Match the reader's English fallback
-- on devices that cannot render right-to-left text.
local rtl = {ar=true, cop=true, hbo=true, he=true, prs=true, syr=true}
-- Use the same language families as getbible/robot's bookmark-locales.js
-- when an older edition has no locale of its own.
local family = {cu="ru",got="de",grc="el",ppk="id",rmq="es",tsg="tl"}
local function language(index, lang)
    if type(lang) ~= "string" or not lang:match("^[a-zA-Z%-]+$") then return end
    lang = lang:lower()
    local base = lang:match("^[a-z]+")
    if not base or base == "en" or rtl[base] then return end
    -- Older cached indexes can advertise only English. The bundled
    -- names are independent of which locales the server advertised.
    if not index then
        if lang == "zh-hant" then return lang end
        return family[base] or base
    end
    local fallback
    for _, code in ipairs(index.locales) do
        if code == lang then return code end
        if code == base or (not fallback and code == family[base]) then fallback = code end
    end
    return fallback
end

-- The packaged copy uses the same public IDs as the Telegram reader.
-- Decode just the selected row of names, so unused languages never occupy
-- the JSON heap. IDs survive a changed public order or a renamed topic.
local function labels(ctx, code)
    if not code then return {} end
    local raw = ctx.package:read("topic-names.tsv")
    local line = raw and raw:match("\n" .. code:gsub("%-","%%-") .. "\t([^\n]+)")
    if not line then return {} end
    local nextName, names = line:gmatch("[^\t]+"), {}
    for id in raw:match("^[^\n]+"):gmatch("[^\t]+") do names[id] = nextName() end
    return names
end

local function snapshot(ctx)
    local raw, err = ctx.storage:read(FILE)
    local saved = raw and ctx.json:decode(raw)
    if type(saved) == "table" and validIndex(saved.index) and type(saved.names) == "table"
        and validTopics(saved.index, saved.topics) then return saved,err end
    return nil,err
end

local function localizedRows(ctx, data, lang)
    local code = language(data.index,lang)
    local pack = data.names[code]
    local names = type(pack) == "table" and type(pack.topics) == "table" and pack.topics or {}
    local fallback = labels(ctx,language(nil,lang))
    local rows = {}
    for i,t in ipairs(data.topics) do
        local name = names[t.id] or fallback[t.id]
        rows[i] = {id=t.id, english=t.name, name=text(name) and name or t.name, verses=t.verses}
    end
    table.sort(rows, function(a,b)
        if a.name == b.name then return a.id < b.id end
        return a.name < b.name
    end)
    cachedRows.ctx,cachedRows.lang,cachedRows.rows = ctx,lang,rows
    return rows
end

-- A verse menu must be able to show the existing assignments immediately,
-- including before the first connection or after removing downloaded updates.
function Topics.current(ctx,lang)
    if cachedRows.ctx == ctx and cachedRows.lang == lang and cachedRows.rows then return cachedRows.rows end
    local data = snapshot(ctx) or ctx.json:decode(ctx.package:read("topics.json"))
    return localizedRows(ctx,data,lang)
end

local function request(op, path, done, retries)
    local ctx = op.ctx
    local job, err = Api.request(ctx, {url=ROOT .. path .. ".json"}, function(_, res)
        if active ~= op then return end
        op.job = nil
        if not res.ok or res.status ~= 200 or res.err or type(res.body) ~= "string"
            or (res.bytes and #res.body ~= res.bytes) then return done(nil) end
        if ctx.budget then ctx.budget:extend() end
        local doc = ctx.json:decode(res.body)
        if type(doc) ~= "table" or doc.schema_version ~= 1 then return done(nil) end
        done(doc)
    end)
    if err == "busy" and (retries or 0) < 8 then
        job = ctx:after(300, function()
            if active == op then request(op, path, done, (retries or 0) + 1) end
        end)
    end
    if not job then return done(nil) end
    op.job = job
end

function Topics.get(ctx, lang, offline, callback, refresh)
    Topics.cancel()
    local op = {ctx=ctx}
    active = op
    if ctx.budget then ctx.budget:extend() end
    local saved, err = snapshot(ctx)
    local checked
    local function finish(data, warning, changed)
        active = nil
        if not data then return callback(nil, warning, false) end
        if not warning and (changed or (checked and checked ~= data.checked)) then
            data.checked = checked or data.checked
            local bytes = ctx.json:encode(data)
            if (err and err ~= "not_found") or not bytes or not ctx.storage:write(FILE, bytes) then
                warning = "Unable to save"
            end
        end
        callback(localizedRows(ctx,data,lang), warning, not changed)
    end
    if offline or not ctx.net or ctx.lock or (saved and not refresh and not connected(ctx)) then
        if saved then return finish(saved) end
        return finish(nil, "Unavailable offline")
    end
    local function failed()
        checked = nil
        if saved and not refresh then return finish(saved) end
        return finish(saved, "Download failed")
    end
    local function localized(data)
        local code = language(data.index, lang)
        local pack = code and data.names[code]
        if not code or (type(pack) == "table" and pack.checksum == data.index.checksum
            and type(pack.topics) == "table") then return finish(data, nil, data ~= saved) end
        request(op, "locales/" .. code, function(doc)
            local names = {}
            if doc and doc.locale == code and type(doc.topics) == "table" then
                for _, row in ipairs(data.topics) do
                    local name = doc.topics[row.id]
                    if text(name) then names[row.id] = name end
                end
            end
            if not next(names) then
                -- A missing translation must never prevent first use in English.
                if saved and (refresh or data ~= saved) then return failed() end
                return finish(data, nil, data ~= saved)
            end
            data.names[code] = {checksum=data.index.checksum, topics=names}
            finish(data, nil, true)
        end)
    end
    -- Only opening the catalogue online can trigger a weekly index check.
    -- Fetch the references again only when the published revision changes.
    local clock = ctx.clock and ctx.clock:now()
    local now = clock and clock.valid and clock.epoch_sec
    local due = positive(now) and saved and now - (tonumber(saved.checked) or 0) >= 7 * 86400
    if saved and not refresh and not due then return localized(saved) end
    request(op, "index", function(index)
        if not validIndex(index) then return failed() end
        if positive(now) then checked = tostring(now) end
        -- The checksum identifies all.json, not the smaller catalog.json.
        -- Use it as a revision key only, and validate the actual counts below.
        if saved and saved.index.checksum == index.checksum then return localized(saved) end
        request(op, "catalog", function(doc)
            if not doc or not validTopics(index, doc.topics) then return failed() end
            local rows = {}
            for i, t in ipairs(doc.topics) do
                rows[i] = {id=t.id, name=t.name, verses=t.verses}
            end
            localized({index=index, topics=rows, names=saved and saved.names or {}})
        end)
    end)
end

return Topics
