-- Share only the public coordinates. Verse text, local titles, notes and
-- bookmark records never enter the URL or leave the reader.
local N = require("navigation")
local T = require("domain.i18n").t
local Share = {}

-- Group consecutive IDs, not adjacent rows. An edition may omit a verse.
local function ranges(ids)
    local parts, i = {}, 1
    while i <= #ids do
        local first = ids[i]
        while ids[i+1] == ids[i] + 1 do i = i + 1 end
        parts[#parts+1] = first == ids[i] and tostring(first) or first .. "-" .. ids[i]
        i = i + 1
    end
    return table.concat(parts, ",")
end

function Share.open(ctx, reader)
    local start, verses = reader.index, reader.verses
    local current = verses[start].id
    local chapter = reader.name .. " " .. reader.ch
    local reference = chapter .. ":" .. current
    local function share(ids)
        if #ids == 0 then return N.text(T("Share"), chapter, T("Select a verse")) end
        local names = ctx.json:decode(ctx.package:read("book-names.json"))
        local book = names[tonumber(reader.book)] or reader.book
        local base = "https://getbible.life/" .. ctx.url:encode(reader.tr) .. "/" ..
            ctx.url:encode(book) .. "/" .. reader.ch .. "/"
        local list = ranges(ids)
        local title = chapter .. ":" .. list .. "  •  " .. reader.tr:upper()
        -- The Joomla router accepts a number or a segment containing a
        -- hyphen. The verse parser then expands each comma-separated range.
        if #ids > 1 and not list:find("-",1,true) then list = ids[1] .. "-" .. list end
        N.link(title, base .. list)
    end

    local function selectVerses(range)
        local items, page = {}, nil
        local function selected()
            local ids = {}
            for i, item in ipairs(items) do
                if item.checked then ids[#ids+1] = verses[i].id end
            end
            return ids
        end
        local function update()
            local ids = selected()
            page.action.label = #ids == 0 and T("Select a verse") or T("Share") .. "  •  " .. ranges(ids)
            ctx:invalidate()
        end
        for i, verse in ipairs(verses) do
            local item = {label=tostring(verse.id), checked=i == start}
            item.run = function()
                if range then
                    local ids = {}
                    for j=math.min(i,start),math.max(i,start) do ids[#ids+1] = verses[j].id end
                    return share(ids)
                end
                item.checked = not item.checked
                update()
            end
            items[i] = item
        end
        local title = range and T("Verse range") or T("Select verses")
        local subtitle = range and reference .. "–…" or chapter .. "  •  " .. reader.tr:upper()
        page = N.grid(title, subtitle, items, start, true)
        if not range then
            page.action = {run=function() share(selected()) end}
            update()
        end
    end

    local items = {{label=reference, detail=reader.tr:upper(), run=function() share({current}) end}}
    if #verses > 1 then
        items[2] = {label=T("Verse range"), detail=reference .. "–…", run=function() selectVerses(true) end}
        items[3] = {label=T("Select verses"), detail=chapter, run=function() selectVerses(false) end}
    end
    N.menu(T("Share"), "getbible.life", items)
end

return Share
