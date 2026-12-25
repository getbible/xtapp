-- Compile once, scan one saved verse at a time. No index, network or disk writes.
local L = {}
local word = "[%w\128-\255\4]+"
local run = "[%w\128-\255\3\4]+"
local letter = "[\194-\244][\128-\191]*"

-- Lua's lower() covers ASCII. Keep a compact set of common non-ASCII
-- case pairs and folds, including forms that are not decomposable accents.
local lower, plain = {["ς"]="σ", ["ß"]="ss", ["ẞ"]="ss", ["İ"]="i"}, {["İ"]="I", ["ı"]="i"}
local function pairsFor(base, letters, small)
    for a, b in letters:gmatch("("..letter..")("..letter..")") do
        lower[a] = b
        plain[a], plain[b] = base, small or base:lower()
    end
end
pairsFor("A","ÀàÁáÂâÃãÄäÅåĀāĂăĄąǍǎẠạẢảẤấẦầẨẩẪẫẬậẮắẰằẲẳẴẵẶặ")
pairsFor("AE","Ææ")
pairsFor("C","ÇçĆćĈĉĊċČč")
pairsFor("D","ÐðĎďĐđ")
pairsFor("E","ÈèÉéÊêËëĒēĔĕĖėĘęĚěẸẹẺẻẼẽẾếỀềỂểỄễỆệ")
pairsFor("G","ĜĝĞğĠġĢģ")
pairsFor("H","ĤĥĦħ")
pairsFor("I","ÌìÍíÎîÏïĨĩĪīĬĭĮįỈỉỊị")
pairsFor("J","Ĵĵ")
pairsFor("K","Ķķ")
pairsFor("L","ĹĺĻļĽľŁł")
pairsFor("N","ÑñŃńŅņŇň")
pairsFor("O","ÒòÓóÔôÕõÖöØøŌōŎŏŐőƠơỌọỎỏỐốỒồỔổỖỗỘộỚớỜờỞởỠỡỢợ")
pairsFor("OE","Œœ")
pairsFor("R","ŔŕŖŗŘř")
pairsFor("S","ŚśŜŝŞşŠšȘș")
pairsFor("T","ŢţŤťŦŧȚț")
pairsFor("TH","Þþ")
pairsFor("U","ÙùÚúÛûÜüŨũŪūŬŭŮůŰűŲųƯưỤụỦủỨứỪừỬửỮữỰự")
pairsFor("W","Ŵŵ")
pairsFor("Y","ÝýŸÿŶŷỲỳỴỵỶỷỸỹ")
pairsFor("Z","ŹźŻżŽž")
for base, letters in pairs({["Α"]="Άά",["Ε"]="Έέ",["Η"]="Ήή",["Ι"]="ΊίΪϊ",
    ["Ο"]="Όό",["Υ"]="ΎύΫϋ",["Ω"]="Ώώ",["Е"]="Ёё",["И"]="Йй"}) do
    pairsFor(base, letters, utf8.char(utf8.codepoint(base)+32))
end
plain["ΐ"], plain["ΰ"] = "ι", "υ"

-- Most polytonic Greek letters share a base per 16-codepoint block.
local greek = {"α","ε","η","ι","ο","υ","ω","", "α","η","ω","α","η","ι","υ","ω"}
local special = {[0x1fc8]="ε",[0x1fc9]="ε",[0x1fe4]="ρ",[0x1fe5]="ρ",[0x1fec]="ρ",
    [0x1ff8]="ο",[0x1ff9]="ο"}

