-- Exercise the same package loader and public lifecycle as a device. No
-- translator, Flutter checkout or network connection is needed in CI.
package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
local json = require("tests.json")
local I = require("domain.i18n")
local ctx, g = Support.new()

local file = assert(io.open("scripts/ui-keys.json", "rb"))
local keys = json.decode(file:read("a"))
file:close()
local aliases = json.decode(assert(ctx.package:read("languages.json")))
local function set(words)
    local values = {}
    for item in words:gmatch("%S+") do values[item] = true end
    return values
end
local english = set("en br ch chr enm eo eu gd gv la mn nd pon pot sn tlh tpi")
local rtl = set("ar cop hbo he prs syr")
local keyboards = {} -- ctx.input:text titles are limited to 64 UTF-8 bytes.
for _, title in ipairs({"Find a book", "Search translations", "Search", "Online search",
                        "Note", "Edit note", "Dictionary", "New topic", "Rename topic", "Exclude words", "Results"}) do keyboards[title] = true end
local labels = {}
for _, key in ipairs(keys) do
    assert(not labels[key], "Duplicate UI key: " .. key)
    labels[key] = true
end
local function placeholders(text)
    local list = {}
    for name in text:gmatch("{([%w]+)}") do list[#list + 1] = name end
    table.sort(list)
    return table.concat(list, ",")
end

local checked, packs, fallbacks, blocked = {}, 0, 0, 0
for id, code in pairs(aliases) do
    assert(I.select(ctx, id) == code, id)
    if not checked[code] then
        checked[code] = true
        local raw = ctx.package:read("ui-" .. code .. ".json")
        local pack = raw and json.decode(raw)
        if english[code] then
            assert(not pack, "Unexpected pack for English fallback " .. code)
            fallbacks = fallbacks + 1
        else
            assert(pack, "No packaged catalogue for " .. code)
            for key in pairs(pack) do assert(labels[key], "Unknown key: " .. key) end
            packs = packs + 1
            if rtl[code] then blocked = blocked + 1 end
        end
        for _, key in ipairs(keys) do
            local hint = code .. " / " .. key
            if pack then
                local value = pack[key]
                assert(type(value) == "string" and utf8.len(value) and value:find("%S"), hint)
                assert(placeholders(value) == placeholders(key), "Changed placeholder " .. hint)
            end
            local visible = pack and not rtl[code] and pack[key] or key
            assert(I.t(key) == visible, "Wrong UI text for " .. hint)
            if keyboards[key] then
                local _, err = ctx.input:text({title=visible}, function() end)
                assert(not err and ctx.input.prompt, "Invalid input title " .. hint)
                ctx.input:answer(nil)
            end
        end
        -- Source text inserted into a template cannot trigger another substitution.
        local interpolated = I.t("Verse {verse}", {verse="16% {verse}"})
        assert(interpolated:find("16% {verse}", 1, true), code)
    end
end
assert(packs == 52 and fallbacks == 17 and blocked == 6)
assert(aliases.aov == "af" and aliases.kjv == "en" and aliases.mal1910 == "mlf")
assert(I.select(ctx, "unknown") == "en" and I.t("Language") == "Language")
I.register(ctx, {{id="extra", lang="de"}})
assert(I.select(ctx, "extra") == "de" and I.t("Books and chapters") == "Bücher und Kapitel")
assert(I.t("An unknown label") == "An unknown label")
assert(ctx.requests == 0)

-- Open a Bible via the actual translation menu. Exercise language changes,
-- local private text, and a restart with the downloaded chapter offline.
dofile("app/index.lua")
local function render(expected)
    ctx:drain()
    on_draw(ctx, g)
    local text = table.concat(g.texts, "\n")
    if expected then assert(text:find(expected, 1, true), "Missing " .. expected .. " in " .. text) end
    return text
end
local function key(name, expected)
    assert(on_input(ctx, {type="key", key=name, phase=name=="back" and "up" or "down"}))
    return render(expected)
end
local function selectRow(n, expected)
    for _ = 2, n do key("down") end
    return key("ok", expected)
end
local function api(path, value)
    ctx.responses["https://api.getbible.net/v2/" .. path .. ".json"] = json.encode(value)
end
ctx.responses["https://api.getbible.net/v2/translations.txt"] = "abbreviation\ttranslation\tlanguage\tsha\n" ..
    "kjv\tKing James Version\tEnglish\tabc123\naov\tAfrikaanse Ou Vertaling\tAfrikaans\tdef456\n"
for id, book in pairs({kjv="John", aov="Johannes"}) do
    api(id .. "/books", {["43"]={nr=43, abbreviation=id, name=book}})
    api(id .. "/43/chapters", {["3"]={abbreviation=id, book_nr=43, chapter=3}})
end
local source = "Notes • {verse}"
api("aov/43/3", {abbreviation="aov", book_nr=43, chapter=3, verses={{verse=1, text=source}}})
on_load(ctx)
render("John 3")
key("back", "Books and chapters")
selectRow(3, "Search translations")
selectRow(2, "Afrikaanse Ou Vertaling")
selectRow(1, "Johannes 3")
assert(render(source):find("AOV", 1, true))
key("ok", "Boekmerk vers")
selectRow(2)
assert(ctx.input.prompt.title == "Nota")
local note = "Dictionary {verse} • 100%"
ctx.input:answer(note)
render(source)
on_leave()
assert(ctx.state.last.lang == "af" and ctx.state.last.tr == "aov")
local before = ctx.requests
ctx.state.offline = true
on_load(ctx)
render("Johannes 3")
key("back", "Boeke en hoofstukke")
selectRow(6, note)
assert(ctx.requests == before, "Reload or localized notes used the network")
key("back", "Vertalings")
key("back", "Johannes 3")
ctx.state.offline = false
key("back")
selectRow(3, "Soek vertalings")
selectRow(3, "Maak oop")
selectRow(1, "John 3")
key("back", "Books and chapters")
selectRow(6, note)
assert(I.t("Study") == "Study")
print("Localization passed for 52 UI packs, English fallbacks, offline AOV and KJV switching")
