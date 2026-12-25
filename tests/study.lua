package.path = "app/?.lua;" .. package.path
local Study = require("domain.study")
local ctx, g = require("tests.support").new()

local DICT = "https://dictionaries.getbible.net/v1/"
local COMM = "https://commentaries.getbible.net/v1/"
local fixtures = ctx.responses
local function run(fn, ...)
    local args, reply = {...}, nil
    args[#args + 1] = function(...)
        assert(not reply, "callback fired twice")
        reply = table.pack(...)
    end
    fn(ctx, table.unpack(args))
    ctx:drain()
    assert(reply, "missing study callback")
    return table.unpack(reply, 1, reply.n)
end

if arg[1] then
    -- Optional integration check against saved samples from the public v1 APIs.
    local function sample(root, suffix)
        local kind = root == DICT and "dictionaries" or "commentaries"
        local filename = suffix == kind and kind or kind .. "-" .. suffix:gsub("/", "-")
        local file = assert(io.open(arg[1] .. "/" .. filename .. ".json", "rb"))
        fixtures[root .. suffix .. ".json"] = file:read("a")
        file:close()
    end
    sample(DICT, "dictionaries")
    sample(COMM, "commentaries")
    assert(#assert(run(Study.dictionaries, false)) > 0)
    assert(#assert(run(Study.commentaries, false)) > 0)
    for _, pair in ipairs({
        {"easton", "k-LOVE", "love"}, {"strongsgreek", "G3056", "G3056"},
        {"strongshebrew", "H0430", "H430"},
    }) do
        local id, entry, query = table.unpack(pair)
        sample(DICT, id .. "/index")
        sample(DICT, id .. "/" .. entry)
        local answer = assert(run(Study.lookup, id, query, false))
        assert(#answer > 0)
        assert(run(Study.lookup, id, query, true) == answer)
    end
    for _, module in ipairs({"tsk", "mhcc", "mhc", "barnes"}) do
        sample(COMM, module .. "/43/3")
        local verse = module == "mhcc" and 2 or 16
        local answer = assert(run(Study.comment, module, "43", 3, verse, false))
        assert(#answer > 0)
        assert(run(Study.comment, module, "43", 3, verse, true) == answer)
    end
    print("study: verified live v1 sample files")
    return
end

fixtures[DICT .. "dictionaries.json"] = [[{"schema":"getbible-dictionaries-catalog-v1","module_count":1,
"dictionaries":[{"id":"lex","language":"en","name":"Lexicon","strong_prefix":"H","entry_count":2}]}]]
fixtures[COMM .. "commentaries.json"] = [[{"schema":"getbible-commentaries-catalog-v1","module_count":1,
"commentaries":[{"id":"study","name":"Study","language":"en"}]}]]
local first = [[{"schema":"getbible-dictionary-index-v1","dictionary":"lex","entries":[{"id":"other","key":"]]
-- Cross a read boundary immediately after a backslash before an escaped quote.
fixtures[DICT .. "lex/index.json"] = first .. ("a"):rep(32767 - #first) .. [[\"} crazy"},
{"id":"H0430","key":"00430","aliases":["H0430","Elohim"]},
{"id":"second entry","key":"ELOHIM"}]}]]
fixtures[DICT .. "lex/H0430.json"] = [[{"schema":"getbible-dictionary-entry-v1","dictionary":"lex","id":"H0430","text":"God"}]]
fixtures[DICT .. "lex/second%20entry.json"] = [[{"schema":"getbible-dictionary-entry-v1","dictionary":"lex","id":"second entry","text":"A second sense"}]]
fixtures[COMM .. "study/43/3.json"] = [[{"schema":"getbible-commentary-chapter-v1","commentary":"study","book":43,"chapter":3,
"entries":[{"book":43,"chapter":3,"verse":0,"text":"Introduction"},
{"book":43,"chapter":3,"verse":14,"verses":[14,15,16],"text":"Range with } and [","references":[{"verse":1}]},
{"book":43,"chapter":3,"verse":16,"text":"Another note."}]}]]

local miss, err = run(Study.dictionaries, true)
assert(not miss and err and ctx.requests == 0)
ctx.net.busy = true
ctx:after(1, function() ctx.net.busy = nil end)
assert(run(Study.dictionaries, false)[1].strong_prefix == "H")
assert(run(Study.commentaries, false)[1].id == "study")
assert(run(Study.lookup, "lex", "H430", false) == "God")
assert(run(Study.lookup, "lex", "Elohim", false) == "God\n\nA second sense")
local answer = assert(run(Study.comment, "study", "43", 3, 16, false))
assert(answer == "Range with } and [\n\nAnother note.")
assert(not run(Study.comment, "study", "43", 3, 17, false))
assert(not run(Study.comment, "study", "43", 4, 1, false))
assert(not ctx.files:exists("getbible-study-response.json"))
local count = ctx.requests
assert(run(Study.lookup, "lex", "h0430", true) == "God")
assert(run(Study.dictionaries, true)[1].id == "lex")
assert(run(Study.commentaries, true)[1].name == "Study")
local offline, _, cached = run(Study.comment, "study", "43", 3, 16, true)
assert(offline == answer and cached)
assert(not run(Study.lookup, "lex", "unknown", true))
assert(not run(Study.comment, "study", "43", 2, 1, true))
assert(not run(Study.lookup, "../invalid", "word", false))
assert(ctx.requests == count)
Study.lookup(ctx, "other", "word", false, function() error("cancelled callback") end)
Study.cancel()
ctx:drain()
fixtures[COMM .. "bad/43/3.json"] = fixtures[COMM .. "study/43/3.json"]
assert(not run(Study.comment, "bad", "43", 3, 16, false))
assert(not run(Study.comment, "bad", "43", 3, 16, true))
ctx.storage.failWrite = true
local online, warning = run(Study.comment, "study", "43", 3, 15, false)
assert(online == "Range with } and [" and warning:find("offline"))
assert(not run(Study.comment, "study", "43", 3, 15, true))
assert(run(Study.comment, "study", "43", 3, 16, true) == answer)

-- UI labels follow the active translation. Resource names and verse text
-- remain in the language supplied by their providers.
local I = require("domain.i18n")
local N = require("navigation")
local Menu = require("study_menu")
ctx.state.size, ctx.state.offline = 24, true
I.select(ctx, "aov")
N.init(ctx)
local function visible()
    ctx:drain()
    N.draw(g)
    return table.concat(g.texts, "\n")
end
local before = ctx.requests
Menu.dictionary(ctx, {id=16, text="God het die wêreld liefgehad.", strongs={"G2316"}})
local words = visible()
assert(words:find("Woordeboek") and words:find("Vers 16") and words:find("G2316"))
Menu.comment(ctx, {book="43", name="Johannes", ch=3, v=16})
assert(visible():find("Kommentaar"))
N.input({type="key", key="ok", phase="down"})
local note = visible()
assert(note:find("Plaaslik gestoor") and note:find("Another note.", 1, true))
assert(ctx.requests == before)
print("study: catalogues, cache, lexical aliases, verse ranges and cancellation passed")
