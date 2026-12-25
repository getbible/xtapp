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

-- First launch only. Each edition covers the 66 standard books. Choose
-- the oldest complete text, not the date of the latest module update.
-- XTApp distinguishes the two Chinese scripts by region.
local defaults = {
    zh="cus", ["zh-TW"]="cut", en="kjv", ja="japbungo", ko="korean",
    tr="turkish", de="luther1545", fr="martin", es="sse", it="giovanni",
    pt="almeida", nl="statenvertaling", ru="synodal", pl="polgdanska",
    cs="bkr", hu="karoli", vi="vietnamese", th="thai", el="moderngreek",
    sv="swekarlxii1873",
}

function Edition.first(ctx)
    local tr = ctx.i18n and defaults[ctx.i18n.locale]
    return Edition.readable(ctx, tr) and tr or "kjv"
end

function Edition.favorite(ctx)
    local verse = ctx.state.favorite
    if type(verse) == "table" and Edition.readable(ctx, verse.tr) then return verse end
end

return Edition
