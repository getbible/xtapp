-- Search v2 ranks individual verses in matches, independently of the
-- chapter order in results. Pages are transient and never stored on card.
local Api = require("domain.api")
local Edition = require("domain.edition")
local Search = {}
local ROOT = "https://search.getbible.net/v2/"
local filters = {
    scope = {bible=true, old_testament=true, new_testament=true, deuterocanon=true},
    sort = {canonical=true, relevance=true},
    words = {all=true, any=true, phrase=true},
    match = {whole_word=true, substring=true},
    diacritics = {fold=true, exact=true},
}
local defaults = {scope="bible", sort="canonical", words="all", match="whole_word", diacritics="fold"}
local accentAliases = {insensitive="fold", sensitive="exact"}

local function integer(n, low, high)
    return math.type(n) == "integer" and n >= low and (not high or n <= high)
end

local function text(s, max)
    return type(s) == "string" and s:find("%S") and (utf8.len(s) or max+1) <= max
end

-- Reuse the wire contract when restoring the last query from private storage.
local function parameters(tr, query, offset, options)
    if type(tr) ~= "string" or #tr > 64 or not Edition.supported(tr:lower())
        or not text(query, 500) or not integer(offset, 0, 10000) then return end
    local p = {q=query, limit=options.limit or 10, offset=offset}
    if not integer(p.limit, 1, 100) then return end
    for name, values in pairs(filters) do
        local value = options[name]
        if name == "diacritics" then value = accentAliases[value] or value end
        if value ~= nil and value ~= defaults[name] then
            if not values[value] then return end
            p[name] = value
        end
    end
    if options.case_sensitive ~= nil and type(options.case_sensitive) ~= "boolean" then return end
    if options.case_sensitive then p.case_sensitive = true end
    if options.proximity ~= nil then
        if (options.words or "all") ~= "all" or not integer(options.proximity, 0, 100) then return end
        p.proximity = options.proximity
    end
    local books, exclude = options.books or {}, options.exclude or {}
    if type(books) ~= "table" or #books > 83 or type(exclude) ~= "table" or #exclude > 32 then return end
    for _, id in ipairs(books) do
        if type(id) ~= "string" or #id > 10 or not id:match("^[1-9]%d*$") then return end
    end
    for _, term in ipairs(exclude) do if not text(term, 100) then return end end
    if #books > 0 then p.books = books end
    if #exclude > 0 then p.exclude = exclude end
    return p
end

function Search.valid(tr, query, offset, options)
    return type(options) == "table" and parameters(tr,query,offset,options) ~= nil
end

