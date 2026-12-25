-- The host owns the installed-font list. It ends this session when the
-- system page opens and starts a new one after a font has been chosen.
local Fonts = require("domain.fonts")
local N = require("navigation")
local T = require("domain.i18n").t
local Menu = {}

local function available(ctx)
    return ctx.system and ctx.system:can_open("settings.font")
end

local function current(ctx)
    return Fonts.get(ctx, Fonts.pixels(ctx,ctx.state.size or 24)).name
end

local function open(ctx)
    if available(ctx) then
        local _, err = ctx.system:open("settings.font")
        if not err then return end
    end
    Menu.help(ctx)
end

function Menu.help(ctx, edition)
    local action
    if edition and available(ctx) then
        action = {label=T("Font"),run=function() open(ctx) end}
    end
    local title = edition and edition:upper() or "GetBible"
    local name = current(ctx)
    N.text(T("Font"), name and (title .. "  •  " .. name) or title,
        T("Only translations supported by your fonts are shown.") .. "\n\n" ..
        T("Add a .ttf file to the fonts/ folder on your card. Choose the font in Apps → Settings → Font. In Studio, upload it in preview settings."),action)
end

function Menu.size(ctx, reader, resume)
    local options = {}
    local sizes = {20,24,30,36}
    for i, name in ipairs({T("Small"),T("Medium"),T("Large"),T("Very large")}) do
        local px = sizes[i]
        options[i] = {label=name,run=function()
            if not Fonts.supports(ctx,reader.tr,px) then return Menu.help(ctx,reader.tr) end
            ctx.state.size = px
            resume()
        end}
    end
    N.menu(T("Text size"),reader.title,options)
end

function Menu.entry(ctx, catalogue)
    return {
        label = T("Font"),
        detail = catalogue and T("Only translations supported by your fonts are shown.") or current(ctx),
        run = function() open(ctx) end
    }
end

return Menu
