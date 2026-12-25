-- Streaming SHA-256 for commentary chapters too large for ctx.hash:sha256.
-- FIPS 180-4, sections 4.2.2, 5.1.1, 5.3.3 and 6.2. The caller schedules
-- each update. Only one message schedule and a partial block are retained.
local SHA = {}
SHA.__index = SHA
local MASK = 0xffffffff
local K = {
    0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
    0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
    0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
    0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
    0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
    0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
    0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
    0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2,
}

function SHA.new()
    return setmetatable({
        state={0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19},
        words={}, tail="", high=0, bytes=0,
    },SHA)
end

local blockFormat = ">" .. ("I4"):rep(16)
local function block(self, data, pos)
    local s, w = self.state, self.words
    w[1],w[2],w[3],w[4],w[5],w[6],w[7],w[8],w[9],w[10],w[11],w[12],w[13],w[14],w[15],w[16] =
        string.unpack(blockFormat,data,pos)
    -- Lua shifts are logical. Mask each result so the host's wider integer
    -- type gives exactly the same 32-bit words as the reader.
    for i=17,64 do
        local x, y = w[i-15], w[i-2]
        local s0 = (x >> 7) ~ (x << 25) ~ (x >> 18) ~ (x << 14) ~ (x >> 3)
        local s1 = (y >> 17) ~ (y << 15) ~ (y >> 19) ~ (y << 13) ~ (y >> 10)
        w[i] = (w[i-16] + s0 + w[i-7] + s1) & MASK
    end
    local a,b,c,d,e,f,g,h = s[1],s[2],s[3],s[4],s[5],s[6],s[7],s[8]
    for i=1,64 do
        local sum1 = (e >> 6) ~ (e << 26) ~ (e >> 11) ~ (e << 21) ~ (e >> 25) ~ (e << 7)
        local choose = (e & f) ~ (~e & g)
        local t1 = h + sum1 + choose + K[i] + w[i]
        local sum0 = (a >> 2) ~ (a << 30) ~ (a >> 13) ~ (a << 19) ~ (a >> 22) ~ (a << 10)
        local majority = (a & b) ~ (a & c) ~ (b & c)
        a,b,c,d,e,f,g,h = (t1 + sum0 + majority) & MASK,a,b,c,(d + t1) & MASK,e,f,g
    end
    s[1],s[2],s[3],s[4] = (s[1]+a) & MASK,(s[2]+b) & MASK,(s[3]+c) & MASK,(s[4]+d) & MASK
    s[5],s[6],s[7],s[8] = (s[5]+e) & MASK,(s[6]+f) & MASK,(s[7]+g) & MASK,(s[8]+h) & MASK
end

function SHA:update(data)
    assert(not self.digest, "Checksum already finalized")
    -- Carry into the high bit-count word every 2^29 bytes.
    local n = self.bytes + #data
    self.high, self.bytes = (self.high + (n >> 29)) & MASK, n & 0x1fffffff
    local pos = 1
    if #self.tail > 0 then
        local fill = 64 - #self.tail
        if #data < fill then self.tail = self.tail .. data; return end
        block(self,self.tail .. data:sub(1,fill),1)
        pos = fill + 1
    end
    while pos+63 <= #data do
        block(self,data,pos)
        pos = pos + 64
    end
    self.tail = data:sub(pos)
end

function SHA:finish()
    if not self.digest then
        local length = string.pack(">I4I4",self.high,self.bytes << 3)
        self:update("\x80" .. ("\0"):rep((55 - #self.tail) % 64) .. length)
        self.digest = string.format(("%08x"):rep(8),table.unpack(self.state))
    end
    return self.digest
end

return SHA
