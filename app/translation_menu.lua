-- The normal list remains immediately readable. The additional list and
-- search also offer editions for which we can supply a missing font.
local Edition = require("domain.edition")
local FontMenu = require("font_menu")
local N = require("navigation")
local T = require("domain.i18n").t
local Menu = {}

function Menu.show(ctx, rows, selectEdition, filter, retry)
    local items = {{label=T("Search translations"),detail=T("Language") .. "  •  KJV, AOV, …",run=function()
        N.ask(T("Search"), "", 64, function(q)
            if filter then N.back() end
            Menu.show(ctx,rows,selectEdition,q:lower())
        end)
    end}}
    local sources = FontMenu.sources(ctx)
    local extra = {}
    for _,t in ipairs(rows) do
        local desc = t.id:upper() .. (t.language ~= "" and "  •  " .. t.language or "")
        if not filter or (t.name .. " " .. desc):lower():find(filter,1,true) then
            if Edition.readable(ctx,t.id) then
                items[#items+1] = {label=t.name,detail=desc,tr=t.id,
                    run=function() selectEdition(t,desc) end}
            elseif sources and Edition.supported(t.id) then
                local option = FontMenu.offer(ctx,sources,t)
                if option then extra[#extra+1] = option end
            end
        end
    end
    local count = #items-1
    if #extra > 0 then
        if filter then
            for _,option in ipairs(extra) do items[#items+1] = option end
            count = count + #extra
        else
            table.insert(items,2,{label=T("More translations"), detail=T("Font") .. "  •  " .. #extra,
                run=function() N.menu(T("More translations"),T("Font"),extra) end})
        end
    end
    if count == 0 and filter then
        return N.text(T("Translations"),T("No results"),
            T("Only translations supported by your fonts are shown."),FontMenu.entry(ctx))
    end
    if retry then items[#items+1] = retry end
    items[#items+1] = FontMenu.entry(ctx,true)
    N.menu(T("Translations"),count .. "  •  " .. ctx.state.translation:upper(),items)
end

return Menu
