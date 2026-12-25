-- Draws readings. Nothing here changes a block or asks a machine anything.
-- Whatever can be clicked is added to `targets`, as { x, y, width, height,
-- action, row }, where row is the ID of the row it selects. block.lua carries
-- the actions out.
local cursor = require("rex_vitals.cursor")
local layout = require("rex_vitals.layout")
local reading = require("rex_vitals.reading")

local M = {}

-- Colors are the theme's own unless settings say otherwise, so that Vitals
-- fits every theme.
local style = rex.tui.style
local plain = style{}
local bold = style{ bold = true }
local dim = style{ dim = true }
local settings = rex.settings
local colors = settings.colors
local warm = style{ fg = colors.warning }
local faint = style{ fg = colors.track }

M.RESOURCES = { "cpu", "memory", "gpu", "disk", "network" }

local function percent(value) return ("%.1f%%"):format(value) end
local function rounded(value) return ("%.0f%%"):format(value) end
local function rate(value) return reading.bytes(value) .. "/s" end
local function whole(value) return ("%.0f"):format(value) end

-- For each kind of details: the columns, and what they are sorted by at first.
local CPU = { title = "CPU", text = percent }
local MEMORY = { title = "Memory", text = reading.bytes }
local GPU = { title = "GPU", text = percent }
local COLUMNS = {
  cpu = { CPU, MEMORY },
  memory = { MEMORY, CPU },
  gpu = { GPU, { title = "VRAM", text = reading.bytes } },
  disk = {
    { title = "Read", text = rate }, { title = "Write", text = rate },
    sort = "sum",
  },
  network = {
    { title = "Down", text = rate }, { title = "Up", text = rate },
    sort = "sum",
  },
  connections = { { title = "Connections", text = whole } },
}

local TITLES = {
  cpu = "CPU", memory = "Memory", gpu = "GPU", disk = "Disk",
  network = "Network", overview = "Overview",
}

-- A resource keeps its color until it is nearly used up.
local function tint(resource, value)
  local color = colors[resource]
  if value and value >= settings.alert_at then color = colors.alert end
  return style{ fg = color }, style{ fg = color, bold = true }, color
end

local function shown(resource)
  for _, name in ipairs(settings.resources) do
    if name == resource then return true end
  end
  return false
end

local function fit(text, width)
  text = rex.text.truncate(text, math.max(0, width))
  return text .. (" "):rep(width - rex.text.width(text))
end

local function pad(text, width)
  return (" "):rep(width - rex.text.width(text)) .. text
end

local function right(frame, x, width, y, look, text)
  local from = x + width - rex.text.width(text)
  if from > x then frame:print(from, y, look(text)) end
end

local function of(part)
  return reading.bytes(part.used) .. " / " .. reading.bytes(part.total)
end

