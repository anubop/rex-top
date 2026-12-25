-- Declares the block types. "monitor" is the one to open. The others have
-- nothing to show: others.lua says what they are for.
local cursor = require("rex_vitals.cursor")
local machine = require("rex_vitals.machine")
local others = require("rex_vitals.others")
local reading = require("rex_vitals.reading")
local view = require("rex_vitals.view")

local HERE = "here" -- the ID of the machine that runs the block
-- Seconds until a probe that nobody reads closes itself, for when the block
-- that used it is gone without a word.
local UNREAD = math.max(30, 3 * rex.settings.interval)
local STALE = 60 -- seconds for which a page may show what it had last time

local read = {
  description = "Return this machine's newest reading as JSON. Pass a"
    .. " resource (cpu, memory, gpu, disk or network) for the programs"
    .. " that use it.",
  args = {
    type = "object",
    properties = {
      resource = { type = "string", enum = rex.json.array(view.RESOURCES) },
    },
  },
  run = function(_, args) return machine.read(args and args.resource) end,
}

rex.block_type{
  name = "anubop.vitals.probe",
  title = "Vitals Probe",
  description = "Reads this machine for a Vitals block on another one.",
  create = function(self)
    machine.join(self.id, function() end)
    self.asked = rex.time.monotonic()
    self:every(5, function()
      if rex.time.monotonic() - self.asked > UNREAD then self:close() end
    end)
  end,
  close = function(self) machine.leave(self.id) end,
  methods = {
    read = {
      description = read.description, args = read.args,
      run = function(self, args)
        self.asked = rex.time.monotonic()
        return read.run(self, args)
      end,
    },
    stop = {
      description = "Close this probe.",
      run = function(self)
        self:after(0, function() self:close() end)
      end,
    },
  },
  draw = function(_, frame)
    view.message(frame, "Vitals Probe", "A Vitals block uses this.")
  end,
}

rex.block_type{
  name = "anubop.vitals.link",
  title = "Vitals Link",
  description = "Asks another machine for a Vitals block on this one.",
  create = others.linked,
  close = others.unlinked,
  draw = function(_, frame)
    view.message(frame, "Vitals Link", "A Vitals block uses this.")
  end,
}

