-- In-memory XTApp host for deterministic tests. HTTP replies are registered
-- explicitly. Only package assets are read from the application directory.
local json = require("tests.json")
local Support = {}

local function asset(path)
    local file = assert(io.open(path, "rb"))
    local bytes = file:read("a")
    file:close()
    return bytes
end
local manifest = json.decode(asset("app/manifest.json"))

local function disk(private)
    local d = {data = {}, path = "/AppFiles/" .. manifest.app_id}
    local function key(name)
        if private then
            assert(#name <= 64 and name:match("^[a-z0-9._-]+$") and not name:match("^%.")
                and not name:match("%.$"), "Bad private filename: " .. name)
        else
            assert(#name <= 128 and not name:find('[/\\:*?"<>|~]'), "Bad card filename: " .. name)
        end
        return name:lower()
    end
    function d:exists(name) return self.data[key(name)] ~= nil end
    function d:size(name)
        local value = self.data[key(name)]
        if value then return #value end
        return nil, "not_found"
    end
    function d:read(name, offset, size)
        if self.failRead then return nil, "io_error" end
        local value = self.data[key(name)]
        if not value then return nil, "not_found" end
        if private then return value end
        offset, size = offset or 0, size or 65536
        assert(offset >= 0 and size > 0 and size <= 65536)
        return value:sub(offset + 1, offset + size)
    end
    function d:store(name, value, max)
        name = key(name)
        if self.failWrite then return nil, "io_error" end
        if #value > max then return nil, "limit_exceeded" end
        if not self.data[name] then
            local count = 0
            for _ in pairs(self.data) do count = count + 1 end
            if count >= 512 then return nil, "limit_exceeded" end
        end
        self.data[name] = value
        return true
    end
    function d:write(name, value) return self:store(name, value, 262144) end
    function d:append(name, value)
        assert(not private)
        if #value > 262144 then return nil, "limit_exceeded" end
        return self:store(name, (self.data[key(name)] or "") .. value, 2147483647)
    end
    function d:remove(name)
        if self.failWrite then return nil, "io_error" end
        self.data[key(name)] = nil
        return true
    end
    return d
end

local function events(ctx)
    local queue = {}
    function ctx:after(ms, callback)
        assert(ms >= 1 and math.type(ms) == "integer")
        if #queue >= 32 then return nil, "limit_exceeded" end
        local timer = {run = callback}
        function timer:cancel() self.run = nil end
        queue[#queue + 1] = timer
        return timer
    end
    function ctx:tick()
        local timer = table.remove(queue, 1)
        if not timer then return false end
        if timer.run then timer.run(self) end
        return true
    end
    function ctx:drain()
        for _ = 1, 100000 do if not self:tick() then return end end
        error("Timer queue did not become idle")
    end
    function ctx.input:text(opts, cb)
        if self.prompt then return nil, "busy" end
        local max = opts.max_bytes or 64
        if max < 1 or max > 256 or #(opts.text or "") > max or #(opts.title or "") > 64 then
            return nil, "invalid_argument"
        end
        self.prompt, self.callback = opts, cb
    end
    function ctx.input:answer(value)
        local cb = assert(self.callback, "No input prompt")
        assert(not value or (#value <= (self.prompt.max_bytes or 64) and utf8.len(value)))
        self.prompt, self.callback = nil, nil
        cb(ctx, value)
    end
    -- Docked note input belongs to the host. Edits outside its rectangle
    -- (such as Delete) must explicitly close it before showing a dialog.
    ctx.input.keyboard_h = math.min(310,ctx.screen.height//2)
    function ctx.input:edit(options)
        assert(self.pointer and not self.prompt and options.enter=="save" and options.multiline)
        local box = options.rect
        assert(box.y+box.h<ctx.screen.height-self.keyboard_h)
        self.prompt = {text=options.text,max_bytes=256,rect=box,enter=options.enter}
        self.callback = function(_,value)
            options.on_end(ctx,value or options.text,value and "enter" or "back")
        end
        local handle = {}
        function handle:close()
            local value = ctx.input.prompt.text
            ctx.input.prompt,ctx.input.callback = nil,nil
            return value
        end
        function handle:set_text(value) ctx.input.prompt.text = value end
        function self:change(value)
            self.prompt.text = value
            options.on_change(ctx,value)
        end
        return handle
    end
    function ctx.net:request(opts, receive)
        if self.busy then return nil, "busy" end
        assert(opts.url:match("^https://") and #opts.url <= 1024)
        ctx.requests = ctx.requests + 1
        ctx.urls[ctx.requests] = opts.url
        local timer, err = ctx:after(1, function()
            self.busy = nil
            local body = ctx.responses[opts.url]
            if not body then return receive(ctx, {ok=true, status=404, body=""}) end
            if type(body) == "table" then return receive(ctx, body) end
            local response = {ok = true, status = 200, bytes = #body, headers = {}}
            if opts.headers and opts.headers.Range == "bytes=0-0" then
                response.status, response.bytes, response.body = 206, 1, body:sub(1,1)
                response.headers["content-range"] = "bytes 0-0/" .. #body
                return receive(ctx, response)
            end
            if opts.save then
                local target = opts.save.to
                local max = target == "files" and 8388608 or 262144
                local ok, why = ctx[target]:store(opts.save.name, body, max)
                response.saved, response.err, response.body = ok or false, why, ""
            else
                response.body = body:sub(1, 131072)
                if #body > 131072 then response.err = "limit_exceeded" end
            end
            receive(ctx, response)
        end)
        if not timer then return nil, err end
        self.busy = timer
        function timer:cancel()
            if ctx.net.busy == self then ctx.net.busy = nil end
            self.run = nil
        end
        return timer
    end
end

-- Proportional mock to check the layout API and e-ink frame limits.
local Font = {}
Font.__index = Font

local function advance(px, cp)
    if cp >= 0x2e80 then return px end
    return cp == 32 and px // 3 or px * 3 // 5
end

function Font:measure(text)
    local w = 0
    for _, cp in utf8.codes(text) do w = w + advance(self.line_height, cp) end
    return w
end

function Font:layout(text, w, h, opts)
    assert(#text <= 65536 and utf8.len(text))
    if text:find("א", 1, true) then return nil, "invalid_argument" end
    local x, lines = 0, 1
    local stride = self.line_height + opts.line_gap
    for pos, cp in utf8.codes(text) do
        local width = advance(self.line_height, cp)
        if x + width > w or cp == 10 then
            if self.line_height + lines * stride > h then
                return lines, self.line_height + (lines - 1) * stride, pos - 1
            end
            lines, x = lines + 1, 0
        end
        if cp ~= 10 then x = x + width end
    end
    return lines, self.line_height + (lines - 1) * stride, #text
end

function Support.new(width, height)
    local ctx = {
        clock = {now=function() return {valid=false} end},
        state = {}, screen = {width = width or 480, height = height or 800},
        files = disk(false), storage = disk(true), budget = {}, package = {},
        fonts = {}, json = {}, hash = {}, input = {pointer=true}, net = {}, url = {},
        requests = 0, urls = {}, responses = {},
    }
    events(ctx)
    function ctx:quit() self.closed = true end
    function ctx:save_state()
        if #json.encode(self.state) > 16384 then return nil, "limit_exceeded" end
        return true
    end
    function ctx.json:encode(value)
        local body = json.encode(value)
        if #body > 262144 then return nil, "limit_exceeded" end
        return body
    end
    function ctx.json:decode(text)
        local ok, value = pcall(json.decode, text)
        if ok then return value end
        return nil, "invalid_argument"
    end
    function ctx.url:encode(value)
        return (value:gsub("[^%w._~-]", function(c) return string.format("%%%02X", c:byte()) end))
    end
    function ctx.hash:crc32(bytes)
        local crc = 0xffffffff
        for i = 1, #bytes do
            crc = crc ~ bytes:byte(i)
            for _ = 1, 8 do
                crc = ((crc >> 1) & 0x7fffffff) ~ ((crc & 1) == 1 and 0xedb88320 or 0)
            end
        end
        return ((crc ~ 0xffffffff) ~ 0x80000000) - 0x80000000
    end
    function ctx.fonts:size(px) return setmetatable({px = px, line_height = px + 4}, Font) end
    function ctx.package:image(key) assert(key == manifest.app_icon_s); return {} end
    function ctx.package:read(name)
        for _, item in ipairs(manifest.data_files) do
            if item.name == name then
                local bytes = asset("app/data/" .. name)
                assert(#bytes <= item.max_bytes)
                return bytes
            end
        end
        return nil, "not_found"
    end
    function ctx:invalidate() self.changed = true end
    function ctx.budget:extend() return true end

    local g = {}
    function g:size() return ctx.screen.width, ctx.screen.height end
    function g:clear(color)
        assert(color == 0)
        self.bytes, self.calls, self.body, self.texts = 0, 0, {}, {}
    end
    function g:rect(x, y, w, h)
        local width, height = self:size()
        assert(w > 0 and h > 0 and x >= 0 and y >= 0 and x + w <= width and y + h <= height)
        self.calls = self.calls + 1
        assert(self.calls <= 1024)
    end
    function g:line(x, y, u, v)
        self:rect(x, y, 1, 1)
        self:rect(u, v, 1, 1)
    end
    function g:image(_, x, y, opts) self:rect(x, y, opts.w, opts.h) end
    function g:polyline(points)
        for i = 1, #points, 2 do self:rect(points[i], points[i+1], 1, 1) end
    end
    g.polygon = g.polyline
    function g:text_box(x, y, w, h, text, opts)
        self:rect(x, y, w, h)
        assert(utf8.len(text) and #text <= 8192)
        self.bytes = self.bytes + #text
        assert(self.bytes <= 65536)
        if text:find("א", 1, true) then return nil, "invalid_argument" end
        self.texts[#self.texts + 1] = text
        if opts.wrap == "word" then
            local _, _, consumed = opts.font:layout(text, w, h, opts)
            assert(opts.overflow == "ellipsis" or consumed == #text)
            self.body[#self.body + 1] = text
        end
    end

    return ctx, g
end

return Support
