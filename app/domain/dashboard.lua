-- Dynamic Desk renders a static snapshot while the app is closed. Tapping
-- anywhere opens the reader through its normal daily / last-position path.
local Dashboard = {}

-- A widget has a 4096-byte JSON limit and fits at most eight lines. Leave
-- room for JSON escaping and let the host wrap the text at its own width.
local function excerpt(value, limit)
    if #value > limit then
        local boundary = utf8.offset(value,0,limit + 1)
        value = value:sub(1,boundary - 1) .. "…"
    end
    return (value:gsub("[%c%s]+"," "))
end

function Dashboard.publish(ctx,reader)
    -- A new reader can publish the bundled passage offline. When a
    -- saved position cannot be restored, keep the existing tile instead.
    if not ctx.widget or (reader.fallback and not reader.fallback.pendingDaily) then return end
    local verse = reader.verses[reader.index]
    local icon = ctx.package:image("getbible")
    if not icon or not verse then return end

    -- Only public Scripture belongs on the desk. Never serialize the
    -- decorated verse record, which can also contain notes and bookmarks.
    return ctx.widget:publish("bible", {
        images = {bible=icon},
        reference = excerpt(reader.name,128) .. " " .. reader.ch .. ":" .. verse.id,
        edition = reader.tr:upper(),
        verse = excerpt(verse.text,1200)
    })
end

return Dashboard
