-- Catalogue entries use the Bible's own language code. The packaged map
-- lets bookmarks and downloaded chapters restore their UI without Wi-Fi.
local I = {}
local languages, messages, current
local rtl = {ar=true, he=true, hbo=true, cop=true, syr=true, prs=true}

local function read(ctx, name)
    local raw = ctx.package:read(name)
    local data = raw and ctx.json:decode(raw)
    if type(data) == "table" then return data end
end

local function catalogue(ctx)
    if not languages then languages = read(ctx, "languages.json") or {} end
    return languages
end

function I.register(ctx, rows)
    local map = catalogue(ctx)
    local codes = {English="en"}
    -- The compact v2 list has language names, not codes. A new edition
    -- may share the script of an existing edition. Never guess between
    -- different scripts of the same language (e.g. Simplified/Traditional).
    for _, row in ipairs(rows) do
        -- A stale language saved with a reading position must not replace
        -- the known script for this edition and bypass the font check.
        if not map[row.id] and type(row.lang) == "string" and #row.lang <= 16
            and row.lang:match("^[a-zA-Z%-]+$") then
            map[row.id] = row.lang
        end
        local name, code = row.language, map[row.id]
        if name and name ~= "" and code then
            if codes[name] == nil then codes[name] = code
            elseif codes[name] ~= code then codes[name] = false end
        end
    end
    for _, row in ipairs(rows) do
        if not map[row.id] and codes[row.language] then map[row.id] = codes[row.language] end
    end
end

function I.language(ctx, tr)
    return catalogue(ctx)[tr]
end

function I.select(ctx, tr, lang)
    local code = lang or I.language(ctx, tr) or "en"
    if code ~= current then
        current, messages = code, nil
        -- API 2.40 rejects right-to-left runs in text_box. Keep navigation
        -- usable in English on these editions even with a translated pack.
        if code ~= "en" and not rtl[code] and code:match("^[a-zA-Z%-]+$") then
            messages = read(ctx, "ui-" .. code .. ".json")
        end
    end
    return code
end

function I.t(key, args)
    local text = messages and messages[key] or key
    if not args then return text end
    return (text:gsub("{(%w+)}", function(name) return tostring(args[name]) end))
end

-- Service errors are developer diagnostics. Translate the reason for the user
-- and keep any server response, file name or input out of the catalogue.
function I.error(message, fallback)
    local raw = tostring(message or "")
    if raw:find("no_network",1,true) then return I.t("Unavailable offline") end
    if raw:find("io_error",1,true) or raw:find("timeout",1,true) then
        local ref = raw:match("^(.-) • ")
        local reason = raw:find("Save failed",1,true) and I.t("Unable to save") or I.t("Download failed")
        return (ref and ref .. "\n" or "") .. reason .. "\n\n" .. I.t("Try again")
    end
    if not messages and raw ~= "" then return raw end
    if messages and messages[raw] then return messages[raw] end
    local s = raw:lower()
    if s:find("save") or s:find("storage") or s:find("limit_exceeded") then return I.t("Unable to save") end
    if s:find("offline") or s:find("not cached") then return I.t("Unavailable offline") end
    if s:find("daily") then return I.t("Today’s Scripture could not be loaded.") end
    if s:find("no entry") or s:find("no exact") or s:find("no definition") or s:find("no commentary") then
        return I.t("No entry found")
    end
    if s:find("download") or s:find("http") then return I.t("Download failed") end
    return I.t(fallback or "The passage could not be loaded.")
end

return I