-- Every machine, this one first.
local function list(self)
  local all = { self.mine }
  for _, other in ipairs(self.others.machines) do
    if not other.duplicate then
      other.details = other.details or {}
      other.history = other.history or reading.history()
      all[#all + 1] = other
    end
  end
  return all
end

-- The machine with the cursor, and whether it is the only one. A block that
-- was restored may have to wait for that machine to turn up.
local function current(self)
  local all = list(self)
  return all[cursor.place(all, self.ui.machine) or 1], #all == 1
end

-- The page on screen, or nil on the main one. The only machine is always on a
-- page of its own.
local function page(self)
  local one, alone = current(self)
  return (self.ui.open or alone) and view.page(one, self.ui.tile) or nil
end

-- The resource whose programs are on screen for a machine, or nil.
local function wanted(self, one)
  local open = page(self)
  if open == "overview" or current(self) ~= one then return nil end
  return open
end

-- Keeps a reading. A paused block only takes what its page still lacks.
local function keep(self, one, now)
  local paused, details = self.ui.paused, one.details
  if (now.uses or now.problem) and not (paused and details[now.resource]) then
    details[now.resource] = {
      uses = now.uses, kind = now.kind, volumes = now.volumes,
      problem = now.problem, at = rex.time.monotonic(),
    }
  end
  if not paused or not one.now then one.now = now end
end

local function update(self)
  local ui, mine, newest = self.ui, self.mine, machine.latest
  if newest and newest ~= self.newest and not ui.paused then
    reading.remember(mine.history, newest)
  end
  local first = not self.newest
  self.newest = newest or self.newest
  local now = machine.read(wanted(self, mine))
  mine.problem = now.problem and not now.ready and now.problem or nil
  if now.ready then
    mine.name = now.host or mine.name
    keep(self, mine, now)
  elseif not ui.paused then
    mine.now = nil
  end
  if first and (newest or mine.problem) then self.others:tick() end
  self:redraw()
end

-- An answer from another machine. Keys ask for more of them than the timer
-- does, and the graphs need one for each interval.
local function answered(self, other, now)
  local at = rex.time.monotonic()
  local due = (other.remembered or -math.huge) + rex.settings.interval * 0.75
  if at >= due and not self.ui.paused then
    other.remembered = at
    reading.remember(other.history, now)
  end
  keep(self, other, now)
end

-- CPU and memory have the same programs, with the columns the other way.
local TWINS = { cpu = "memory", memory = "cpu" }

local function turned(found)
  local uses = {}
  for i, use in ipairs(found.uses) do
    uses[i] = { pid = use.pid, name = use.name, a = use.b, b = use.a }
  end
  return { uses = uses, at = found.at }
end

-- Call this after the cursor moved or a page opened. What the page had last
-- time shows until something newer arrives, unless that was a while ago.
local function moved(self)
  local ui, state = self.ui, self.state
  ui.row, ui.at, ui.top, ui.follow, ui.order = nil, nil, 1, true, {}
  if ui.focus == "rows" then ui.focus = "pages" end
  state.machine, state.tile, state.open = ui.machine, ui.tile, ui.open
  local one = current(self)
  local resource = wanted(self, one)
  if resource then
    local at = rex.time.monotonic()
    for name, found in pairs(one.details) do
      if at - found.at > STALE then one.details[name] = nil end
    end
    local twin = one.details[TWINS[resource]]
    if twin and twin.uses and not one.details[resource] then
      one.details[resource] = turned(twin)
    end
    if one == self.mine then
      local now = machine.read(resource)
      if now.ready then keep(self, one, now) end
    else
      self.others:ask(one)
    end
  end
  self:redraw()
end

local function open(self, one, tile)
  local ui = self.ui
  if ui.machine ~= one then ui.opened = {} end
  ui.machine, ui.tile, ui.open, ui.focus = one, tile, true, "pages"
  moved(self)
end

-- The main page is the only one to go back to, from everywhere. For the only
-- machine, that is its overview.
local function back(self)
  local ui, _, alone = self.ui, current(self)
  if alone then ui.tile = "overview" elseif not ui.open then return end
  ui.open, ui.focus = false, "pages"
  moved(self)
end

local ACTIONS = {
  back = back,
  open = function(self, action) open(self, action.machine, action.tile) end,
  sort = function(self, action)
    self.ui.sort[page(self)] = action.key
  end,
  toggle = function(self, action)
    local opened = self.ui.opened
    opened[action.name] = not opened[action.name] or nil
  end,
  select = function() end,
}

local function act(self, target)
  if target.row then self.ui.row, self.ui.focus = target.row, "rows" end
  ACTIONS[target.action.type](self, target.action)
  self:redraw()
end

-- The machines that can be read, and which has the cursor: the first if it is
-- on none of them.
local function readable(self)
  local out = {}
  for _, one in ipairs(list(self)) do
    if one.now then out[#out + 1] = one end
  end
  return out, cursor.place(out, current(self).id) or out[1] and 1
end

-- On a page, the arrow keys move through what is on screen from top to bottom:
-- the machines, the pages, and the rows of the page. ui.focus says which of
-- those they are in, and ui.row which row. Up from the top leads back to the
-- main page.
local function through_page(self, step)
  local ui, one, alone = self.ui, current(self)
  if ui.focus == "rows" then
    -- The view settles on a row, as there may not be that many.
    local at = (cursor.place(ui.order, ui.row) or ui.at or 1) + step
    local row = ui.order[at]
    ui.row, ui.at, ui.follow = row and row.id, at, true
    if at < 1 then ui.focus, ui.top = "pages", 1 end
  elseif ui.focus == "machines" then
    if step < 0 then return back(self) end
    ui.focus = "pages"
  elseif step > 0 and one.now then
    ui.focus, ui.row, ui.at, ui.follow = "rows", nil, 1, true
  elseif step < 0 and not alone then
    ui.focus = "machines"
  end
  self:redraw()
end

-- On the main page, to the resource above or below, through every machine.
local function next_tile(self, step)
  local ui, all, at = self.ui, readable(self)
  if not at then return end
  local sizes, stops = {}, {}
  for i, one in ipairs(all) do
    stops[i] = view.stops(one)
    sizes[i] = #stops[i]
  end
  local tile = cursor.tile(stops[at], ui.tile)
  at, tile = cursor.vertical(sizes, at, tile, step, ui.columns)
  ui.machine, ui.tile = all[at].id, stops[at][tile].id
  moved(self)
end

-- To the machine before or after, on the same resource. On a page, the main
-- page is before the first one.
local function next_machine(self, step)
  local open = page(self)
  local all = open and list(self) or readable(self)
  local at = (cursor.place(all, current(self).id) or 1) + step
  if at < 1 and open then return back(self) end
  local one = all[math.max(1, math.min(#all, at))]
  if not one then return end
  self.ui.machine, self.ui.opened = one.id, {}
  moved(self)
end

local function vertical(step)
  return function(self)
    if page(self) then return through_page(self, step) end
    return (self.ui.flat and next_machine or next_tile)(self, step)
  end
end

local function horizontal(step)
  return function(self)
    local ui, open = self.ui, page(self)
    if open and ui.focus ~= "machines" then
      ui.tile = cursor.turn(view.pages(current(self)), open, step)
      return moved(self)
    end
    return (not open and ui.flat and next_tile or next_machine)(self, step)
  end
end

-- Opens what the cursor is on. Above the rows of a page there is nothing to
-- open, so there it closes the page.
local function enter(self)
  local ui = self.ui
  if not page(self) then return open(self, current(self).id, ui.tile) end
  if ui.focus ~= "rows" then return back(self) end
  for _, target in ipairs(ui.targets or {}) do
    if target.row and target.row == ui.row then return act(self, target) end
  end
end

local function sort(self)
  local ui, one = self.ui, current(self)
  local resource = wanted(self, one)
  if not resource then return end
  local found = one.details[resource]
  local sorts = view.sorts(resource, found and found.kind, ui.tile)
  ui.sort[resource] = cursor.turn(sorts, ui.sort[resource] or sorts[1], 1)
  self:redraw()
end

local function pause(self)
  self.ui.paused = not self.ui.paused
  if not self.ui.paused then
    update(self)
    self.others:tick()
  end
  self:redraw()
end

local function under(ui, event)
  for _, target in ipairs(ui.targets or {}) do
    if event.y >= target.y and event.y < target.y + (target.height or 1)
        and event.x >= target.x and event.x < target.x + target.width then
      return target
    end
  end
end

rex.block_type{
  name = "anubop.vitals.monitor",
  title = "Vitals",
  description = "Shows how busy your machines are, and which programs use"
    .. " their CPU, memory, GPU, disk and network.",

  create = function(self)
    local state = self.state
    self.ui = {
      machine = state.machine or HERE, tile = state.tile or "overview",
      open = state.open or false, focus = "pages", order = {}, columns = 1,
      opened = {}, sort = {},
    }
    self.mine = {
      id = HERE, name = "This machine", details = {},
      history = reading.history(),
    }
    self.others = others.watch{
      block = self,
      mine = function() return self.mine.now end,
      wanted = function(other) return wanted(self, other) end,
      answered = function(other, now) answered(self, other, now) end,
      changed = function() self:redraw() end,
    }
    machine.join(self.id, function() update(self) end)
    self:every(rex.settings.interval, function()
      local ready = self.newest or self.mine.problem
      if ready and not self.ui.paused then self.others:tick() end
    end)
  end,

  close = function(self)
    machine.leave(self.id)
    self.others:stop()
  end,

  keys = {
    up = vertical(-1), down = vertical(1),
    left = horizontal(-1), right = horizontal(1),
    k = vertical(-1), j = vertical(1), h = horizontal(-1), l = horizontal(1),
    enter = enter, escape = back, backspace = back, s = sort, space = pause,
    r = function(self)
      machine.retry()
      self.others:retry()
    end,
  },

  on = {
    mouse = function(self, event)
      local ui = self.ui
      if event.kind == "wheel" then
        if not event.dy or event.dy == 0 then return end
        ui.top = (ui.top or 1) + (event.dy > 0 and 3 or -3)
        ui.follow = false
        self:redraw()
      elseif event.kind == "press" and event.button == "left" then
        local target = under(ui, event)
        if target then act(self, target) end
      end
    end,
  },

  methods = {
    read = read,
    read_all = {
      description = "Return the newest reading of every machine as JSON.",
      run = function(self)
        local all = rex.json.array{ machine.read() }
        for _, other in ipairs(self.others.machines) do
          if not other.duplicate then
            all[#all + 1] = other.now or {
              ready = false, host = other.name, problem = other.problem,
            }
          end
        end
        return { machines = all }
      end,
    },
    toggle_pause = {
      description = "Stop or continue updating the screen.",
      run = pause,
    },
  },

  draw = function(self, frame)
    local all, some = list(self), false
    for _, one in ipairs(all) do some = some or one.now ~= nil end
    if some and self.others.listed then
      self.ui.frame = frame
      view.draw(self.ui, all)
      self.ui.frame = nil
    elseif self.mine.problem then
      view.message(frame, "No readings. Press r to try again.",
        self.mine.problem, true)
    else
      view.message(frame, "Vitals", "Taking the first reading…")
    end
  end,
}
