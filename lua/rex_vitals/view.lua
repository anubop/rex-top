-- Draws readings. Nothing here changes a block or asks a machine anything.
-- Whatever can be clicked is added to `targets`, as { x, y, width, height,
-- action, key }. The arrow keys can also select those with a key. block.lua
-- carries the actions out.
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

M.RESOURCES = { "cpu", "memory", "gpu", "disk", "network" }

local function percent(value) return ("%.1f%%"):format(value) end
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
  network = "Network",
}

-- A resource keeps its color until it is nearly used up.
local function tint(resource, value)
  local color = colors[resource]
  if value and value >= settings.alert_at then color = colors.alert end
  return style{ fg = color }, style{ fg = color, bold = true }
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

-- Whether a card is a small one beside a big one, such as the one in a CPU.
-- Only the resource's page has those, on a line each.
local function minor(gpus, gpu)
  return (gpu.total or 0) < (gpus[1].total or 0) / 4
end

-- What to show for a machine, as { name, resource, id, values, top, text }.
local function tiles(machine)
  local now, history, out = machine.now, machine.history, {}
  local function add(name, resource, value, values, id)
    if not shown(resource) then return end
    out[#out + 1] = {
      name = name, resource = resource, id = id or resource, value = value,
      values = values, top = 100, text = ("%.0f%%"):format(value or 0),
    }
  end
  if now.cpu then add("CPU", "cpu", now.cpu, history.cpu) end
  if now.memory then
    add("Memory", "memory", reading.share(now.memory), history.memory)
  end
  local cards = {}
  for _, gpu in ipairs(now.gpus or {}) do
    if not minor(now.gpus, gpu) then cards[#cards + 1] = gpu end
  end
  for _, gpu in ipairs(cards) do
    local number = #cards > 1 and " " .. gpu.index or ""
    add("GPU" .. number, "gpu", gpu.use or 0, history.gpus[gpu.index] or {},
      "gpu" .. gpu.index)
  end
  if now.disk then
    add("Disk", "disk", reading.share(now.disk), history.disk)
  end
  if now.rates and shown("network") then
    add("Network", "network", nil, history.network)
    out[#out].text = rate(now.rates.received + now.rates.sent)
    out[#out].top = nil
  end
  return out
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

-- History as thin vertical bars, the newest at the right.
local function bars(frame, x, y, width, height, values, top, look)
  local count = math.floor((width + 1) / 2)
  local empty = math.max(0, count - #values)
  for i, line in ipairs(reading.graph(values, width, height, top)) do
    -- Spaces are one byte each, so what is empty can be cut off.
    frame:print(x + empty * 2, y + i - 1, look(line:sub(empty * 2 + 1)))
  end
end

local GAP = 3   -- columns between tiles, at least
local TILE = 9  -- columns in a tile, at least

-- A machine's resources side by side: name, value and history, height + 3
-- lines in all.
local function row_of(ui, x, y, width, height, machine)
  local frame, all = ui.frame, tiles(machine)
  local most = math.max(1, math.floor((width + GAP) / (TILE + GAP)))
  local count = math.min(#all, most)
  local cell = math.floor((width + GAP) / math.max(1, count))
  for i = 1, count do
    local tile = all[i]
    local left = x + (i - 1) * cell
    local key = machine.id .. "/" .. tile.id
    local look, strong = tint(tile.resource, tile.value)
    local wide = cell - GAP - (cell - GAP + 1) % 2
    frame:print(left, y, (ui.selected == key and strong or dim)(tile.name))
    frame:print(left, y + 1, bold(tile.text))
    local top = tile.top or ceiling(tile.values, math.floor((wide + 1) / 2))
    bars(frame, left, y + 3, wide, height, tile.values, top, look)
    ui.targets[#ui.targets + 1] = {
      x = left, y = y, width = cell - 1, height = height + 3, key = key,
      action = {
        type = "open", machine = machine.id, resource = tile.resource,
      },
    }
  end
end

local function top_line(ui, x, y, width, name, now)
  local note = ui.paused and "paused"
    or now and now.uptime and "up " .. reading.duration(now.uptime) or ""
  ui.frame:print(x, y, bold(rex.text.truncate(name, math.max(1, width - 12))))
  right(ui.frame, x, width, y, ui.paused and warm or dim, note)
end

local function footer(ui, text)
  if ui.frame.height < 4 then return end
  text = rex.text.truncate(text, math.max(0, ui.frame.width - 3))
  ui.frame:print(3, ui.frame.height, dim(text))
end

function M.message(frame, title, text, problem)
  frame:print(3, 1, bold(rex.text.truncate(title, frame.width - 3)))
  text = rex.text.truncate(text, frame.width - 3)
  frame:print(3, 2, (problem and warm or dim)(text))
end

-- "Name  CPU  Memory  GPU": the way back, and to the other resources.
local function tabs(ui, machine, now, current)
  local frame, x = ui.frame, 3
  local name = rex.text.truncate(machine.name, 20)
  frame:print(x, 1, dim("‹ "), bold(name))
  local width = rex.text.width(name) + 2
  ui.targets[#ui.targets + 1] = {
    x = x, y = 1, width = width, action = { type = "back" },
  }
  x = x + width + 3
  for _, resource in ipairs(M.RESOURCES) do
    local title = TITLES[resource]
    local there = shown(resource)
      and (resource ~= "gpu" or #(now.gpus or {}) > 0)
    if there and x + #title <= frame.width then
      local _, strong = tint(resource)
      local look = resource == current and strong or dim
      frame:print(x, 1, look(title))
      ui.targets[#ui.targets + 1] = {
        x = x - 1, y = 1, width = #title + 2,
        action = {
          type = "open", machine = machine.id, resource = resource,
        },
      }
      x = x + #title + 3
    end
  end
  if ui.paused then right(frame, 3, ui.width, 1, warm, "paused") end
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

local function percent_label(value) return ("%.0f%%"):format(value) end

local function ago(seconds)
  if seconds < 60 then return ("%d s ago"):format(seconds) end
  return ("%.0f min ago"):format(seconds / 60)
end

-- The top of a page: what it is about in one number, two notes beside it, and
-- history below it.
local function hero(ui, y, height, page)
  local frame, look = ui.frame, page.look
  local x = numeral(frame, 3, y, page.text, look) + 4
  for i, note in ipairs(page.notes) do
    local room = math.max(0, 3 + ui.width - x)
    frame:print(x, y + i, dim(rex.text.truncate(note, room)))
  end
  if height > 0 and page.full then
    -- One value along the width: tall up to it, and a faint line after.
    local count = math.floor((ui.width + 1) / 2)
    local full = math.max(1, math.floor(page.full / 100 * count + 0.5))
    for line = 1, height do
      frame:print(3, y + 3 + line, look(("█ "):rep(full)))
    end
    frame:print(3 + full * 2, y + 3 + height,
      dim(("▁"):rep(ui.width - full * 2)))
  elseif height > 0 then
    local width = ui.width - AXIS
    local count = math.floor((width + 1) / 2)
    local top = page.top or ceiling(page.values, count)
    local label = page.top and percent_label or rate
    bars(frame, 3, y + 4, width, height, page.values, top, look)
    -- The scale at the right, and how far back it goes below.
    local right_of = 3 + width + 2
    frame:print(right_of, y + 4, dim(label(top)))
    if height > 4 then
      frame:print(right_of, y + 4 + math.floor(height / 2),
        dim(label(top / 2)))
    end
    if height > 1 then frame:print(right_of, y + 3 + height, dim("0")) end
    frame:print(3, y + 4 + height,
      dim(ago((count - 1) * settings.interval)))
    right(frame, 3, width, y + 4 + height, dim, "now")
  end
end

-- The least of 25, 50 and 100 that is above what a graph shows, so that a
-- machine at rest still has a shape.
local function scale(values, width)
  local most = 0
  for i = math.max(1, #values - math.floor(width / 2)), #values do
    most = math.max(most, values[i])
  end
  return most <= 20 and 25 or most <= 45 and 50 or 100
end

local function pages(ui, now, history)
  local out = {}
  local function add(page) out[#out + 1] = page end
  if now.resource == "cpu" then
    add{
      text = ("%.0f%%"):format(now.cpu or 0), values = history.cpu,
      top = scale(history.cpu, ui.width - AXIS), look = tint("cpu", now.cpu),
      notes = { "", ("%d threads"):format(now.cores or 0) },
    }
  elseif now.resource == "memory" and now.memory then
    local value = reading.share(now.memory)
    add{
      text = ("%.0f%%"):format(value), values = history.memory, top = 100,
      look = tint("memory", value), notes = { "", of(now.memory) },
    }
  elseif now.resource == "gpu" then
    for _, gpu in ipairs(now.gpus or {}) do
      if minor(now.gpus, gpu) then break end -- the biggest come first
      local values, note = history.gpus[gpu.index] or {}, gpu_note(gpu)
      if gpu.used and gpu.total then
        note = of(gpu) .. (note ~= "" and "   " or "") .. note
      end
      add{
        text = ("%.0f%%"):format(gpu.use or 0), values = values,
        top = scale(values, ui.width - AXIS), look = tint("gpu", gpu.use),
        notes = note ~= "" and { gpu.name, note } or { "", gpu.name },
      }
    end
  elseif now.resource == "disk" then
    for _, volume in ipairs(now.volumes or { now.disk }) do
      local value = reading.share(volume)
      add{
        text = ("%.0f%%"):format(value), full = value,
        look = tint("disk", value), notes = { volume.name, of(volume) },
      }
    end
  elseif now.resource == "network" and now.rates then
    add{
      text = rate(now.rates.received + now.rates.sent),
      values = history.network, look = tint("network"),
      notes = {
        "↓ " .. rate(now.rates.received), "↑ " .. rate(now.rates.sent),
      },
    }
  end
  return out
end

local function small_card(ui, y, gpu)
  local note = gpu.used and gpu.total and "   " .. of(gpu) or ""
  local text = ("%s   %.0f%%%s"):format(gpu.name, gpu.use or 0, note)
  ui.frame:print(3, y, dim(rex.text.truncate(text, ui.width)))
end

-- What a resource looks like as a whole. Returns the next free row.
local function summary(ui, y, now, history)
  local all = pages(ui, now, history)
  local height = math.floor((ui.frame.height - 13) / 3)
  height = math.max(0, math.min(#all > 1 and 3 or 6, height))
  if now.resource == "disk" then height = math.min(2, height) end
  for i, page in ipairs(all) do
    -- The first always shows. More need room for programs below them.
    if i > 1 and y + height + 10 > ui.frame.height then break end
    hero(ui, y, height, page)
    y = y + height + (height > 0 and 5 or 4)
    if height > 0 and not page.full then y = y + 1 end -- the times
  end
  if now.resource == "gpu" then
    local before = y
    for _, gpu in ipairs(now.gpus or {}) do
      if minor(now.gpus, gpu) and y + 8 < ui.frame.height then
        small_card(ui, y, gpu)
        y = y + 1
      end
    end
    if y > before then y = y + 1 end
  end
  return y
end

-- The programs, as groups and, for open groups, their members. Also returns
-- which of the two columns, a and b, any of them has.
local function rows_of(now, sort, opened)
  local rows, busy, has = {}, {}, {}
  for _, use in ipairs(now.uses) do -- leave out what isn't using it at all
    if (use.a or 0) + (use.b or 0) > 0 then
      busy[#busy + 1] = use
      has.a, has.b = has.a or use.a ~= nil, has.b or use.b ~= nil
    end
  end
  for _, group in ipairs(reading.groups(busy, sort)) do
    local many = #group.members > 1
    group.key = "group:" .. group.name
    group.open = many and opened[group.name]
    group.count = many and #group.members or nil
    rows[#rows + 1] = group
    if group.open then
      for _, member in ipairs(group.members) do
        rows[#rows + 1] = {
          key = "pid:" .. member.pid, pid = member.pid, member = true,
          name = "PID " .. member.pid, a = member.a, b = member.b,
        }
      end
    end
  end
  return rows, has
end

local function programs(ui, y, now, resource)
  local frame = ui.frame
  local room = frame.height - y - 3 -- a heading above and the keys below
  if room < 1 then return end
  if not now.uses then
    local text = now.problem or "Finding out which programs use it…"
    frame:print(3, y, dim(rex.text.truncate(text, frame.width - 4)))
    return
  end
  local columns = COLUMNS[now.kind] or COLUMNS[resource]
  local sort = ui.sort or columns.sort or "a"
  local rows, has = rows_of(now, sort, ui.opened)
  if #rows == 0 then
    frame:print(3, y, dim("No program is using it right now."))
    return
  end

  -- Not every system tells both things.
  local cell, count = 13, 0
  for i = #columns, 1, -1 do
    local key = i == 1 and "a" or "b"
    if columns[i] and has[key] then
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
  local name_width = first - 5

  -- Keep the selected row in view.
  local at
  ui.order = {}
  for i, row in ipairs(rows) do
    ui.order[i] = row.key
    if row.key == ui.selected then at = i end
  end
  ui.top = math.max(1, math.min(ui.top or 1, #rows - room + 1))
  if at and ui.follow then
    ui.top = math.max(at - room + 1, math.min(ui.top, at))
  end

  local function size(row)
    if sort == "sum" then return (row.a or 0) + (row.b or 0) end
    return row[sort] or 0
  end
  local most = size(rows[1])
  for i = ui.top, math.min(#rows, ui.top + room - 1) do
    local row, line = rows[i], y + 1 + i - ui.top
    if most > 0 and not row.member then
      -- Short of full height, so that bars on neighboring lines don't touch.
      local bar = reading.column(size(row) / most * 0.88, 1)[1]
      frame:print(3, line, tint(resource)(bar))
    end
    local selected = row.key == ui.selected
    local lead = row.member and "    " or "  "
    local count = row.count and " ×" .. row.count or ""
    local width = name_width - #lead - rex.text.width(count)
    local name = rex.text.truncate(row.name, math.max(1, width))
    local _, strong = tint(resource)
    local look = selected and strong or row.member and dim or plain
    frame:print(3 + #lead, line, look(name), dim(count))
    local x = first
    for c, column in ipairs(columns) do
      local key = c == 1 and "a" or "b"
      if has[key] then
        local value = row[key]
        local quiet = row.member or not value or value == 0
          or c == 2 and sort ~= "b"
        local text = value and column.text(value) or ""
        frame:print(x, line, (quiet and dim or plain)(pad(text, cell)))
        x = x + cell
      end
    end
    ui.targets[#ui.targets + 1] = {
      x = 2, y = line, width = ui.width + 1, key = row.key,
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

-- One resource of one machine, and the programs that use it.
local function details(ui, machine, resource)
  local now = machine.now
  tabs(ui, machine, now, resource)
  if now.resource ~= resource then -- another machine's answer is on its way
    local waiting = { resource = resource, uses = false }
    now = setmetatable(waiting, { __index = now })
  end
  local y = summary(ui, 3, now, machine.history)
  programs(ui, y, now, resource)
  footer(ui, (ui.alone and "↑↓ program" or "↑↓ device   jk program")
    .. "   ←→ resource   ↵ expand   esc back")
end

-- One machine: its resources, then its busiest programs.
local function overview(ui, machine, alone)
  local frame, now = ui.frame, machine.now
  local width = ui.width
  top_line(ui, 3, 1, width, (alone and "" or "‹ ") .. machine.name, now)
  if not alone then
    ui.targets[#ui.targets + 1] = {
      x = 3, y = 1, width = 24, action = { type = "back" },
    }
  end
  local height = math.max(1, math.min(6, math.floor((frame.height - 7) / 2)))
  row_of(ui, 3, 3, width, height, machine)
  local y = height + 8
  local room = math.min(6, frame.height - y - 1)
  if now.resource == "cpu" and now.uses then
    local groups = reading.groups(now.uses, "a")
    for i = 1, math.min(room, #groups) do
      local group = groups[i]
      local name = rex.text.truncate(group.name, math.max(1, width - 26))
      frame:print(3, y + i - 1, name)
      frame:print(3 + width - 24, y + i - 1, pad(percent(group.a), 12),
        dim(pad(reading.bytes(group.b), 12)))
      ui.targets[#ui.targets + 1] = {
        x = 3, y = y + i - 1, width = width,
        action = {
          type = "open", machine = machine.id, resource = "cpu",
          select = "group:" .. group.name,
        },
      }
    end
  end
  footer(ui, alone and "←→ resource   ↵ open"
    or "↑↓ device   ←→ resource   ↵ open   esc back")
end

-- Every machine on a line of its own, for when there isn't room for more.
local function brief(ui, list)
  local frame, columns, at = ui.frame, {}, {}
  for _, machine in ipairs(list) do
    for _, tile in ipairs(machine.now and tiles(machine) or {}) do
      if not at[tile.id] then
        columns[#columns + 1] = tile
        at[tile.id] = 0
      end
    end
  end
  local function place(tile)
    for i, resource in ipairs(M.RESOURCES) do
      if tile.resource == resource then return i end
    end
  end
  table.sort(columns, function(a, b)
    if place(a) ~= place(b) then return place(a) < place(b) end
    return a.id < b.id
  end)
  local names = math.max(10, math.min(20, frame.width - 10 * #columns - 4))
  for i, tile in ipairs(columns) do
    at[tile.id] = 3 + names + (i - 1) * 10
    if at[tile.id] + 9 <= frame.width then
      frame:print(at[tile.id], 1, dim(tile.name))
    end
  end

  for i, machine in ipairs(list) do
    local y = i + 1
    if y > frame.height then break end
    -- Coming back from a machine, one of its resources is still selected.
    if (ui.selected or ""):match("^(.*)/") == machine.id then
      ui.selected = machine.id
    end
    local look = ui.selected == machine.id and bold or plain
    frame:print(3, y, look(rex.text.truncate(machine.name, names - 1)))
    if machine.now then
      for _, tile in ipairs(tiles(machine)) do
        local x = at[tile.id]
        if x + 9 <= frame.width then
          local value = (tile.value or 0) / 100
          local bar = tile.value and reading.column(value * 0.88, 1)[1]
          frame:print(x, y, tint(tile.resource, tile.value)(bar or ""),
            bar and " " or "", tile.text)
        end
      end
      ui.targets[#ui.targets + 1] = {
        x = 2, y = y, width = frame.width - 2, key = machine.id,
        action = { type = "open", machine = machine.id },
      }
    else
      local why = machine.problem or "Waiting for a reading…"
      why = rex.text.truncate(why, math.max(0, frame.width - names - 3))
      frame:print(3 + names, y, dim(why))
    end
  end
end

-- An outline with the machine's name and how long it has been up in its top
-- edge. The one with the selection stands out.
local function outline(ui, x, y, width, height, machine)
  local frame, now = ui.frame, machine.now
  local chosen = (ui.selected or ""):match("^(.*)/") == machine.id
  local edge = chosen and plain or dim
  local note = ui.paused and "paused"
    or now and now.uptime and "up " .. reading.duration(now.uptime) or ""
  if note ~= "" then note = " " .. note .. " " end
  local name = rex.text.truncate(machine.name, math.max(1, width - 20))
  local line = width - rex.text.width(name) - rex.text.width(note) - 6
  frame:print(x, y, edge("╭─ "), bold(name), edge(" " .. ("─"):rep(line)),
    (ui.paused and warm or dim)(note), edge("─╮"))
  for i = 1, height - 2 do
    frame:print(x, y + i, edge("│"))
    frame:print(x + width - 1, y + i, edge("│"))
  end
  frame:print(x, y + height - 1, edge("╰" .. ("─"):rep(width - 2) .. "╯"))
end

local FRAME = 6 -- lines in a card besides its bars

-- Every machine as a card, in as many columns as fit.
local function machines(ui, list)
  local frame = ui.frame
  local columns = math.max(1, math.min(#list, math.floor(frame.width / 64)))
  local rows = math.ceil(#list / columns)
  local width = math.floor((frame.width - 1 - columns) / columns)
  local height = math.floor((frame.height - 1) / rows) - FRAME
  height = math.min(6, height)
  ui.columns = columns
  if height < 2 or width < 30 then return brief(ui, list) end
  for i, machine in ipairs(list) do
    local x = 2 + (i - 1) % columns * (width + 1)
    local y = 1 + math.floor((i - 1) / columns) * (height + FRAME)
    outline(ui, x, y, width, height + FRAME, machine)
    if machine.now then
      ui.targets[#ui.targets + 1] = {
        x = x, y = y, width = width,
        action = { type = "open", machine = machine.id },
      }
      row_of(ui, x + 3, y + 2, width - 6, height, machine)
    else
      local why = machine.problem or "Waiting for a reading…"
      frame:print(x + 3, y + 2, dim(rex.text.truncate(why, width - 6)))
    end
  end
  footer(ui, "↑↓ device   ←→ resource   ↵ open")
end

-- Draws the screen that ui.machine and ui.resource name. ui holds frame,
-- selected, top, sort, opened and paused, and gets targets and order. list
-- has every machine, as { id, name, now, history, problem }.
function M.draw(ui, list)
  ui.targets, ui.order, ui.alone = {}, nil, #list == 1
  -- Wider than this, a name and its numbers are too far apart to read.
  ui.width = math.min(96, ui.frame.width - 4)
  local shown = #list == 1 and list[1] or nil
  for _, machine in ipairs(list) do
    if machine.id == ui.machine and machine.now then shown = machine end
  end
  if shown and ui.resource then
    details(ui, shown, ui.resource)
  elseif shown then
    overview(ui, shown, #list == 1)
  else
    machines(ui, list)
  end
  if not ui.order then
    ui.order = {}
    for _, target in ipairs(ui.targets) do
      if target.key then ui.order[#ui.order + 1] = target.key end
    end
  end
end

return M
