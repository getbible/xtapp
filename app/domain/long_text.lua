-- Split unusually long commentary entries without materializing the whole
-- JSON string. The shared reader yields between card reads (32 KiB each).
local Long = {}
local LIMIT = 98304
local WINDOW = 8192

local function invalid()
    error("Invalid commentary text",0)
end

-- Find the prefix the host JSON decoder can decode independently. Leave a
-- partial escape, surrogate pair or final multibyte character for the next
-- read. A closing quote must be followed only by JSON whitespace.
local function prefix(raw)
    local pos = 1
    while true do
        local i = raw:find('["\\]',pos)
        if not i then
            if #raw > 0 and raw:byte(-1) >= 128 then
                local last = utf8.offset(raw,0,#raw)
                if #raw - last > 3 then invalid() end
                return last-1
            end
            return #raw
        end
        if raw:byte(i) == 34 then
            if raw:find("[^ \t\r\n]",i+1) then invalid() end
            return i-1,true
        end
        if i == #raw then return i-1 end
        if raw:byte(i+1) == 117 then -- \uXXXX
            if i+5 > #raw then return i-1 end
            local hex = raw:sub(i+2,i+5)
            if hex:find("[^%x]") then invalid() end
            pos = i+6
            if hex:match("^[dD][89aAbB]") then
                if i+11 > #raw then return i-1 end
                if not raw:sub(pos,pos+5):match("^\\u[dD][c-fC-F]%x%x$") then invalid() end
                pos = pos+6
            elseif hex:match("^[dD][c-fC-F]") then invalid() end
        else
            pos = i+2
        end
    end
end

-- Prefer a paragraph, line or word break near the end. Never drop a byte,
-- even when a long word crosses the boundary.
local function boundary(text)
    local tail = text:sub(LIMIT-WINDOW+1,LIMIT)
    local cut = tail:match("^.*\n\r?\n()") or tail:match("^.*\n()") or tail:match("^.*%s()")
    if cut then return LIMIT-WINDOW+cut-1 end
    return utf8.offset(text,0,LIMIT+1)-1
end

function Long.read(ctx,value,part)
    part = part or 1
    local opened, closed, carry = false, false, ""
    local pieces, size, count, selected = {}, 0, 1, nil
    value(function(piece)
        if piece == "" then return end
        if closed then
            if piece:find("[^ \t\r\n]") then invalid() end
            return
        end
        if not opened then
            if piece:sub(1,1) ~= '"' then invalid() end
            opened, piece = true, piece:sub(2)
        end
        local raw = carry .. piece
        local n, last = prefix(raw)
        closed, carry = last, last and "" or raw:sub(n+1)
        if n == 0 then return end
        local decoded = ctx.json:decode('"' .. raw:sub(1,n) .. '"')
        if type(decoded) ~= "string" or not utf8.len(decoded) then invalid() end
        pieces[#pieces+1], size = decoded, size+#decoded
        if size > LIMIT then
            local text = table.concat(pieces)
            local cut = boundary(text)
            if count == part then selected = text:sub(1,cut) end
            pieces, size, count = {text:sub(cut+1)}, size-cut, count+1
        end
    end)
    if not closed then invalid() end
    if count == part then selected = table.concat(pieces) end
    return selected,count
end

return Long