local function request(ctx, tr, p)
    local url = ROOT .. tr
    local fields = {"q=" .. ctx.url:encode(p.q), "limit=" .. p.limit, "offset=" .. p.offset}
    if p.scope then fields[#fields+1] = "scope=" .. p.scope end
    if p.books then fields[#fields+1] = "books=" .. table.concat(p.books, ",") end
    for _, term in ipairs(p.exclude or {}) do fields[#fields+1] = "exclude=" .. ctx.url:encode(term) end
    for _, key in ipairs({"sort","words","match","case_sensitive","diacritics","proximity"}) do
        if p[key] ~= nil then fields[#fields+1] = key .. "=" .. tostring(p[key]) end
    end
    local get = url .. "?" .. table.concat(fields, "&")
    if #get <= 1024 then return {url=get, timeout_ms=30000} end
    -- Long Unicode queries and repeated exclusions can exceed XTApp's URL limit.
    local body = ctx.json:encode(p)
    if body then return {url=url, method="POST", headers={["Content-Type"]="application/json"},
        body=body, timeout_ms=30000} end
end

local function page(doc, tr, requested)
    if type(doc) ~= "table" or type(doc.query) ~= "table" or type(doc.results) ~= "table" then return end
    local q, rows, byId = doc.query, {}, {}
    local translation = q.translation
    if type(translation) == "table" then translation = translation.abbreviation end
    if translation and translation ~= tr then return end
    for _, group in pairs(doc.results) do
        if type(group) ~= "table" or group.abbreviation ~= tr or type(group.verses) ~= "table"
            or type(group.book_name) ~= "string" or not integer(group.book_nr,1)
            or not integer(group.chapter,1) then return end
        local book, ch = tostring(group.book_nr), group.chapter
        for _, verse in ipairs(group.verses) do
            if type(verse) ~= "table" or not integer(verse.verse,1) or type(verse.text) ~= "string" then return end
            local row = {book=book, name=group.book_name, ch=ch, v=verse.verse, text=verse.text}
            if doc.matches then byId[book.."/"..ch.."/"..row.v] = row
            else rows[#rows+1] = row end
        end
    end
    if doc.matches then
        if type(doc.matches) ~= "table" then return end
        for _, match in ipairs(doc.matches) do
            if type(match) ~= "table" or not integer(match.book_nr,1)
                or not integer(match.chapter,1) or not integer(match.verse,1) then return end
            local id = match.book_nr .. "/" .. match.chapter .. "/" .. match.verse
            if not byId[id] then return end
            rows[#rows+1], byId[id] = byId[id], nil
        end
    else
        -- Older responses without ranking metadata are in canonical order.
        table.sort(rows, function(a, b)
            if a.book ~= b.book then return tonumber(a.book) < tonumber(b.book) end
            if a.ch ~= b.ch then return a.ch < b.ch end
            return a.v < b.v
        end)
    end
    local reference = q.kind == "reference"
    local offset = reference and 0 or q.offset or requested
    if not integer(offset,0,10000) or (q.returned and q.returned ~= #rows)
        or (q.total and not integer(q.total,0)) then return end
    return {rows=rows, offset=offset, total=q.total or (not q.has_more and offset+#rows or nil),
        sha=not reference and type(q.sha) == "string" and q.sha or nil,
        more=not reference and q.has_more == true and #rows > 0 and offset + #rows <= 10000}
end

function Search.run(ctx, tr, query, offset, done, options)
    local op, retried, busy = {}, false, 0
    function op:cancel()
        self.closed = true
        if self.handle then self.handle:cancel(); self.handle = nil end
    end
    local function finish(result, err, disconnected)
        if op.closed then return end
        op.closed, op.handle = true, nil
        done(result, err, disconnected)
    end
    -- An empty answer or a rejected query is authoritative. Only transport
    -- failures permit the caller to substitute results from the card.
    local function offline(err)
        return err == "no_network" or err == "timeout" or err == "io_error"
    end
    options = options or {}
    local p = parameters(tr, query, offset, options)
    local start
    local function later(ms)
        local timer, err = ctx:after(ms, start)
        if not timer then return finish(nil, err or "Search unavailable") end
        op.handle = timer
    end
    local function receive(_, res)
        if op.closed then return end
        op.handle = nil
        -- XTApp keeps only 128 KiB of an HTTP body. A large page can be
        -- retried at the same offset with the reader's normal page size.
        if res.status == 200 and res.err == "limit_exceeded" and p.limit > 10 then
            p.limit = 10
            return later(1)
        end
        if not res.ok or res.status ~= 200 or res.err then
            if not res.ok and offline(res.err) then return finish(nil,res.err,true) end
            local problem = res.body and ctx.json:decode(res.body)
            if type(problem) ~= "table" then problem = {} end
            if not retried and (res.status == 429 or res.status == 503) then
                local headers = res.headers or {}
                local seconds = tonumber(headers["retry-after"] or headers["Retry-After"] or problem.retry_after or 1)
                if seconds and seconds >= 0 and seconds <= 10 then
                    retried = true
                    return later(math.max(1000, math.ceil(seconds * 1000)))
                end
            end
            return finish(nil, type(problem.detail) == "string" and problem.detail or res.err
                or "HTTP " .. tostring(res.status))
        end
        local result = page(ctx.json:decode(res.body or ""), tr, p.offset)
        if not result then return finish(nil, "Invalid search response") end
        if p.offset > 0 and options.sha and result.sha and options.sha ~= result.sha then
            p.offset = 0
            return later(1)
        end
        result.limit = p.limit
        finish(result)
    end
    start = function()
        if op.closed then return end
        if not ctx.net or ctx.state.offline then return finish(nil, "Unavailable offline", true) end
        local req = request(ctx, tr, p)
        if not req then return finish(nil, "Invalid search") end
        local handle, err = Api.request(ctx, req, receive)
        if not handle and err == "busy" and busy < 3 then
            busy = busy + 1
            return later(300)
        end
        if not handle then return finish(nil, err or "Search unavailable",offline(err)) end
        op.handle = handle
    end
    if p then tr = tr:lower(); start() else finish(nil, "Invalid search") end
    return op
end

return Search
