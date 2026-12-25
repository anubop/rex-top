-- Turns what the samplers print into tables, and numbers into text.
-- Nothing here calls Rex, so tests can run it anywhere.
local M = {}

local KEPT = 400 -- readings kept for the graphs

local function split(line)
  local fields = {}
  for field in (line .. "\t"):gmatch("([^\t]*)\t") do
    fields[#fields + 1] = field
  end
  return fields
end

-- Names come from other people's programs. Keep control characters out of the
-- terminal.
local function clean(text)
  return ((text or "?"):gsub("%c", "?"))
end

-- Returns a function that takes output as it arrives, in pieces of any size,
-- and calls each(line) for every complete line.
function M.lines(each)
  local rest = ""
  return function(piece)
    local text, from = rest .. piece, 1
    while true do
      local at = text:find("\n", from, true)
      if not at then break end
      local line = text:sub(from, at - 1):gsub("\r$", "")
      from = at + 1
      each(line)
    end
    rest = text:sub(from)
  end
end

local KINDS = {
  host = function(now, f)
    now.host, now.cores = clean(f[2]), tonumber(f[3])
    now.uptime = tonumber(f[4])
  end,
  cpu = function(now, f) now.cpu = tonumber(f[2]) end,
  mem = function(now, f)
    now.memory = { used = tonumber(f[2]), total = tonumber(f[3]) }
  end,
  disk = function(now, f)
    now.disk = {
      name = clean(f[2]), used = tonumber(f[3]), total = tonumber(f[4]),
    }
  end,
  net = function(now, f)
    now.network = { received = tonumber(f[2]), sent = tonumber(f[3]) }
  end,
  gpu = function(now, f)
    now.gpus[#now.gpus + 1] = {
      index = tonumber(f[2]), use = tonumber(f[3]), name = clean(f[4]),
      used = tonumber(f[5]), total = tonumber(f[6]),
    }
  end,
  proc = function(now, f)
    now.programs[#now.programs + 1] = {
      pid = tonumber(f[2]), name = clean(f[5]),
      cpu = tonumber(f[3]) or 0, memory = tonumber(f[4]) or 0,
    }
  end,
  vol = function(now, f)
    now.volumes[#now.volumes + 1] = {
      name = clean(f[2]), used = tonumber(f[3]), total = tonumber(f[4]),
    }
  end,
  use = function(now, f)
    now.kind = f[2]
    now.uses[#now.uses + 1] = {
      pid = tonumber(f[3]), name = clean(f[6]),
      a = tonumber(f[4]), b = tonumber(f[5]),
    }
  end,
}

-- For a sampler's output. Calls done(reading) for every complete reading.
function M.reader(done)
  local function fresh()
    return { programs = {}, gpus = {}, volumes = {}, uses = {} }
  end
  local now = fresh()
  return M.lines(function(line)
    local fields = split(line)
    if fields[1] == "end" then
      done(now)
      now = fresh()
    elseif KINDS[fields[1]] then
      KINDS[fields[1]](now, fields)
    end
  end)
end

-- Reads one line of nvidia-smi's CSV. Returns nil for any other line. Fields
-- that a card doesn't support read "[N/A]" and become nil.
function M.nvidia(line)
  local index, use, used, total, heat, power, name = line:match(
    "^(%d+), ([^,]*), ([^,]*), ([^,]*), ([^,]*), ([^,]*), (.-)%s*$")
  if not index then return nil end
  local mib = 1024 * 1024
  used, total = tonumber(used), tonumber(total)
  return {
    index = tonumber(index), use = tonumber(use), name = clean(name),
    used = used and used * mib, total = total and total * mib,
    heat = tonumber(heat), power = tonumber(power),
  }
end

-- Every graphics card, the one with the most memory first. nvidia-smi knows
-- more about its cards than the system does, so it wins where both have one.
function M.cards(found, nvidia)
  local out = {}
  for _, card in pairs(nvidia) do out[#out + 1] = card end
  for _, card in ipairs(found) do
    local known = false
    for _, other in pairs(nvidia) do
      known = known or other.name == card.name
    end
    if not known then out[#out + 1] = card end
  end
  table.sort(out, function(a, b)
    if (a.total or 0) ~= (b.total or 0) then
      return (a.total or 0) > (b.total or 0)
    end
    return a.index < b.index
  end)
  for i, card in ipairs(out) do
    local copy = {}
    for key, value in pairs(card) do copy[key] = value end
    copy.index = i
    out[i] = copy
  end
  return out
end

-- Bytes received and sent each second between two readings. Counts start over
-- when a machine changes networks, so a drop counts as nothing.
function M.rates(before, after, seconds)
  if not before or not after or seconds <= 0 then return nil end
  local function rate(key)
    return math.max(0, (after[key] or 0) - (before[key] or 0)) / seconds
  end
  return { received = rate("received"), sent = rate("sent") }
end

-- Turns totals per program into use per second. Returns nil without an
-- earlier reading to compare with.
function M.settle(before, now, seconds)
  if now.kind == "gpu" or now.kind == "connections" then return now.uses end
  if not before or seconds <= 0 then return nil end
  local earlier, out = {}, {}
  for _, use in ipairs(before.uses) do earlier[use.pid] = use end
  for _, use in ipairs(now.uses) do
    local was = earlier[use.pid]
    local function rate(key)
      if not was or not use[key] or not was[key] then return 0 end
      return math.max(0, use[key] - was[key]) / seconds
    end
    local row = { pid = use.pid, name = use.name, a = rate("a") }
    if now.kind == "gpu_time" then
      row.a = math.min(100, row.a / 1e7) -- nanoseconds a second, as percent
      row.b = use.b
    else
      row.b = rate("b")
    end
    out[#out + 1] = row
  end
  return out
end

-- The programs behind a resource, as rows of { pid, name, a, b }, where a and
-- b are the two columns that view.lua shows for it.
function M.uses(now, resource)
  local rows = {}
  for i, program in ipairs(now.programs) do
    local a, b = program.cpu, program.memory
    if resource == "memory" then a, b = b, a end
    rows[i] = { pid = program.pid, name = program.name, a = a, b = b }
  end
  return rows
end

-- Puts programs of the same name together and sorts them. key is "a", "b", or
-- "sum" for both. Each group keeps its programs in members, sorted too.
function M.groups(rows, key)
  local groups, named = {}, {}
  for _, row in ipairs(rows) do
    local group = named[row.name]
    if not group then
      group = { name = row.name, pid = row.pid, members = {} }
      named[row.name] = group
      groups[#groups + 1] = group
    end
    if row.a then group.a = (group.a or 0) + row.a end
    if row.b then group.b = (group.b or 0) + row.b end
    group.members[#group.members + 1] = row
  end
  local function size(row)
    if key == "sum" then return (row.a or 0) + (row.b or 0) end
    return row[key] or 0
  end
  local other = key == "b" and "a" or "b"
  local function order(x, y)
    local a, b = size(x), size(y)
    if a ~= b then return a > b end
    a, b = x[other] or 0, y[other] or 0
    if a ~= b then return a > b end
    return x.pid < y.pid
  end
  table.sort(groups, order)
  for _, group in ipairs(groups) do table.sort(group.members, order) end
  return groups
end

function M.share(part)
  if not part.used or not part.total or part.total <= 0 then return 0 end
  return 100 * part.used / part.total
end

-- How full a card's own memory is, or nil if it has none, as on a Mac.
function M.vram(gpu)
  return gpu.used and (gpu.total or 0) > 0 and M.share(gpu) or nil
end

function M.history()
  return {
    cpu = {}, memory = {}, disk = {}, network = {}, gpus = {}, vram = {},
  }
end

local function keep(list, value)
  if not value then return end
  list[#list + 1] = value
  if #list > KEPT then table.remove(list, 1) end
end

-- Adds a reading to a history.
function M.remember(history, now)
  keep(history.cpu, now.cpu)
  keep(history.memory, now.memory and M.share(now.memory))
  keep(history.disk, now.disk and M.share(now.disk))
  keep(history.network, now.rates and now.rates.received + now.rates.sent)
  for _, gpu in ipairs(now.gpus or {}) do
    history.gpus[gpu.index] = history.gpus[gpu.index] or {}
    keep(history.gpus[gpu.index], gpu.use)
    history.vram[gpu.index] = history.vram[gpu.index] or {}
    keep(history.vram[gpu.index], M.vram(gpu))
  end
end

function M.bytes(count)
  local units = { "B", "KB", "MB", "GB", "TB", "PB" }
  local unit = 1
  while count >= 1000 and unit < #units do
    count, unit = count / 1024, unit + 1
  end
  local form = (unit == 1 or count >= 99.95) and "%.0f %s" or "%.1f %s"
  return form:format(count, units[unit])
end

function M.duration(seconds)
  local minutes = math.floor(seconds / 60)
  local hours, days = math.floor(minutes / 60), math.floor(minutes / 1440)
  if days > 0 then return ("%dd %dh"):format(days, hours % 24) end
  if hours > 0 then return ("%dh %dm"):format(hours, minutes % 60) end
  return ("%dm"):format(minutes)
end

local BARS = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }

-- One vertical bar as `height` cells from the top down. `value` goes from 0
-- to 1. Every bar shows at least a sliver.
function M.column(value, height)
  local eighths = math.floor(math.max(0, math.min(1, value)) * height * 8)
  eighths = math.max(1, eighths)
  local cells = {}
  for line = 1, height do
    local here = eighths - (height - line) * 8
    cells[line] = here > 0 and BARS[math.min(8, here)] or " "
  end
  return cells
end

-- The newest values as a solid area, a cell wide each, in `height` lines of
-- `width` cells. A value of `top` reaches the top.
function M.graph(values, width, height, top)
  local lines = {}
  for line = 1, height do lines[line] = {} end
  for i = 1, width do
    local value = values[#values - width + i]
    local cells = value and M.column(value / top, height)
    for line = 1, height do lines[line][i] = cells and cells[line] or " " end
  end
  for line = 1, height do lines[line] = table.concat(lines[line]) end
  return lines
end

-- A value from 0 to 1 as a line `width` cells long, to half a cell. Returns
-- the part up to the value, and the rest.
function M.line(value, width)
  local halves = math.floor(math.max(0, math.min(1, value)) * width * 2 + 0.5)
  if value > 0 then halves = math.max(1, halves) end
  local full = math.floor(halves / 2)
  if halves % 2 == 1 then
    return ("━"):rep(full) .. "╸", ("━"):rep(width - full - 1)
  elseif full == 0 or full == width then
    return ("━"):rep(full), ("━"):rep(width - full)
  end
  return ("━"):rep(full), "╺" .. ("━"):rep(width - full - 1)
end

return M
