-- Explicit downloads are independent of the fixed-size recent-answer cache.
local N = require("navigation")
local I = require("domain.i18n")
local T = I.t
local Store = require("domain.commentary_store")
local Menu = {}
local active

function Menu.cancel()
    if active then
        active = nil
        Store.cancel()
    end
end

local function online(ctx)
    return not ctx.state.offline and ctx.net ~= nil
end

-- The catalogue reports uncompressed source sizes. Actual card usage and
-- transfers (especially when resuming) may be smaller.
local function estimate(bytes)
    if not bytes or bytes <= 0 then return "" end
    if bytes < 1000000 then return string.format("~%.0f kB",bytes/1000) end
    return string.format("~%.1f MB",bytes/1000000)
end

local function download(ctx, modules, title, bytes)
    local detail = T("Keep the app open") .. "  •  Wi-Fi"
    if bytes then detail = estimate(bytes) .. "  •  " .. detail end
    N.confirm(title,detail,function()
        if not online(ctx) then return N.error("Unavailable offline") end
        N.wait(title,function(done,progress)
            local task = {}
            active = task
            local function start(i)
                if active ~= task then return end
                local module = modules[i]
                if not module then
                    active = nil
                    return done({})
                end
                local name = (#modules > 1 and i .. "/" .. #modules .. "  " or "") .. module.name
                progress(name .. "\n\n" .. T("Keep the app open"))
                Store.download(ctx,module,function(ok,err)
                    if active ~= task then return end
                    if not ok then
                        active = nil
                        return done({failed=module.name,error=err})
                    end
                    start(i+1)
                end,function(book,total,chapter,chapters)
                    if active ~= task then return end
                    local counts = T("Books") .. "  " .. book .. "/" .. total
                    if chapter and chapters then
                        counts = counts .. "\n" .. T("Chapters") .. "  " .. chapter .. "/" .. chapters
                    end
                    progress(name .. "\n\n" .. counts .. "\n\n" .. T("Keep the app open"))
                end,i > 1,i < #modules)
            end
            start(1)
        end,function(result)
            if result.failed then
                local reason = I.error(result.error,"Download failed")
                if reason == T("Download failed") then reason = T("Try again") end
                return N.text(result.failed,T("Download failed"),reason)
            end
            local names = {}
            for i,module in ipairs(modules) do names[i] = module.name end
            N.text(T("Download complete"),T("Available offline"),table.concat(names,"\n"))
        end,Menu.cancel)
    end)
end

local function status(saved)
    if saved.complete then return T("Available offline") end
    return T("Books") .. "  " .. saved.books .. "/" .. saved.total
end

local function manage(ctx,module)
    local saved = Store.status(ctx,module.id)
    local function get()
        download(ctx,{module},module.name,module.bytes)
    end
    if not saved then return get() end
    local page = N.menu(module.name,"",{})
    local function refresh()
        local state = Store.status(ctx,module.id)
        if not state then return N.back() end
        local items = {}
        if online(ctx) then
            items[1] = {label=state.complete and T("Refresh") or T("Download"),
                detail=estimate(module.bytes), run=get}
        end
        items[#items+1] = {label=T("Remove download"),detail=module.name,run=function()
            N.confirm(T("Remove download"),module.name,function()
                local ok,err = Store.remove(ctx,module.id)
                if not ok then return N.error(err) end
                N.back()
            end)
        end}
        page.items,page.subtitle = items,status(state)
    end
    page.onReturn,page.onResume = refresh,refresh
    refresh()
end

-- Offer the same opt-in queue from Favorites and Downloads. Preserve the
-- chosen row when adding or removing the batch action changes row numbers.
function Menu.open(ctx,modules,editing)
    local page = N.menu(editing and T("Favorites") or T("Downloads"),T("Commentary"),{})
    local favorites = ctx.state.favoriteCommentaries or {}
    local function refresh()
        ctx.budget:extend()
        local selected = page.items[page.index]
        local items, others, pending = {}, {}, {}
        local available, total = online(ctx), 0.0
        for _,module in ipairs(modules) do
            local favorite = favorites[module.id]
            local saved = (not editing or favorite) and Store.status(ctx,module.id)
            if available and favorite and not (saved and saved.complete) then
                pending[#pending+1] = module
                total = total and module.bytes and total + module.bytes or nil
            end
            local item = {id=module.id,label=(favorite and "★  " or "") .. module.name}
            if editing then
                item.detail = favorite and T("Remove from favorites") or T("Add to favorites")
                if saved then item.detail = item.detail .. "  •  " .. status(saved) end
                item.run = function()
                    if favorites[module.id] then favorites[module.id] = nil
                    else favorites[module.id] = module.name end
                    ctx.state.favoriteCommentaries = favorites
                    refresh()
                    ctx:invalidate()
                end
                items[#items+1] = item
            elseif available or saved then
                item.detail = saved and status(saved) or T("Download")
                if module.bytes then item.detail = item.detail .. "  •  " .. estimate(module.bytes) end
                item.detail = item.detail .. "  •  " .. module.language
                item.run = function() manage(ctx,module) end
                local group = favorite and items or others
                group[#group+1] = item
            end
        end
        for _,item in ipairs(others) do items[#items+1] = item end
        if #pending > 0 then
            local title = T("Download") .. "  •  " .. T("Favorites")
            table.insert(items,1,{label=title,detail=#pending .. (total and "  •  " .. estimate(total) or ""),
                run=function() download(ctx,pending,title,total) end})
        end
        if #items == 0 then items[1] = {label=T("Nothing saved yet"),detail=T("Unavailable offline")} end
        if selected and selected.id then
            for i,item in ipairs(items) do if item.id == selected.id then page.index = i end end
        end
        page.items = items
    end
    page.onReturn,page.onResume = refresh,refresh
    refresh()
end

return Menu
