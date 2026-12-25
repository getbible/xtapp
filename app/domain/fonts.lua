-- XTApp picks a TTF by checking a short sample against the Apps font and
-- then the reader font. Without a sample it checks the OS language instead.
local I = require("domain.i18n")
local Fonts = {}

-- Representative letters from the v2 texts. Match the edition, not the
-- modern language of its menus (e.g. Gothic Scripture has German menus).
-- Ordinary Latin text can use the device's built-in fonts without a TTF.
local latin = "Aa"
local samples = {
    af="Eêéë", br="Hñùê", ch=latin, chr="ᎠᏍᎦᏯᎩ", cop="ⲉⲛⲟⲁϥϩ",
    cs="Běžířšů", cu="Бжчяк", da="Møæ", de="Aäöüß", el="θεόςάί",
    en=latin, enm=latin, eo="Eĉĝŭĵ", es="Aíóñá", et="Oõäöü", eu="Cçáé",
    fi="Säö", fr="Méèàêçœ", gd=latin, got="𐌰𐌹𐌽𐍃𐌸", grc="θεοςω", gv=latin,
    hr="Bčšžđć", hu="Vőűéö", hy="Եաորէ", it="Oèòàùì", ja="神世のはイエ",
    ko="하나님세상시편여호와이전다음", la="Dæ", lt="Bėšįžųūą", lv="Bāīēņļķš", mg="Aôà", mi="Hō",
    mlf="നകതവളൻ", mn="Жүөэ", my="သကငမတ", nb="Oøåæ", nd=latin, nl="Eijë",
    nn="Oøåæ", pl="Błżęśóćą", pon=latin, pot=latin, ppk=latin, pt="Aãéçê",
    rmq="Tóéáñ", ro="Îăşîţâ", ru="Бжячы", sn=latin, sq="Mëç", sr="Бђјљњћ",
    sv="Mäöå", sw=latin, th="กทนาเ", tl=latin, tlh=latin, tpi=latin,
    tr="İıüşğöç", tsg="Māīū", uk="Біїєж", vi="đườếấộ",
    zh="上帝愛世獨", ["zh-Hans"]="神爱世人独给", ["zh-Hant"]="神愛世人獨給",
}

-- Never store a font object, font name or coverage decision on the card.
-- Returning from the system picker starts a fresh session, even offline.
local host, faces
function Fonts.reset()
    host, faces = nil, nil
end

local function face(ctx, px, sample)
    if host ~= ctx.fonts then host, faces = ctx.fonts, {} end
    local sizes = faces[sample]
    if not sizes then sizes = {}; faces[sample] = sizes end
    if not sizes[px] then sizes[px] = host:size(px, sample) end
    return sizes[px]
end

local function sampleFor(ctx, tr)
    if tr == "lxx" then return "θεὸςἡ" end
    if tr == "pohnold" then return "Aä" end
    return samples[I.language(ctx, tr)]
end

-- A supported script can still need a font from the card. Only offer a
-- download for editions we can test again when the system picker returns.
function Fonts.script(ctx, tr)
    local sample = sampleFor(ctx, tr)
    if sample and sample ~= latin then return I.language(ctx, tr) end
end

function Fonts.pixels(ctx, size)
    local screen = ctx.screen
    if math.min(screen.width, screen.height) >= 700 then return (size * 5 + 2) // 4 end
    return size
end

function Fonts.get(ctx, px, tr)
    local sample = sampleFor(ctx, tr or ctx.state.translation or "kjv")
    return face(ctx, px, sample or latin)
end

-- measure() succeeds even for the box drawn in place of a missing glyph.
-- Only a matching TTF (px is set) confirms coverage outside basic Latin.
function Fonts.supports(ctx, tr, size)
    local sample = sampleFor(ctx, tr)
    if not sample then return false end
    if sample == latin then return true end
    -- An open file can still fail at another size when the host runs out
    -- of slots. Check the controls, headings and Scripture independently.
    local function matches(px)
        local font = face(ctx, Fonts.pixels(ctx, px), sample)
        return font and font.px ~= nil
    end
    return matches(18) and matches(24) and matches(size or ctx.state.size or 24)
end

return Fonts
