-- The v2 tab-separated index is small and contains no license notices.
-- Read a module's distribution fields only when a reader asks for them.
local json = require("domain.bible_json")
local Edition = require("domain.edition")
local C = {}
local INVALID = "Invalid Bible response"
local TAIL = 16384
C.range = "bytes=-" .. TAIL

function C.parse(body)
    if not body or not utf8.len(body) then error(INVALID, 0) end
    local columns, rows, seen, count = {}, {}, {}, 0
    for line in body:gmatch("[^\r\n]+") do
        local fields = {}
        for field in (line .. "\t"):gmatch("([^\t]*)\t") do fields[#fields + 1] = field end
        if not columns.abbreviation then
            for i, key in ipairs(fields) do columns[key] = i end
            if not (columns.abbreviation and columns.language and columns.translation and columns.sha) then
                error(INVALID, 0)
            end
        else
            local id, name = fields[columns.abbreviation], fields[columns.translation]
            local language, sha = fields[columns.language], fields[columns.sha]
            count = count + 1
            if not Edition.valid(id) or seen[id] or count > 2048 or not name or not name:find("%S")
                or not language or not sha or not sha:match("^%x+$") then error(INVALID, 0) end
            seen[id] = true
            if Edition.supported(id, fields[columns.direction]) then
                rows[#rows + 1] = {id=id, name=name, language=language, sha=sha}
            end
        end
    end
    if not rows[1] then error(INVALID, 0) end
    table.sort(rows, function(a, b)
        if a.language == b.language then return a.name < b.name end
        return a.language < b.language
    end)
    return rows
end

local function notice(record)
    if type(record) ~= "table" then return end
    local row = {license=record.distribution_license, about=record.distribution_about,
        source=record.distribution_source, version=record.distribution_version,
        date=record.distribution_version_date}
    for _, field in pairs(row) do
        if type(field) ~= "string" or not utf8.len(field) then return end
    end
    if row.license or row.about then return row end
end

-- Never decode a full Bible in memory. Validate the uncompressed suffix
-- before looking for the end of books[] and the first distribution field.
function C.tail(ctx, response)
    local headers, body = response.headers or {}, response.body
    local encoding = headers["content-encoding"] or headers["Content-Encoding"]
    if not response.ok or response.status ~= 206 or response.err or type(body) ~= "string"
        or (encoding and encoding ~= "identity") or (response.bytes and response.bytes ~= #body) then return end
    local range = headers["content-range"] or headers["Content-Range"] or ""
    local first, last, total = range:match("^bytes (%d+)%-(%d+)/(%d+)$")
    total = tonumber(total)
    if not total or #body ~= math.min(TAIL, total) or tonumber(first) ~= total - #body
        or tonumber(last) ~= total - 1 then return end
    local fields = body:match('%]%s*,%s*("distribution_lcsh"%s*:.*)$')
    if fields then return notice(ctx.json:decode("{" .. fields)) end
end

-- Hosts without HTTP range support fall back to the streaming reader.
-- Skip every unrelated value, even if it exceeds the JSON decoder limit.
function C.find(ctx, path, size, id)
    local peek, object, _, value = json.reader(ctx, path, size)
    local result
    object(function(key)
        if key ~= id then return value(true) end
        local record = value()
        if result or type(record) ~= "table" or record.abbreviation ~= id then error(INVALID, 0) end
        result = notice(record)
    end)
    if peek() or not result then error(INVALID, 0) end
    return result
end

return C
