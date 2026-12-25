-- Drive Settings with the same key events and taps the reader receives.
package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
local Buttons = require("buttons")
dofile("app/index.lua")

local ctx, g, selected, hits, saved
local function draw(expected)
    ctx:drain()
    selected, hits = nil, {}
    on_draw(ctx, g)
    local text = table.concat(g.texts, "\n")
    if expected then assert(text:find(expected, 1, true), "Missing " .. expected .. " in " .. text) end
    return text
end

local function key(name, expected)
    local phase = name == "back" and "up" or "down"
    assert(on_input(ctx, {type="key", key=name, phase=phase}))
    return draw(expected)
end

local function choose(label, direction)
    for _=1,16 do
        if selected == label then return key("ok") end
        key(direction or "down")
    end
    error("Unreachable row " .. label)
end

local function tap(label, expected)
    local point = assert(hits[label], "Missing touch target " .. label)
    assert(on_input(ctx, {type="pointer", phase="up", gesture="tap", x=point.x, y=point.y}))
    return draw(expected)
end

local function start(model, state)
    ctx, g = Support.new()
    local classic = model == "x4_classic"
    ctx.input.pointer = not classic
    ctx.input.keys = {up=true, down=true, left=classic, right=classic, ok=classic, back=true}
    ctx.device = {model=model, radios=function() return {wifi_connected=false} end}
    if state then ctx.state = ctx.json:decode(state) end
    ctx.state.offline = true
    local save, textBox = ctx.save_state, g.text_box
    function ctx:save_state()
        assert(save(self))
        saved = assert(self.json:encode(self.state))
        return true
    end
    function g:text_box(x, y, w, h, text, opts)
        hits[text] = {x=x+w//2, y=y+h//2}
        if opts.bold and opts.color == 0 then selected = text end
        return textBox(self, x, y, w, h, text, opts)
    end
    on_load(ctx)
    draw("John 3")
    assert(ctx.requests == 0)
end

local function action(name)
    local event = {type="key", key=name, phase="down", time_ms=1234}
    local mapped = Buttons.translate(ctx, event)
    assert(event.key == name and mapped.phase == event.phase and mapped.time_ms == 1234)
    return mapped.key
end

-- Swap two positions without losing a direction on the six-key reader.
start("x4_classic")
key("back")
choose("Settings")
assert(not draw():find("Dynamic Desk",1,true))
choose("Reading controls")
draw("X4 CLASSIC")
choose("Button  ↑")
key("down")
key("ok", "Restore defaults")
assert(saved and action("up") == "down" and action("down") == "up")
assert(action("ok") == "ok" and action("back") == "back")
key("up")
assert(selected == "Button  ↓")
key("back")
key("back")
key("back", "John 3")
key("up")
key("ok", "John 3:2")

-- A new session reads only the serialized settings. Two-button touch
-- models can dedicate their physical keys to paging in either direction.
start("x4_pro", saved)
assert(action("up") == "up" and action("down") == "down")
key("back")
tap("Settings")
tap("Dynamic Desk","not_supported")
key("back")
ctx.widget = {
    publish=function(_,id,snapshot)
        assert(id=="bible" and snapshot.reference=="John 3:1")
        return true
    end,
    sizes=function() return {["1x1"]={},["2x1"]={},["2x2"]={}} end,
}
tap("Dynamic Desk","Saved locally")
draw("1×1   2×1   2×2")
key("back")
tap("Reading controls", "X4 PRO")
assert(not hits["Button  ←"] and not hits["Button  →"])
tap("Button  ↑")
tap("←   Previous")
tap("Button  ↓")
tap("→   Next")
assert(action("up") == "left" and action("down") == "right")
local gesture = {type="pointer", gesture="swipe_down", phase="up"}
assert(Buttons.translate(ctx, gesture) == gesture)
local keyboard = {type="key", source="keyboard", key="up", phase="down"}
assert(Buttons.translate(ctx, keyboard) == keyboard)
tap("Help", "Page")
key("back")
function ctx:save_state() return nil, "io_error" end
tap("Restore defaults", "Unable to save")
assert(action("up") == "left")
key("back", "Restore defaults")

-- Reset one device profile without discarding the other. Rotation is
-- independent of the physical key assignments.
start("x4_classic", saved)
assert(action("up") == "down")
key("back")
choose("Settings", "up")
choose("Reading controls", "up")
choose("Restore defaults", "up")
assert(action("up") == "up" and action("down") == "down")
start("x4_pro", saved)
ctx.screen.width, ctx.screen.height = 800, 480
draw("John 3")
assert(action("up") == "left" and action("down") == "right")
ctx.state.buttonMap.x4_pro.down = "left"
assert(action("up") == "up" and action("down") == "down")
ctx.state.buttonMap.x4_pro.down = "back"
assert(action("down") == "down")
assert(ctx.requests == 0)
print("Per-model button assignments, saved swaps, touch controls, rollback and reset passed")
