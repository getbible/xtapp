-- A private overlay on the shared topic catalogue. Only a verse coordinate
-- and the reader's decision are stored. No translation, verse text or notes.
local B = {}
local FILE = "bookmarks-v1.json"
local owner, marks

function B.reset()
    owner, marks = nil, nil
end

local function positive(n)
    return math.type(n) == "integer" and n > 0
end

local function text(s)
    return type(s) == "string" and s:find("%S") and not s:find("%c") and utf8.len(s)
end

local function unpackKey(key)
    if type(key) ~= "string" then return end
    local b, c, v = key:match("^([1-9]%d*)/([1-9]%d*)/([1-9]%d*)$")
    b, c, v = tonumber(b), tonumber(c), tonumber(v)
    if positive(b) and positive(c) and positive(v) then return b, c, v end
end

local function keyFor(p)
    if type(p) == "table" and positive(tonumber(p.book)) and positive(p.ch) and positive(p.v) then
        return tonumber(p.book).."/"..p.ch.."/"..p.v
    end
end

-- Always read a separate copy before editing. Never replace a file that
-- could not be read or validated. A colon cannot occur in a public topic ID.
local function read(ctx)
    local raw, err = ctx.storage:read(FILE)
    if not raw and err == "not_found" then return {next=1, topics={}} end
    local data = raw and ctx.json:decode(raw)
    if type(data) ~= "table" or not positive(data.next) or type(data.topics) ~= "table" then
        return nil, "Error"
    end
    for id, t in pairs(data.topics) do
        if not text(id) or type(t) ~= "table" or not text(t.name) or type(t.refs) ~= "table" then
            return nil, "Error"
        end
        local n = tonumber(id:match("^my:([1-9]%d*)$"))
        if n then
            if n >= data.next or #t.name > 128 then return nil, "Error" end
        elseif not id:match("^[a-z0-9%-]+$") or not text(t.english) then
            return nil, "Error"
        end
        for key, included in pairs(t.refs) do
            if not unpackKey(key) or type(included) ~= "boolean" or (n and not included) then
                return nil, "Error"
            end
        end
    end
    return data
end

local function write(ctx, data)
    local bytes = ctx.json:encode(data)
    if not bytes or not ctx.storage:write(FILE,bytes) then return nil, "Unable to save" end
    B.reset()
    return true
end

-- Only explicit additions decorate the reader. A shared catalogue can hold
-- thousands of unrelated verses and does not have to be opened on page turns.
function B.decorate(ctx, reader)
    if owner ~= ctx or not marks then
        local data, err = read(ctx)
        if not data then return nil, err end
        owner, marks = ctx, {}
        for _, t in pairs(data.topics) do
            for key, included in pairs(t.refs) do
                if included then marks[key] = true end
            end
        end
    end
    if not next(marks) then return true end
    local prefix = reader.book.."/"..reader.ch.."/"
    for _, v in ipairs(reader.verses) do
        if marks[prefix..v.id] then v.marked = true end
    end
    return true
end

local function before(a,b)
    if a[1] ~= b[1] then return a[1] < b[1] end
    if a[2] ~= b[2] then return a[2] < b[2] end
    return a[3] < b[3]
end