local function convert(ch, fold, sensitive)
    local c = utf8.codepoint(ch)
    if c == 0x2019 or c == 0x2bc then return "'" end
    if c == 0xa0 or c == 0xab or c == 0xbb or c == 0xb7 or c == 0x37e
        or c == 0x5be or c == 0x5c0 or c == 0x5c3 or c == 0x60c or c == 0x61b
        or c == 0x61f or c == 0x6d4 or c == 0x964 or c == 0x965
        or c >= 0x2000 and c <= 0x206f or c >= 0x3000 and c <= 0x303f
        or c >= 0xff01 and c <= 0xff0f or c >= 0xff1a and c <= 0xff20 then return " " end
    if fold then
        if c >= 0x300 and c <= 0x36f or c >= 0x591 and c <= 0x5c7
            or c >= 0x64b and c <= 0x65f or c == 0x670 then return "" end
        if c >= 0x1f00 and c <= 0x1ffc then
            if c >= 0x1f70 and c < 0x1f7e then return greek[1+(c-0x1f70)//2] end
            local base = special[c] or greek[1+(c-0x1f00)//16]
            if sensitive and c%16 >= 8 and base ~= "" then return utf8.char(utf8.codepoint(base)-32) end
            return base
        end
        if plain[ch] then
            ch = plain[ch]
            c = utf8.codepoint(ch)
        end
    end
    -- Separate each character in continuous scripts. Preserve adjacency
    -- in queries so that 神造 cannot match the two characters out of order.
    if c >= 0x3040 and c <= 0x30ff or c >= 0x3400 and c <= 0x9fff
        or c >= 0xac00 and c <= 0xd7a3 or c >= 0x20000 and c <= 0x323af
        or c >= 0xe00 and c <= 0x109f or c >= 0x1780 and c <= 0x17ff then
        return "\1"..ch.."\2"
    end
    if not sensitive then
        if c >= 0x391 and c <= 0x3ab or c >= 0x410 and c <= 0x42f then return utf8.char(c+32) end
        if c >= 0x400 and c <= 0x40f then return utf8.char(c+80) end
        if c >= 0x531 and c <= 0x556 then return utf8.char(c+48) end
        if c >= 0x1f00 and c < 0x1fb0 and c%16 >= 8 and (c < 0x1f70 or c >= 0x1f80) then
            return utf8.char(c-8)
        end
        return lower[ch] or ch
    end
    return ch
end

local function units(text)
    local out = {}
    for token in text:gmatch(word) do out[#out+1] = token end
    return out
end

local function at(tokens, i, term, substring)
    for j, value in ipairs(term) do
        local token = tokens[i+j-1]
        if not token or token ~= value and not (substring and token:find(value,1,true)) then
            return false
        end
    end
    return true
end

function L.compile(query, options)
    options = options or {}
    local sensitive, fold = options.case_sensitive, options.diacritics ~= "exact"
    local any, phrase = options.words == "any", options.words == "phrase"
    local substring = options.match == "substring"
    local proximity = not any and not phrase and options.proximity
    local function normalizeChar(ch) return convert(ch, fold, sensitive) end
    local function normalize(text)
        if text:find("[\128-\255]") then text = text:gsub(letter, normalizeChar) end
        -- Preserve internal apostrophes (love's), not quotation marks.
        if text:find("'",1,true) then
            text = text:gsub("([%w\128-\255])'([%w\128-\255])","%1\4%2")
        end
        return sensitive and text or text:lower()
    end
    local function terms(text, list)
        local seen = {}
        for value in normalize(text):gsub("\2\1","\3"):gmatch(run) do
            if not seen[value] then
                list[#list+1] = units(value)
                seen[value] = true
            end
        end
    end
    local wanted, excluded = {}, {}
    if phrase then wanted[1] = units(normalize(query)) else terms(query,wanted) end
    if not wanted[1] or not wanted[1][1] then return function() return nil end end
    for _, text in ipairs(options.exclude or {}) do terms(text,excluded) end
    -- A one-word search can tally hits directly, without per-verse tables.
    if #wanted == 1 and #wanted[1] == 1 and #excluded == 0 then
        local term = wanted[1][1]
        return function(text)
            local normalized = normalize(text)
            if not normalized:find(term,1,true) then return nil end
            local count = 0
            for token in normalized:gmatch(word) do
                if token == term or substring and token:find(term,1,true) then count = count + 1 end
            end
            if count > 0 then return count end
            return nil
        end
    end
    local width = 0
    for _, term in ipairs(wanted) do width = width + #term end
    return function(text)
        local normalized = normalize(text)
        if not any and not normalized:find(wanted[1][1],1,true) then return nil end
        local tokens, last, found, hits, close = units(normalized), {}, 0, 0, not proximity
        for i = 1, #tokens do
            for _, term in ipairs(excluded) do
                if at(tokens,i,term,substring) then return nil end
            end
            for k, term in ipairs(wanted) do
                if at(tokens,i,term,substring) then
                    if not last[k] then found = found + 1 end
                    last[k], hits = i, hits + 1
                    -- Most recent occurrence per term gives the narrowest
                    -- covering window ending here. Order is unrestricted.
                    if not close and found == #wanted then
                        local first = i
                        for _, pos in ipairs(last) do first = math.min(first,pos) end
                        close = i + #term - first - width <= proximity
                    end
                end
            end
        end
        if close and found >= (any and 1 or #wanted) then return hits end
        return nil
    end
end

return L
