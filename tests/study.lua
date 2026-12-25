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
        local answer, err, cached, refs = run(Study.comment, module, "43", 3, verse, false)
        assert(answer and #answer > 0 and not err and not cached and #refs > 0)
        local seen = {}
        for _, ref in ipairs(refs) do
            local id = ref.book .. "/" .. ref.ch .. "/" .. table.concat(ref.verses or {ref.v}, ",")
            assert(not seen[id] and ref.label ~= "")
            seen[id] = true
        end
        local saved, _, hit, links = run(Study.comment, module, "43", 3, verse, true)
        assert(saved == answer and hit and #links == #refs)
        for i, ref in ipairs(refs) do
            assert(links[i].book == ref.book and links[i].ch == ref.ch
                and links[i].v == ref.v and links[i].label == ref.label)
            assert(table.concat(links[i].verses or {}, ",") == table.concat(ref.verses or {}, ","))
            assert(#ref.spans > 0 and table.concat(ref.spans, ",") == table.concat(links[i].spans, ","))
        end
        if module == "tsk" then
            local tokens = {"Lu 2:14", "Ro 5:8", "2Co 5:19-21", "Tit 3:4", "1Jo 4:9,10,19",
                "1:14,18", "Ge 22:12", "Mr 12:6", "Ro 5:10", "8:32", "Mt 9:13", "1Ti 1:15,16"}
            for i, token in ipairs(tokens) do
                local span = refs[i].spans
                assert(answer:sub(span[1], span[2]) == token)
            end
        end
        print(module, #refs, refs[1].label)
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
"entries":[{"book":43,"chapter":3,"verse":0,"text":"Introduction","references":[
  {"book":1,"chapter":1,"verse":1,"ref":"Genesis 1:1"}]},
{"book":43,"chapter":3,"verse":2,"verses":[2,3],"text":"Unrelated","references":[
  {"book":43,"chapter":3,"verse":7,"ref":"John 3:7"}]},
{"book":43,"chapter":3,"references":[
  {"book":42,"chapter":2,"verse":14,"ref":"Luke 2:14","text":"Lu 2:14; Ro 5:8","verses":[14]},
  {"book":45,"chapter":5,"verse":8,"ref":"Romans 5:8","text":"Lu 2:14; Ro 5:8"},
  {"verse":1},null,{"book":"../a","chapter":3,"verse":16},
  {"book":43,"chapter":0,"verse":16},{"book":43,"chapter":3,"verse":-1}],
  "verse":14,"verses":[14,15,16],"text":"Range with } and ["},
{"book":43,"chapter":3,"verse":16,"text":"Another note.","references":[
  {"book":42,"chapter":2,"verse":14,"ref":"Repeated target"},
  {"book":47,"chapter":5,"verse":19,"ref":"2 Corinthians 5:19-21","verses":[19,20,21]},
  {"book":62,"chapter":4,"verse":9,"ref":"1 John 4:9-10,19","verses":[9,10,19,19,0,-1,8.25,"11"]},
  {"book":62,"chapter":4,"verse":9,"ref":"Duplicate set","verses":[9,19,10]},
  {"book":62,"chapter":4,"verse":9,"ref":"1 John 4:9-10","verses":[9,10]},
  {"book":62,"chapter":4,"verse":9,"ref":"1 John 4:9","verses":[9,9,-2]}]}]}]]

local miss, err = run(Study.dictionaries, true)
assert(not miss and err and ctx.requests == 0)
ctx.net.busy = true
ctx:after(1, function() ctx.net.busy = nil end)
assert(run(Study.dictionaries, false)[1].strong_prefix == "H")
assert(run(Study.commentaries, false)[1].id == "study")
assert(run(Study.lookup, "lex", "H430", false) == "God")
assert(run(Study.lookup, "lex", "Elohim", false) == "God\n\nA second sense")
local answer, reason, hit, refs = run(Study.comment, "study", "43", 3, 16, false)
assert(answer == "Range with } and [\n\nAnother note.")
assert(not reason and not hit and #refs == 6)
assert(refs[1].label == "Luke 2:14" and refs[1].book == "42" and refs[1].ch == 2 and refs[1].v == 14)
assert(not refs[1].verses and refs[2].label == "Romans 5:8")
assert(refs[3].label == "2 Corinthians 5:19-21" and refs[3].v == 19)
assert(table.concat(refs[3].verses, ",") == "19,20,21")
assert(refs[4].label == "1 John 4:9-10,19" and table.concat(refs[4].verses, ",") == "9,10,19")
assert(table.concat(refs[5].verses, ",") == "9,10")
assert(refs[6].v == 9 and not refs[6].verses)
assert(not run(Study.comment, "study", "43", 3, 17, false))
assert(not run(Study.comment, "study", "43", 4, 1, false))
assert(not ctx.files:exists("getbible-study-response.json"))
local count = ctx.requests
assert(run(Study.lookup, "lex", "h0430", true) == "God")
assert(run(Study.dictionaries, true)[1].id == "lex")
assert(run(Study.commentaries, true)[1].name == "Study")
local offline, _, cached, saved = run(Study.comment, "study", "43", 3, 16, true)
assert(offline == answer and cached and #saved == 6 and saved[2].label == "Romans 5:8")
assert(table.concat(saved[4].verses, ",") == "9,10,19")
assert(not run(Study.lookup, "lex", "unknown", true))
assert(not run(Study.comment, "study", "43", 2, 1, true))
assert(not run(Study.lookup, "../invalid", "word", false))
assert(ctx.requests == count)
-- A text-only slot from an earlier build still works offline. Reading that
-- commentary online upgrades it without evicting a different cached entry.
local previous = ctx.storage:read("study-v1-index")
local key = "c/study/43/3/16"
for i, id in ipairs(ctx.json:decode(previous).keys) do
    if id == key then assert(ctx.storage:write("study-v1-" .. i, key .. "\n" .. answer)) end
end
local old, _, legacy, none = run(Study.comment, "study", "43", 3, 16, true)
assert(old == answer and legacy and #none == 0 and ctx.requests == count)
local updated, _, stale, restored = run(Study.comment, "study", "43", 3, 16, false)
assert(updated == answer and not stale and #restored == 6 and ctx.requests == count + 1)
assert(ctx.json:decode(ctx.storage:read("study-v1-index")).next == ctx.json:decode(previous).next)
-- Between the text-only format and inline links, slots had a plain list.
-- Stay usable offline, keep the old response on error, then upgrade once.
for i, id in ipairs(ctx.json:decode(previous).keys) do
    if id == key then
        for _, ref in ipairs(restored) do ref.spans = nil end
        assert(ctx.storage:write("study-v1-" .. i, key .. "\t" .. ctx.json:encode(restored) .. "\n" .. answer))
    end
end
ctx.device = {radios=function() return {wifi_connected=false} end}
local result, _, loaded, oldRefs = run(Study.comment, "study", "43", 3, 16, false)
assert(result == answer and loaded and #oldRefs == 6 and ctx.requests == count + 1)
ctx.device = nil
local url = COMM .. "study/43/3.json"
local reply = fixtures[url]
fixtures[url] = nil
local fallback, _, kept, current = run(Study.comment, "study", "43", 3, 16, false)
assert(fallback == answer and kept and #current == 6 and ctx.requests == count + 2)
fixtures[url] = reply
assert(run(Study.comment, "study", "43", 3, 16, false) == answer)
local fresh, _, savedAgain, linksAgain = run(Study.comment, "study", "43", 3, 16, false)
assert(fresh == answer and savedAgain and linksAgain[1].spans and ctx.requests == count + 3)
Study.lookup(ctx, "other", "word", false, function() error("cancelled callback") end)
Study.cancel()
ctx:drain()
fixtures[COMM .. "bad/43/3.json"] = fixtures[COMM .. "study/43/3.json"]
assert(not run(Study.comment, "bad", "43", 3, 16, false))
assert(not run(Study.comment, "bad", "43", 3, 16, true))
ctx.storage.failWrite = true
local online, warning, _, links = run(Study.comment, "study", "43", 3, 15, false)
assert(online == "Range with } and [" and warning:find("offline") and #links == 2)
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
