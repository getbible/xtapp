-- Standard SHA-256 vectors and the reader's actual streamed usage.
package.path = "app/?.lua;" .. package.path
local SHA = require("domain.sha256")
local function check(input, expected)
    for split=0,#input do
        local hash = SHA.new()
        hash:update(input:sub(1,split))
        hash:update("")
        hash:update(input:sub(split+1))
        assert(hash:finish() == expected, "Wrong digest at split " .. split)
        assert(hash:finish() == expected)
    end
end

check("", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
check("abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
check("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
      "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")

local octets = {}
for i=0,255 do octets[i+1] = string.char(i) end
check(table.concat(octets), "40aff2e9d2d8922e47afd4648e6967497158785fbd1da870e7110266bf944880")

local million = SHA.new()
local chunk = ("a"):rep(1000)
for i=1,1000 do million:update(chunk) end
assert(million:finish() == "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")

-- Optional real API sample. Supply the raw chapter file and its hashes.json
-- value, including any newline in the file, to exercise a >1 MiB chapter.
if arg[1] then
    local file = assert(io.open(arg[1],"rb"))
    local hash = SHA.new()
    while true do
        local data = file:read(32768)
        if not data then break end
        hash:update(data)
    end
    file:close()
    assert(hash:finish() == assert(arg[2],"Supply the expected chapter digest"))
end
print("Streaming SHA-256 commentary checksums passed")
