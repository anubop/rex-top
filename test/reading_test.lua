-- Run from the repository with Lua 5.1 or LuaJIT: lua test/reading_test.lua
package.path = "test/?.lua;" .. package.path
local check = require("check")
local reading = require("rex_vitals.reading")
local same = check.same

local OUTPUT = table.concat({
  "host\tstudio\t8\t3600", "cpu\t12.5", "mem\t50\t200", "disk\t/\t10\t40",
  "net\t1000\t500", "gpu\t0\t33\tSome Card\t5\t10",
  "proc\t10\t4.5\t2048\tone two", "end", "",
}, "\n")

-- Output comes in pieces of any size, and Windows ends lines with \r\n.
for _, text in ipairs{ OUTPUT, (OUTPUT:gsub("\n", "\r\n")) } do
  for size = 1, 40, 3 do
    local got = {}
    local take = reading.reader(function(now) got[#got + 1] = now end)
    for i = 1, #text, size do take(text:sub(i, i + size - 1)) end
    same(#got, 1, "readings")
    same(got[1].host, "studio", "host")
    same(got[1].cpu, 12.5, "cpu")
    same(reading.share(got[1].memory), 25, "memory")
    same(got[1].gpus[1].name, "Some Card", "card")
    same(got[1].programs[1].name, "one two", "a name with a space")
  end
end

-- A program can't send control characters to the terminal through its name.
do
  local now
  reading.reader(function(got) now = got end)(
    "proc\t1\t1\t1\tbad\27[31m\nend\n")
  same(now.programs[1].name, "bad?[31m", "a name with an escape")
end

do
  local card = reading.nvidia("0, 7, 1024, 2048, 41, [N/A], A Card, 8GB\n")
  same(card.use, 7, "nvidia use")
  same(card.used, 1024 * 1024 * 1024, "nvidia memory")
  same(card.power, nil, "nvidia power that isn't known")
  same(card.name, "A Card, 8GB", "nvidia name")
  same(reading.nvidia("NVIDIA-SMI has failed"), nil, "nvidia error")
end

-- nvidia-smi wins for its own card, and the big card comes first.
do
  local cards = reading.cards({
    { index = 0, name = "Small", total = 2 },
    { index = 1, name = "Big", total = 30 },
  }, { [0] = { index = 0, name = "Big", total = 32, heat = 50 } })
  same(#cards, 2, "cards")
  same(cards[1].heat, 50, "the card from nvidia-smi")
  same(cards[2].name, "Small", "the other card")
  same(cards[2].index, 2, "its number")
end

do
  local rates = reading.rates({ received = 100, sent = 900 },
    { received = 300, sent = 0 }, 2)
  same(rates.received, 100, "rate")
  same(rates.sent, 0, "rate after a counter starts over")
end

do
  local before = { uses = { { pid = 1, name = "a", a = 100, b = 0 } } }
  local now = { kind = "disk", uses = {
    { pid = 1, name = "a", a = 300, b = 50 },
    { pid = 2, name = "b", a = 9000, b = 0 },
  } }
  same(reading.settle(nil, now, 2), nil, "nothing to compare with")
  local uses = reading.settle(before, now, 2)
  same(uses[1].a, 100, "read rate")
  same(uses[1].b, 25, "write rate")
  same(uses[2].a, 0, "a program that just appeared")
  local gpu = reading.settle(
    { uses = { { pid = 1, a = 0 } } },
    { kind = "gpu_time", uses = { { pid = 1, a = 1e9, b = 7 } } }, 2)
  same(gpu[1].a, 50, "half of the time on the card")
  same(gpu[1].b, 7, "memory on the card")
end

do
  local rows = {
    { pid = 1, name = "a", a = 1, b = 9 }, { pid = 2, name = "b", a = 5 },
    { pid = 3, name = "a", a = 2, b = 1 },
  }
  local groups = reading.groups(rows, "a")
  same(groups[1].name, "b", "sorted by a")
  same(groups[1].b, nil, "a value that nothing has")
  same(groups[2].a, 3, "sum")
  same(groups[2].members[1].pid, 3, "members sorted too")
  same(reading.groups(rows, "b")[1].name, "a", "sorted by b")
end

same(reading.bytes(0), "0 B", "bytes")
same(reading.bytes(1536), "1.5 KB", "bytes")
same(reading.bytes(1023 * 1024), "1.0 MB", "bytes never take four digits")
same(reading.bytes(500 * 1024 ^ 3), "500 GB", "bytes")
same(reading.duration(59), "0m", "duration")
same(reading.duration(90000), "1d 1h", "duration")

do
  local full, none = reading.column(1, 2), reading.column(0, 2)
  same(table.concat(full), "██", "a full column")
  same(table.concat(none), " ▁", "an empty column")
  same(table.concat(reading.column(0.75, 2)), "▄█", "a column")
  same(reading.graph({ 0, 100 }, 4, 1, 100)[1], "  ▁█", "a graph with room")
  same(reading.graph({ 9, 0, 100 }, 2, 1, 100)[1], "▁█", "only the newest")
  same(reading.graph({ 50 }, 1, 2, 100)[1], " ", "above half")
  local function line(value, width)
    return table.concat({ reading.line(value, width) }, "|")
  end
  same(line(0.5, 4), "━━|╺━", "half a line")
  same(line(0.4, 4), "━╸|━━", "a line that ends within a cell")
  same(line(0.001, 3), "╸|━━", "next to nothing still shows")
  same(line(0, 2), "|━━", "nothing")
  same(line(2, 3), "━━━|", "a line that is more than full")
end

check.finish()