local function merged(source, edit)
    local out, seen = {}, {}
    for _, v in ipairs(source) do
        local key = table.concat(v,"/")
        if not seen[key] and (not edit or edit.refs[key] ~= false) then
            seen[key], out[#out+1] = true, v
        end
    end
    if edit then
        for key, included in pairs(edit.refs) do
            if included and not seen[key] then out[#out+1] = {unpackKey(key)} end
        end
    end
    table.sort(out,before)
    return out
end

function B.list(ctx, rows)
    local data, err = read(ctx)
    if not data then return nil, err end
    local out, present = {}, {}
    for _, t in ipairs(rows or {}) do
        if not t.personal then
            local source = t.source or t.verses
            present[t.id] = true
            out[#out+1] = {id=t.id, english=t.english, name=t.name, source=source,
                verses=merged(source,data.topics[t.id])}
        end
    end
    for id, t in pairs(data.topics) do
        if not present[id] then
            -- Retain my additions even when the public download is removed.
            local verses = merged({},t)
            local personal = id:match("^my:") ~= nil
            if personal or #verses > 0 then
                out[#out+1] = {id=id, english=t.english or t.name, name=t.name,
                    source={}, verses=verses, personal=personal}
            end
        end
    end
    table.sort(out,function(a,b)
        local x, y = a.name:lower(), b.name:lower()
        if x == y then return a.id < b.id end
        return x < y
    end)
    return out
end

local function checkName(data, rows, name, skip)
    if type(name) == "string" then name = name:match("^%s*(.-)%s*$") end
    if not text(name) or #name > 128 then return nil, "Invalid topic name" end
    local key = name:lower()
    local function conflict(id,t)
        return id ~= skip and (key == t.name:lower() or t.english and key == t.english:lower())
    end
    for _, t in ipairs(rows or {}) do
        if conflict(t.id,t) then return nil, "Topic already exists" end
    end
    for id, t in pairs(data.topics) do
        if conflict(id,t) then return nil, "Topic already exists" end
    end
    return name
end

function B.create(ctx, rows, name, verse)
    local data, err = read(ctx)
    if not data then return nil, err end
    name, err = checkName(data,rows,name)
    if not name then return nil, err end
    local id, refs = "my:"..data.next, {}
    if verse then
        local key = keyFor(verse)
        if not key then return nil, "Error" end
        refs[key] = true
    end
    if data.next == math.maxinteger then return nil, "Unable to save" end
    data.next = data.next + 1
    data.topics[id] = {name=name, refs=refs}
    local saved, why = write(ctx,data)
    if saved then return id end
    return nil, why
end

local function contains(verses, p)
    local book = tonumber(p.book)
    for _, v in ipairs(verses) do
        if v[1] == book and v[2] == p.ch and v[3] == p.v then return true end
    end
    return false
end

function B.contains(topic, verse)
    return contains(topic.verses,verse)
end

-- The verse menu only needs the matching names. Look up explicit edits
-- first (false hides a public entry) instead of sorting every topic again.
function B.names(ctx,rows,p)
    local data = read(ctx)
    local key = keyFor(p)
    local names,seen = {},{}
    if not data or not key then return names end
    for _,row in ipairs(rows) do
        local edit = data.topics[row.id]
        local included = edit and edit.refs[key]
        if included == nil then included = contains(row.verses,p) end
        if included then names[#names+1] = row.name end
        seen[row.id] = true
    end
    for id,edit in pairs(data.topics) do
        if not seen[id] and edit.refs[key] then names[#names+1] = edit.name end
    end
    table.sort(names)
    return names
end

function B.toggle(ctx, topic, verse)
    local data, err = read(ctx)
    if not data then return nil, err end
    local key = keyFor(verse)
    local id, source = topic.id, topic.source or topic.verses
    if not key or not text(id) then return nil, "Error" end
    local t = data.topics[id]
    if id:match("^my:") then
        if not t then return nil, "Error" end
        source = {}
    else
        if not id:match("^[a-z0-9%-]+$") or not text(topic.name)
            or not text(topic.english or topic.name) then return nil, "Error" end
        t = t or {refs={}}
        t.name, t.english = topic.name, topic.english or topic.name
    end
    -- Restoring a default cancels the override. An explicit false hides a
    -- shared verse on this device, including after a catalogue refresh.
    local shared = contains(source,verse)
    local included = t.refs[key]
    if included == nil then included = shared end
    if included == shared then t.refs[key] = not shared else t.refs[key] = nil end
    if id:match("^my:") or next(t.refs) then data.topics[id] = t else data.topics[id] = nil end
    local ok, why = write(ctx,data)
    if not ok then return nil, why end
    topic.source, topic.verses = source, merged(source,t)
    return true
end

function B.rename(ctx, rows, topic, name)
    local data, err = read(ctx)
    if not data then return nil, err end
    local t = data.topics[topic.id]
    if not t or not topic.id:match("^my:") then return nil, "Error" end
    name, err = checkName(data,rows,name,topic.id)
    if not name then return nil, err end
    t.name = name
    local ok, why = write(ctx,data)
    if not ok then return nil, why end
    topic.name, topic.english = name, name
    return true
end

function B.remove(ctx, topic)
    local data, err = read(ctx)
    if not data then return nil, err end
    if not data.topics[topic.id] or not topic.id:match("^my:") then return nil, "Error" end
    data.topics[topic.id] = nil
    return write(ctx,data)
end

return B
