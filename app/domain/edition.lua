-- XTApp 2.40 cannot lay out right-to-left Scripture. The live v2 index
-- supplies direction. Older card catalogues, notes and saved positions
-- only carry the edition ID, so keep the six known RTL IDs here as well.
local Fonts = require("domain.fonts")
local Edition = {}
local rtl = {
    aleppo=true, arabicsv=true, codex=true, dari=true, modernhebrew=true, peshitta=true
}

function Edition.valid(id)
    return type(id) == "string" and #id <= 64 and id:match("^[a-z0-9_%-]+$") ~= nil
end

function Edition.supported(id, direction)
    return Edition.valid(id) and not rtl[id]
        and (direction == nil or (type(direction) == "string" and direction:lower() == "ltr"))
end

-- Unlike direction, font coverage changes between sessions. Never use it
-- when writing the shared edition catalogue or invalidating cached books.
function Edition.readable(ctx, id)
    return Edition.supported(id) and Fonts.supports(ctx, id)
end

function Edition.selected(ctx)
    local tr = ctx.state.translation
    return Edition.readable(ctx, tr) and tr or "kjv"
end

function Edition.favorite(ctx)
    local verse = ctx.state.favorite
    if type(verse) == "table" and Edition.readable(ctx, verse.tr) then return verse end
end

return Edition
