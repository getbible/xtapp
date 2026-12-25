-- XTApp 2.40 cannot lay out right-to-left Scripture. The live v2 index
-- supplies direction. Older card catalogues, notes and saved positions
-- only carry the edition ID, so keep the six known RTL IDs here as well.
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

-- The lock screen can run before the updated reader has opened once.
-- Leave the saved favourite intact in case support becomes available.
function Edition.selected(state)
    return Edition.supported(state.translation) and state.translation or "kjv"
end

function Edition.favorite(state)
    local verse = state.favorite
    if type(verse) == "table" and Edition.supported(verse.tr) then return verse end
end

return Edition
