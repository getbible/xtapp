-- The host owns the installed-font list. It ends this session when the
-- system page opens and starts a new one after a font has been chosen.
local Fonts = require("domain.fonts")
local N = require("navigation")
local T = require("domain.i18n").t
local Menu = {}
local function setupInstructions()
    return T("Add a .ttf file to the fonts/ folder on your card. Choose the font in Apps → Settings → Font. In Studio, upload it in preview settings.")
end

local function available(ctx)
    return ctx.system and ctx.system:can_open("settings.font")
end

local function current(ctx)
    return Fonts.get(ctx, Fonts.pixels(ctx,ctx.state.size or 24)).name
end

local function open(ctx, edition)
    if available(ctx) then
        ctx.state.fontRequest = edition
        local _, err = ctx.system:open("settings.font")
        if not err then return end
        ctx.state.fontRequest = nil
    end
    Menu.help(ctx)
end

-- Read only the small, trusted package index. No network requests are
-- made when opening or filtering the translation list.
function Menu.sources(ctx)
    if not (ctx.files and ctx.files.folder) then return end
    local bytes = ctx.package:read("fonts.json")
    local list = bytes and ctx.json:decode(bytes)
    if not list or #list == 0 then return end
    local folder = ctx.files:folder("Fonts")
    if not folder then return end
    local sources = {}
    for _,font in ipairs(list) do
        -- One card lookup per font, even when many editions share it. This
        -- is only a label hint. Installation checks the entire file.
        font.present = folder:size(font.name) == font.bytes
        for _,lang in ipairs(font.languages) do sources[lang] = font end
    end
    return sources
end

local function activate(ctx, tr, font)
    local download = require("domain.font_download")
    N.reading(font.name,function(done,progress)
        download.install(ctx,font,function(name,err)
            -- Studio's simulated card may have no writable Fonts folder.
            -- Offer setup with the exact file rather than a storage error.
            if err == "not_supported" then return done(false) end
            done(name,err)
        end,function(bytes,total)
            progress(T("Loading") .. "…  " .. math.floor(100.0*bytes/total) .. "%")
        end)
    end,function(name)
        if not name then
            return N.text(T("Font"),tr:upper(),font.name .. "\n\n" .. setupInstructions(),
                {label=T("Download font"),run=function() N.link(T("Download font"),font.url) end})
        end
        -- Only a user action can leave the app for the system picker.
        local action = available(ctx) and {label=T("Font"),run=function() open(ctx,tr) end}
        N.text(T("Font"),tr:upper(),T("Choose {font} in the system font list.",{font=name}),action)
    end,download.cancel)
end

local function actionFor(ctx, tr, font)
    local size = string.format("%.1f MiB",font.bytes / 1048576)
    if font.bytes < 104858 then size = ((font.bytes+1023)//1024) .. " KiB" end
    return {label=font.present and T("Font") or T("Download font"),
        detail=font.present and font.name or size,run=function() activate(ctx,tr,font) end}
end

function Menu.offer(ctx, sources, edition)
    local font = sources[Fonts.script(ctx,edition.id)]
    if not font then return end
    local action = actionFor(ctx,edition.id,font)
    -- A title in the target script can itself require the missing font.
    local name = edition.name
    if name:find("[^ -~]") then name = edition.id:upper() end
    if edition.language ~= "" and not edition.language:find("[^ -~]") and edition.language ~= name then
        name = name .. "  •  " .. edition.language
    end
    return {label=name,detail=action.label .. "  •  " .. action.detail,run=action.run}
end

function Menu.help(ctx, edition)
    local action
    if edition then
        local sources = Menu.sources(ctx)
        local font = sources and sources[Fonts.script(ctx,edition)]
        if font then
            action = actionFor(ctx,edition,font)
            local hint = T("Choose {font} in the system font list.",{font=font.name})
            if not font.present then hint = action.detail .. "\n\n" .. hint end
            return N.text(T("Font"),edition:upper(),hint,action)
        end
        if available(ctx) then action = {label=T("Font"),run=function() open(ctx,edition) end} end
    end
    local title = edition and edition:upper() or "GetBible"
    local name = current(ctx)
    N.text(T("Font"), name and (title .. "  •  " .. name) or title,
        T("Only translations supported by your fonts are shown.") .. "\n\n" ..
        setupInstructions(),action)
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
