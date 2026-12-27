-- A pending operation owns its screen. Switching away invalidates late callbacks.
local V = require("view")
local I = require("domain.i18n")
local T = I.t
local N = {}
local ctx, current

-- A background notice may use the single network slot while reading.
-- Leave it running across taps and menu moves until another load needs it.
function N.stopBackground()
    if N.background then N.background(); N.background = nil end
end

function N.init(context)
    N.cancelReading()
    N.stopBackground()
    ctx, current = context, nil
end

function N.show(screen)
    if current and current.onHide then current.onHide() end
    current = screen
    ctx:invalidate()
    return screen
end

function N.back()
    local old = current
    if not old.parent then return end
    N.show(old.parent)
    if old.cancel then old.cancel() end
    if current.onReturn then current.onReturn() end
end

function N.menu(title, subtitle, items, index)
    return N.show({kind="menu", title=title, subtitle=subtitle, items=items, index=index or 1, parent=current})
end

function N.grid(title, subtitle, items, index, numeric)
    return N.show({kind="grid", title=title, subtitle=subtitle, items=items, index=index or 1,
        numeric=numeric, parent=current})
end

function N.text(title, subtitle, text, action)
    return N.show({kind="text", title=title, subtitle=subtitle, text=text, action=action,
        size=ctx.state.size, parent=current})
end

-- Generate a scannable link locally. The reader never requests the URL.
function N.link(title, url)
    local size = math.min(ctx.screen.width, ctx.screen.height) // 2
    local code = ctx.qr and ctx.qr:encode(url, {size=size})
    if not code then return N.text(title, "getBible", url) end
    N.show({kind="link", title=title, subtitle=T("Scan with your phone"), url=url,
        code=code, parent=current, cancel=function() code:release() end})
end

function N.preview(verse)
    N.show({kind="preview", parent=current, verse=verse})
end

function N.error(message, fallback)
    N.text("getBible", T("Error"), I.error(message, fallback))
end

function N.confirm(title, detail, action, cancelled)
    local page
    page = N.menu(title, detail, {
        {label=T("Cancel"), run=N.back},
        {label=T("Confirm"), run=function()
            page.cancel = nil
            N.back()
            action()
        end}
    })
    -- Hardware Back and tapping Cancel must restore the same draft.
    page.cancel = cancelled
end

function N.ask(title, initial, bytes, done, allowEmpty)
    local _, err = ctx.input:text({title=title, text=initial or "", max_bytes=bytes}, function(_, value)
        if value then
            value = value:match("^%s*(.-)%s*$")
            if allowEmpty or value ~= "" then done(value) end
        end
    end)
    if err then N.error(err) end
end

local function stopAnimation(screen)
    if screen.timer then screen.timer:cancel(); screen.timer = nil end
end

local function wait(active, start, success)
    local function finish(result, err, cached, extra)
        if current ~= active then return end
        stopAnimation(active)
        current = active.parent
        ctx:invalidate()
        if result == nil then return (active.failure or N.error)(err) end
        success(result, cached, extra)
        if err then N.error(err) end
    end
    local function progress(message)
        if current ~= active then return end
        active.text = message
        ctx:invalidate()
    end
    start(finish, progress)
end

function N.wait(title, start, success, cancel)
    N.stopBackground()
    local active = N.text(title, T("Back") .. " • " .. T("Cancel"), T("Loading") .. "…")
    active.cancel = cancel
    wait(active, start, success)
end

function N.cancelReading()
    if current and current.kind == "loading" then
        local old = current
        current = old.parent
        old.cancel()
    end
end

-- A card hit can complete in start(). Only paint and schedule a page turn
-- once we know the reader is still waiting. A busy timer queue leaves a
-- static, fully usable screen with the same Back behavior.
function N.reading(title, start, success, cancel, titleTr, failure)
    N.cancelReading()
    N.stopBackground()
    local active = {kind="loading", title=title, titleTr=titleTr, text=T("Loading") .. "…", parent=current, frame=0}
    active.failure = failure
    active.cancel = function()
        stopAnimation(active)
        if cancel then cancel() end
    end
    current = active
    wait(active, start, success)
    local function tick()
        if current ~= active then return end
        active.frame = active.frame + 1
        active.timer = ctx:after(300,tick)
        ctx:invalidate()
    end
    tick()
end

function N.resume()
    if current.onResume then current.onResume() end
    ctx:invalidate()
end

function N.draw(g)
    if current.kind == "preview" then return require("domain.wallpaper").draw(ctx, g, current.verse) end
    V.draw(ctx, g, current)
    -- The renderer knows the page size after measuring the device fonts.
    -- Lists may schedule a deferred fetch for just these visible rows.
    if current.onVisible then current.onVisible(current._layout.first,current._layout.last) end
end

function N.input(ev)
    if current.kind == "preview" then
        if (ev.type == "pointer" and ev.phase == "up")
            or (ev.type == "key" and ev.phase == "up" and ev.key == "back")
            or (ev.type == "key" and ev.phase == "down" and ev.key == "ok") then
            N.back()
        end
        return true
    end
    local action, index = V.input(ctx, ev, current)
    if action == "back" then N.back()
    elseif action == "action" and current.action then current.action.run()
    elseif action == "alternate" then current.action.alternate.run()
    elseif action == "reference" then current.preview(current.links[index].ref)
    elseif (current.kind == "menu" or current.kind == "grid") and action == "select" then
        local item = current.items[index or current.index]
        if item and item.run then item.run() end
    elseif current.kind == "reader" and current.handle then
        current.handle(action)
    end
    return action ~= nil
end

return N