local function gpu_note(gpu)
  local note = {}
  if gpu.heat then note[#note + 1] = ("%.0f°C"):format(gpu.heat) end
  if gpu.power then note[#note + 1] = ("%.0f W"):format(gpu.power) end
  return table.concat(note, "  ")
end

-- What to say about a card where there is little room.
local function gpu_short(gpu)
  local note = gpu_note(gpu)
  if note ~= "" then return note end
  return rex.text.width(gpu.name or "") <= layout.NOTE and gpu.name or nil
end

-- Whether a card is a small one beside a big one, such as the one in a CPU.
-- Only the resource's page has those, on a line each.
local function minor(gpus, gpu)
  return (gpu.total or 0) < (gpus[1].total or 0) / 4
end

-- Networks have no "full", so theirs is a tenfold for each sixth of the way,
-- from 1 KB a second to 1 GB.
local function speed(value)
  return math.max(0, math.min(1, math.log(value / 1000) / math.log(1e6)))
end

-- Two digits are enough where there is little room.
local function round(value)
  return (value < 9.95 and "%.1f" or "%.0f"):format(value)
end

local function short_rate(value)
  local count, unit = reading.bytes(value):match("^(%S+) (%S+)$")
  return ("%s %s/s"):format(round(tonumber(count)), unit)
end

-- Two sizes in the unit of the second: "9.1 / 16 GB".
local function short(part)
  if not part.used or not part.total or part.total <= 0 then return nil end
  local total, unit = reading.bytes(part.total):match("^(%S+) (%S+)$")
  total = tonumber(total)
  return ("%s / %s %s"):format(
    round(total * part.used / part.total), round(total), unit)
end

-- What to show for a machine: a list of { id, resource, name, level, text,
-- note, past }. level goes from 0 to 1, and is nil before the first reading of
-- it. past is its history.
function M.tiles(machine)
  local now, out = machine.now, {}
  if not now then return out end
  local function add(tile)
    if not shown(tile.resource) then return end
    tile.id = tile.id or tile.resource
    tile.name = tile.name or TITLES[tile.resource]
    tile.level = tile.value and tile.value / 100
    tile.past = tile.past or machine.history[tile.resource]
    tile.text = tile.text or tile.value and rounded(tile.value) or "–"
    out[#out + 1] = tile
  end
  add{
    resource = "cpu", value = now.cpu,
    note = now.cores and ("%d threads"):format(now.cores),
  }
  if now.memory then
    add{
      resource = "memory", value = reading.share(now.memory),
      note = short(now.memory),
    }
  end
  local cards = {}
  for _, gpu in ipairs(now.gpus or {}) do
    if not minor(now.gpus, gpu) then cards[#cards + 1] = gpu end
  end
  for _, gpu in ipairs(cards) do
    local number = #cards > 1 and " " .. gpu.index or ""
    add{
      id = "gpu" .. gpu.index, resource = "gpu", value = gpu.use or 0,
      name = "GPU" .. number, note = gpu_short(gpu),
      past = machine.history.gpus[gpu.index] or {},
    }
    if reading.vram(gpu) then
      add{
        id = "vram" .. gpu.index, resource = "gpu", value = reading.vram(gpu),
        name = "VRAM" .. number, note = short(gpu),
        past = machine.history.vram[gpu.index] or {},
      }
    end
  end
  if now.disk then
    add{
      resource = "disk", value = reading.share(now.disk),
      note = short(now.disk),
    }
  end
  local rates = now.rates
  local total = rates and rates.received + rates.sent
  add{
    resource = "network", value = total and 100 * speed(total),
    text = total and short_rate(total),
    note = total and "↓ " .. short_rate(rates.received),
  }
  return out
end

local OVERVIEW = { id = "overview", resource = "overview" }

-- Where the cursor can be on a machine: on the machine itself, or on a tile.
function M.stops(machine)
  local out = M.tiles(machine)
  table.insert(out, 1, OVERVIEW)
  return out
end

-- A machine's pages: its overview, and one for each resource.
function M.pages(machine) return cursor.resources(M.stops(machine)) end

-- The page that the cursor is on.
function M.page(machine, tile)
  local stops = M.stops(machine)
  return stops[cursor.tile(stops, tile)].resource
end

-- The top of a graph of sizes: the first round number that nothing on it
-- passes. A quiet network looks quiet, so it is never under 100 KB.
local function ceiling(values, count)
  local most = 0
  for i = math.max(1, #values - count + 1), #values do
    most = math.max(most, values[i])
  end
  local unit = 1024
  while true do
    for _, step in ipairs{ 1, 2, 5, 10, 20, 50, 100, 200, 500 } do
      if step * unit >= math.max(most, 100 * 1024) then return step * unit end
    end
    unit = unit * 1024
  end
end

-- History as a solid area on a shaded background, the newest at the right.
local function area(frame, x, y, width, height, values, top, color)
  local look = style{ fg = color, bg = colors.track }
  for i, line in ipairs(reading.graph(values, width, height, top)) do
    frame:print(x, y + i - 1, look(line))
  end
end

-- The cursor: the one name on screen with shading behind it.
local function highlight(frame, x, y, text, color)
  local look = style{ fg = color, bg = colors.track, bold = true }
  frame:print(x - 1, y, look(" " .. text .. " "))
end

-- Settles which of the page's rows the cursor is on: the same as before, or
-- when that is gone, the one that took its place. Returns nil when the cursor
-- is above the rows.
local function settle(ui, rows)
  ui.order = rows
  if ui.focus ~= "rows" then return nil end
  local at = cursor.place(rows, ui.row)
    or math.max(1, math.min(ui.at or 1, #rows))
  ui.row, ui.at = rows[at] and rows[at].id, at
  return at
end

-- Says why there are no rows. The cursor can be on that too.
local function instead(ui, y, text)
  text = rex.text.truncate(text, ui.width)
  if settle(ui, {}) then
    highlight(ui.frame, 3, y, text)
  else
    ui.frame:print(3, y, dim(text))
  end
end

-- How full something is: a line, and the rest of the way to full behind it.
local function meter(frame, x, y, width, level, color)
  local done, rest = reading.line(level or 0, width)
  frame:print(x, y, style{ fg = color }(done), faint(rest))
end

-- The ID of the tile with the cursor, or nil if that is on another machine.
local function chosen(ui, machine)
  if ui.machine ~= machine.id then return nil end
  local stops = M.stops(machine)
  return stops[cursor.tile(stops, ui.tile)].id
end

-- What to say about a machine as a whole: how long it has been up.
local function status(ui, machine)
  if ui.paused then return "paused", warm end
  local uptime = machine.now and machine.now.uptime
  return uptime and "up " .. reading.duration(uptime) or "", dim
end

-- A machine's tiles, each on a line: a name, a value, a bar and a note. In a
-- narrow card, the bar goes below the name.
local function grid(ui, x, y, plan, machine)
  local frame, at = ui.frame, chosen(ui, machine)
  local below = plan.step == 2
  local wide = below and plan.bar or layout.NAME + layout.VALUE
  for _, tile in ipairs(M.tiles(machine)) do
    local alert = tile.resource ~= "network" and tile.value or nil
    local _, _, color = tint(tile.resource, alert)
    if at == tile.id then
      highlight(frame, x, y, tile.name, color)
    else
      frame:print(x, y, dim(tile.name))
    end
    right(frame, x, wide, y, bold, tile.text)
    local bar = below and x or x + wide + 2
    meter(frame, bar, y + plan.step - 1, plan.bar, tile.level, color)
    if plan.note and tile.note then
      frame:print(bar + plan.bar + 2, y,
        dim(rex.text.truncate(tile.note, layout.NOTE)))
    end
    ui.targets[#ui.targets + 1] = {
      x = x - 1, y = y, width = plan.width - 4, height = plan.step,
      action = { type = "open", machine = machine.id, tile = tile.id },
    }
    y = y + plan.step + plan.gap
  end
end

-- What the keys do, as far as there is room for it.
local function footer(ui, keys)
  if ui.frame.height < 4 then return end
  local text = ""
  for _, key in ipairs(keys) do
    local longer = text .. (text ~= "" and "   " or "") .. key
    if rex.text.width(longer) > ui.frame.width - 4 then break end
    text = longer
  end
  ui.frame:print(3, ui.frame.height, dim(text))
end

function M.message(frame, title, text, problem)
  frame:print(3, 1, bold(rex.text.truncate(title, frame.width - 3)))
  text = rex.text.truncate(text, frame.width - 3)
  frame:print(3, 2, (problem and warm or dim)(text))
end

-- The top of a page: a line with the machines, and one with the pages of this
-- one. Pages that don't fit go to the next line. Returns the next free row.
local function header(ui, list, machine, current)
  local frame, edge = ui.frame, 3 + ui.width
  local note, look = status(ui, machine)
  local x, y = 3, 1
  local function name(text, here, focused, color, action)
    if here and focused then
      highlight(frame, x, y, text, color)
    else
      frame:print(x, y,
        (here and style{ fg = color, bold = true } or dim)(text))
    end
    ui.targets[#ui.targets + 1] = {
      x = x - 1, y = y, width = rex.text.width(text) + 2, action = action,
    }
    x = x + rex.text.width(text) + 3
  end

  local length = 6 -- "All" and the space after it
  for _, one in ipairs(list) do
    length = length + rex.text.width(one.name) + 3
  end
  local some = not ui.alone and length + rex.text.width(note) > ui.width
  if not ui.alone then name("All", false, false, nil, { type = "back" }) end
  for _, one in ipairs(some and { machine } or list) do
    local text = rex.text.truncate(one.name, math.max(1, edge - x))
    name(text, one == machine, ui.focus == "machines", nil,
      { type = "open", machine = one.id, tile = ui.tile })
  end
  if some then
    local at = cursor.place(list, machine.id)
    note, look = ("%d of %d"):format(at, #list), dim
  end
  if x + rex.text.width(note) <= edge then
    right(frame, 3, ui.width, 1, look, note)
  end

  x, y = 3, 2
  for _, page in ipairs(M.pages(machine)) do
    local title = TITLES[page]
    if x > 3 and x + #title > edge then x, y = 3, y + 1 end
    name(title, page == current, ui.focus == "pages", colors[page],
      { type = "open", machine = machine.id, tile = page })
  end
  return y + 2
end

-- Digits three lines high, for the number that a page is about.
local DIGITS = {
  ["0"] = "█▀█,█ █,▀▀▀", ["1"] = "▀█, █, ▀", ["2"] = "▀▀█,█▀▀,▀▀▀",
  ["3"] = "▀▀█, ▀█,▀▀▀", ["4"] = "█ █,▀▀█,  ▀", ["5"] = "█▀▀,▀▀█,▀▀▀",
  ["6"] = "█▀▀,█▀█,▀▀▀", ["7"] = "▀▀█,  █,  ▀", ["8"] = "█▀█,█▀█,▀▀▀",
  ["9"] = "█▀█,▀▀█,▀▀▀", ["."] = " , ,▀",
}

-- Prints a number large, with its unit at its foot. Returns the next column.
local function numeral(frame, x, y, text, look)
  local number, unit = text:match("^([%d.]+) ?(.*)$")
  for digit in number:gmatch(".") do
    local wide, line = 0, 0
    for cells in DIGITS[digit]:gmatch("[^,]+") do
      frame:print(x, y + line, look(cells))
      wide, line = math.max(wide, rex.text.width(cells)), line + 1
    end
    x = x + wide + 1
  end
  frame:print(x, y + 2, dim(unit))
  return x + rex.text.width(unit)
end

local AXIS = 11 -- columns for the scale beside a graph

local function ago(seconds)
  if seconds < 60 then return ("%d s ago"):format(seconds) end
  return ("%.0f min ago"):format(seconds / 60)
end

-- The top of a page: what it is about in one number, notes beside it, and
-- history below it. Returns the next free row.
local function hero(ui, y, height, page)
  local frame = ui.frame
  local x = numeral(frame, 3, y, page.text, page.look) + 4
  local beside = true
  for _, note in ipairs(page.notes) do
    beside = beside and x + rex.text.width(note) <= 3 + ui.width
  end
  for i, note in ipairs(page.notes) do
    if beside then
      frame:print(x, y + 2 - #page.notes + i, dim(note))
    else
      frame:print(3, y + 2 + i, dim(rex.text.truncate(note, ui.width)))
    end
  end
  y = y + 4 + (beside and 0 or #page.notes)
  if height == 0 then return y end
  if page.full then
    meter(frame, 3, y, ui.width, page.full / 100, page.color)
    return y + 2
  end
  local width = ui.width - (ui.width >= 3 * AXIS and AXIS or 0)
  local top = page.top or ceiling(page.values, width)
  area(frame, 3, y, width, height, page.values, top, page.color)
  if ui.width >= 3 * AXIS then -- the scale
    local label = page.top and rounded or rate
    frame:print(width + 5, y, dim(label(top)))
    if height > 4 then
      frame:print(width + 5, y + math.floor(height / 2), dim(label(top / 2)))
    end
    if height > 1 then frame:print(width + 5, y + height - 1, dim("0")) end
  end
  frame:print(3, y + height, dim(ago((width - 1) * settings.interval)))
  right(frame, 3, width, y + height, dim, "now")
  return y + height + 2
end

-- The least of 25, 50 and 100 that is above what a graph shows, so that a
-- machine at rest still has a shape.
local function scale(values, width)
  local most = 0
  for i = math.max(1, #values - width + 1), #values do
    most = math.max(most, values[i])
  end
  return most <= 20 and 25 or most <= 45 and 50 or 100
end

-- What a resource's page has at its top: one for each card or volume.
local function pages(ui, machine, resource)
  local now, history, out = machine.now, machine.history, {}
  local function add(value, page)
    local look, _, color = tint(resource, value)
    page.name = page.name or page.notes[1]
    page.text = page.text or rounded(value or 0)
    page.look, page.color = look, color
    out[#out + 1] = page
  end
  if resource == "cpu" then
    add(now.cpu, {
      values = history.cpu, top = scale(history.cpu, ui.width - AXIS),
      notes = { ("%d threads"):format(now.cores or 0) },
    })
  elseif resource == "memory" and now.memory then
    add(reading.share(now.memory), {
      values = history.memory, top = 100, notes = { of(now.memory) },
    })
  elseif resource == "gpu" then
    for _, gpu in ipairs(now.gpus or {}) do
      local values, notes = history.gpus[gpu.index] or {}, { gpu.name }
      local size = gpu.used and gpu.total and of(gpu)
      local note = gpu_note(gpu)
      if note ~= "" then notes[2] = note end
      add(gpu.use or 0, {
        values = values, top = scale(values, ui.width - AXIS), notes = notes,
        size = size, small = minor(now.gpus, gpu),
        vram = reading.vram(gpu),
      })
    end
  elseif resource == "disk" then
    local found = machine.details.disk
    for _, volume in ipairs(found and found.volumes or { now.disk }) do
      local value = reading.share(volume)
      add(value, {
        full = value, notes = { volume.name, of(volume) }, size = of(volume),
      })
    end
  elseif resource == "network" and now.rates then
    add(nil, {
      text = rate(now.rates.received + now.rates.sent),
      values = history.network,
      notes = {
        "↓ " .. rate(now.rates.received), "↑ " .. rate(now.rates.sent),
      },
    })
  end
  return out
end

-- How full a card's memory is, in a line. Returns the next free row.
local function vram(ui, y, page)
  local frame, color = ui.frame, select(3, tint("gpu", page.vram))
  local value = rounded(page.vram)
  local x = 3 + layout.NAME + layout.VALUE + 2
  local width = 3 + ui.width - x - rex.text.width(page.size) - 2
  frame:print(3, y, dim("VRAM"))
  right(frame, 3, layout.NAME + layout.VALUE, y, bold, value)
  if width >= 8 then
    meter(frame, x, y, width, page.vram / 100, color)
    x = x + width + 2
  end
  frame:print(x, y, dim(page.size))
  return y + 2
end

-- What a resource looks like as a whole. Returns the next free row.
local function summary(ui, y, machine, resource)
  local all, big = pages(ui, machine, resource), 0
  for _, page in ipairs(all) do big = big + (page.small and 0 or 1) end
  local height = math.floor((ui.frame.height - y - 10) / 3)
  height = math.max(0, math.min(big > 1 and 3 or 10, height))
  if resource == "disk" then height = math.min(1, height) end
  local lines = {}
  for i, page in ipairs(all) do
    -- The first always shows whole. Small ones, and those that would leave no
    -- room for the programs, get a line each.
    if i == 1 or not page.small and y + height + 12 < ui.frame.height then
      y = hero(ui, y, height, page)
      if page.vram then y = vram(ui, y, page) end
    else
      lines[#lines + 1] = page
    end
  end
  for _, page in ipairs(lines) do
    if y + 4 > ui.frame.height then break end
    local text = page.name .. "   " .. page.text
    if page.size then text = text .. "   " .. page.size end
    ui.frame:print(3, y, dim(rex.text.truncate(text, ui.width)))
    y = y + 1
  end
  return #lines > 0 and y + 1 or y
end

-- The programs, as groups and, for open groups, their members. Also returns
-- which of the two columns, a and b, any of them has.
local function rows_of(uses, sort, opened)
  local rows, busy, has = {}, {}, {}
  for _, use in ipairs(uses) do -- leave out what isn't using it at all
    if (use.a or 0) + (use.b or 0) > 0 then
      busy[#busy + 1] = use
      has.a, has.b = has.a or use.a ~= nil, has.b or use.b ~= nil
    end
  end
  for _, group in ipairs(reading.groups(busy, sort)) do
    local many = #group.members > 1
    group.id = "group:" .. group.name
    group.open = many and opened[group.name]
    group.count = many and #group.members or nil
    rows[#rows + 1] = group
    if group.open then
      for _, member in ipairs(group.members) do
        rows[#rows + 1] = {
          id = "pid:" .. member.pid, pid = member.pid, member = true,
          name = "PID " .. member.pid, a = member.a, b = member.b,
        }
      end
    end
  end
  return rows, has
end

-- What the programs of a resource can be sorted by, the usual one first.
function M.sorts(resource, kind, tile)
  local columns = COLUMNS[kind] or COLUMNS[resource]
  if #columns == 1 then return { "a" } end
  if tile and tile:find("^vram") then return { "b", "a" } end
  return columns.sort and { columns.sort, "a", "b" } or { "a", "b" }
end

local function programs(ui, y, found, resource)
  local frame = ui.frame
  local room = frame.height - y - 2 -- a heading above and the keys below
  if room < 1 then return end
  if not found or not found.uses then
    return instead(ui, y, found and found.problem
      or "Finding out which programs use it…")
  end
  local columns = COLUMNS[found.kind] or COLUMNS[resource]
  local sort = ui.sort[resource] or M.sorts(resource, found.kind, ui.tile)[1]
  local rows, has = rows_of(found.uses, sort, ui.opened)
  if #rows == 0 then
    return instead(ui, y, "No program is using it right now.")
  end
  -- Not every system tells both things, and a narrow pane has room for one.
  if ui.width < 46 and has.a and has.b then
    has[sort == "b" and "a" or "b"] = nil
  elseif sort ~= "sum" and not has[sort] then
    sort = has.a and "a" or "b"
  end

  local cell, count = 13, 0
  for i = #columns, 1, -1 do
    local key = i == 1 and "a" or "b"
    if has[key] then
      local x = 3 + ui.width - cell * (count + 1)
      count = count + 1
      frame:print(x, y, (sort == key and plain or dim)(
        pad(columns[i].title, cell)))
      ui.targets[#ui.targets + 1] = {
        x = x, y = y, width = cell, action = { type = "sort", key = key },
      }
    end
  end
  local first = 3 + ui.width - cell * count
  local name_width = first - 4

  local at = settle(ui, rows)
  ui.top = math.max(1, math.min(ui.top or 1, #rows - room + 1))
  if at and ui.follow then -- keep the cursor in view
    ui.top = math.max(at - room + 1, math.min(ui.top, at))
  end

  local _, _, color = tint(resource)
  for i = ui.top, math.min(#rows, ui.top + room - 1) do
    local row, line = rows[i], y + 1 + i - ui.top
    local selected = i == at
    local shade = selected and colors.track or nil
    local normal = style{ bg = shade }
    local quiet = style{ bg = shade, dim = true }
    if selected then
      ui.expands = row.count ~= nil
      frame:print(2, line, normal((" "):rep(ui.width + 2)))
    end
    local lead = row.member and "  " or ""
    local count = row.count and " ×" .. row.count or ""
    local width = name_width - #lead - rex.text.width(count)
    local name = rex.text.truncate(row.name, math.max(1, width))
    local look = selected and style{ fg = color, bg = shade, bold = true }
      or row.member and quiet or normal
    frame:print(3 + #lead, line, look(name), quiet(count))
    local x = first
    for c, column in ipairs(columns) do
      local key = c == 1 and "a" or "b"
      if has[key] then
        local value = row[key]
        local less = row.member or not value or value == 0
          or c == 2 and has.a and sort ~= "b"
        local text = value and column.text(value) or ""
        frame:print(x, line, (less and quiet or normal)(pad(text, cell)))
        x = x + cell
      end
    end
    ui.targets[#ui.targets + 1] = {
      x = 2, y = line, width = ui.width + 2, row = row.id,
      action = row.count and { type = "toggle", name = row.name }
        or { type = "select" },
    }
  end
  if #rows > room then
    local place = ("%d–%d of %d"):format(
      ui.top, math.min(#rows, ui.top + room - 1), #rows)
    right(frame, 3, ui.width, frame.height, dim, place)
  end
end

local LABEL = 18 -- columns for what a graph on the overview is about

-- The history of all of a machine's resources, above each other so that what
-- happened at the same time lines up. Shading shows how high each can go.
local function overview(ui, y, machine)
  local frame, all = ui.frame, M.tiles(machine)
  local beside = ui.width >= 44
  local room = frame.height - y - 1 -- the times and the keys go below
  local each = math.floor(room / math.max(1, #all))
  local lines = beside and 0 or 1
  local gap = each >= lines + 3 and 1 or 0
  local tall = math.max(1, math.min(8, each - lines - gap))
  local x = beside and 3 + LABEL or 3
  local width = 3 + ui.width - x - (beside and AXIS or 0)
  local step, rows = lines + tall + gap, {}
  for i, tile in ipairs(all) do
    if y + i * step - gap < frame.height then rows[i] = tile end
  end
  local at = settle(ui, rows)
  for i, tile in ipairs(rows) do
    local _, strong, color = tint(tile.resource,
      tile.resource ~= "network" and tile.value or nil)
    if i == at then
      highlight(frame, 3, y, tile.name, color)
    else
      frame:print(3, y, strong(tile.name))
    end
    if beside and tall > 1 then
      frame:print(3, y + 1, bold(tile.text))
      if tile.note and tall > 2 then
        frame:print(3, y + 2, dim(rex.text.truncate(tile.note, LABEL - 2)))
      end
    else
      frame:print(12, y, bold(tile.text))
    end
    local top = tile.resource == "network" and ceiling(tile.past, width)
    area(frame, x, y + lines, width, tall, tile.past, top or 100, color)
    if beside then
      frame:print(x + width + 2, y, dim(top and short_rate(top) or "100%"))
    end
    ui.targets[#ui.targets + 1] = {
      x = 3, y = y, width = ui.width, height = lines + tall, row = tile.id,
      action = { type = "open", machine = machine.id, tile = tile.id },
    }
    y = y + step
  end
  frame:print(x, y - gap, dim(ago((width - 1) * settings.interval)))
  right(frame, x, width, y - gap, dim, "now")
end

-- One page of a machine: all of it, or a resource and the programs behind it.
local function details(ui, list, machine, page)
  local y = header(ui, list, machine, page)
  if not machine.now then
    local why = machine.problem or "Waiting for a reading…"
    ui.frame:print(3, y, dim(rex.text.truncate(why, ui.width)))
  elseif page == "overview" then
    overview(ui, y, machine)
  else
    programs(ui, summary(ui, y, machine, page), machine.details[page], page)
  end
  local keys = {}
  local function key(when, text) if when then keys[#keys + 1] = text end end
  if ui.focus == "machines" then
    key(true, "←→ device")
    key(true, "↓ pages")
    key(true, "↵ back")
  elseif ui.focus == "rows" then
    key(true, "↑↓ move")
    key(page == "overview" or ui.expands, "↵ open")
    key(not ui.alone, "⌫ back")
    key(true, "←→ page")
  else
    key(true, "←→ page")
    key(#ui.order > 0, page == "overview" and "↓ graphs" or "↓ programs")
    key(not ui.alone, "↵ back")
    key(not ui.alone, "↑ devices")
  end
  footer(ui, keys)
end

-- A machine's tile as just its value.
local function small(ui, x, y, machine, tile, at)
  local alert = tile.resource ~= "network" and tile.value or nil
  local look, _, color = tint(tile.resource, alert)
  if at == tile.id then
    highlight(ui.frame, x, y, tile.text, color)
  else
    ui.frame:print(x, y, look(tile.text))
  end
  ui.targets[#ui.targets + 1] = {
    x = x - 1, y = y, width = 10,
    action = { type = "open", machine = machine.id, tile = tile.id },
  }
end

local function place(tile)
  for i, resource in ipairs(M.RESOURCES) do
    if tile.resource == resource then return i end
  end
end

local COLUMN = 10 -- columns for each tile in the table

-- Every machine as text, for when there is no room for cards: a line each, or
-- when that is too wide, a few. Shows the part of the list with the cursor.
local function brief(ui, list)
  local frame, columns, seen = ui.frame, {}, {}
  for _, machine in ipairs(list) do
    for _, tile in ipairs(M.tiles(machine)) do
      if not seen[tile.id] then columns[#columns + 1] = tile end
      seen[tile.id] = true
    end
  end
  table.sort(columns, function(a, b)
    if place(a) ~= place(b) then return place(a) < place(b) end
    return a.id < b.id
  end)
  local names = math.min(20, frame.width - COLUMN * #columns - 3)
  local wide = names >= COLUMN
  ui.flat = wide
  local across = math.max(1, math.floor((frame.width - 2) / (COLUMN + 9)))
  local each = wide and 1 or 1 + math.ceil(#columns / across)
  local head = wide and frame.height > 1 and 1 or 0
  local count = math.max(1, math.floor((frame.height - head) / each))
  local at = cursor.place(list, ui.machine) or 1
  local first = math.floor((at - 1) / count) * count
  if head == 1 then
    if #list > count then
      frame:print(3, 1, dim(("%d of %d"):format(at, #list)))
    end
    for i, tile in ipairs(columns) do
      frame:print(3 + names + (i - 1) * COLUMN, 1, dim(tile.name))
    end
  end

  for i = 1, math.min(count, #list - first) do
    local machine = list[first + i]
    local y = head + 1 + (i - 1) * each
    local current = machine.id == ui.machine
    local room = wide and names - 1 or frame.width - 3
    local name = rex.text.truncate(machine.name, math.max(1, room))
    local tiles, chosen_id = M.tiles(machine), chosen(ui, machine)
    if chosen_id == "overview" then
      highlight(frame, 3, y, name)
    else
      frame:print(3, y, (current and bold or plain)(name))
    end
    ui.targets[#ui.targets + 1] = {
      x = 2, y = y, width = math.max(1, room),
      action = { type = "open", machine = machine.id, tile = "overview" },
    }
    if not machine.now then
      local why = machine.problem or "Waiting for a reading…"
      local x = wide and 3 + names or 3
      why = rex.text.truncate(why, math.max(0, frame.width - x))
      frame:print(x, wide and y or y + 1, dim(why))
    end
    for t, tile in ipairs(tiles) do
      if wide then
        local column = cursor.place(columns, tile.id)
        small(ui, 3 + names + (column - 1) * COLUMN, y, machine, tile,
          chosen_id)
      else
        local x = 3 + (t - 1) % across * (COLUMN + 9)
        local line = y + 1 + math.floor((t - 1) / across)
        frame:print(x, line, dim(tile.name))
        small(ui, x + 8, line, machine, tile, chosen_id)
      end
    end
  end
end

-- An outline with the machine's name and how long it has been up in its top
-- edge. The one with the cursor stands out.
local function outline(ui, x, y, width, height, machine)
  local frame, current = ui.frame, ui.machine == machine.id
  local edge = current and plain or dim
  local note, look = status(ui, machine)
  if note ~= "" then note = " " .. note .. " " end
  if width - 7 < rex.text.width(machine.name .. note) then note = "" end
  local name = rex.text.truncate(machine.name, math.max(1, width - 7))
  local line = width - rex.text.width(name) - rex.text.width(note) - 6
  local shade = chosen(ui, machine) == "overview" and colors.track or nil
  frame:print(x, y, edge("╭─"),
    style{ bold = current, bg = shade }(" " .. name .. " "),
    edge(("─"):rep(line)),
    look(note), edge("─╮"))
  for i = 1, height - 2 do
    frame:print(x, y + i, edge("│"))
    frame:print(x + width - 1, y + i, edge("│"))
  end
  frame:print(x, y + height - 1, edge("╰" .. ("─"):rep(width - 2) .. "╯"))
end

-- Every machine as a card. Those that can't be read get a line below.
local function machines(ui, list)
  local frame, cards, broken, sizes = ui.frame, {}, {}, {}
  for _, machine in ipairs(list) do
    if machine.problem and not machine.now then
      broken[#broken + 1] = machine
    else
      cards[#cards + 1] = machine
      sizes[#cards] = machine.now and #M.tiles(machine) or #M.RESOURCES
    end
  end
  local below = #broken > 0 and #broken + 1 or 0
  local plan = layout.cards(sizes, frame.width, frame.height - below - 1)
  if not plan then return brief(ui, list) end
  ui.columns = plan.columns
  local y = 1
  for i, machine in ipairs(cards) do
    local column = (i - 1) % plan.columns
    local row = math.floor((i - 1) / plan.columns) + 1
    local x, height = 2 + column * (plan.width + 1), plan.heights[row]
    outline(ui, x, y, plan.width, height, machine)
    if machine.now then
      grid(ui, x + 3, y + 1 + plan.pad, plan, machine)
      -- After its tiles, which are on top.
      ui.targets[#ui.targets + 1] = {
        x = x, y = y, width = plan.width, height = height,
        action = { type = "open", machine = machine.id, tile = "overview" },
      }
    else
      frame:print(x + 3, y + 1 + plan.pad, dim(
        rex.text.truncate("Waiting for a reading…", plan.width - 6)))
    end
    if column == plan.columns - 1 or i == #cards then y = y + height end
  end
  for i, machine in ipairs(broken) do
    local text = machine.name .. "   " .. machine.problem
    frame:print(3, y + i, dim(rex.text.truncate(text, frame.width - 4)))
  end
  footer(ui, { "↑↓ move", "←→ device", "↵ open" })
end

-- Draws the screen: every machine, or with ui.open, the page of the tile that
-- ui.machine and ui.tile name. ui also holds frame, focus, row, at, top,
-- follow, sort, opened and paused. It gets targets, order, expands, columns,
-- which is how many cards are side by side, and flat, for when each machine
-- has a single line. list has every machine, as { id, name, now, details,
-- history, problem }.
function M.draw(ui, list)
  ui.targets, ui.order, ui.columns, ui.alone = {}, {}, 1, #list == 1
  ui.expands, ui.flat = false, false
  -- Wider than this, a name and its numbers are too far apart to read.
  ui.width = math.min(96, ui.frame.width - 4)
  if ui.open or ui.alone then
    local machine = list[cursor.place(list, ui.machine) or 1]
    details(ui, list, machine, M.page(machine, ui.tile))
  else
    machines(ui, list)
  end
end

return M
