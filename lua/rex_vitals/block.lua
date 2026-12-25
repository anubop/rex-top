-- Declares the block types. "monitor" is the one to open. "probe" is what a
-- monitor starts on its other machines, and has nothing to show.
local machine = require("rex_vitals.machine")
local others = require("rex_vitals.others")
local reading = require("rex_vitals.reading")
local view = require("rex_vitals.view")

local HERE = "here" -- the ID of the machine that runs the block
-- Seconds until a probe that nobody reads closes itself. A monitor that closes
-- has no session left to close its probes with, so this is what ends them.
local UNREAD = math.max(30, 3 * rex.settings.interval)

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
  },
  draw = function(_, frame)
    view.message(frame, "Vitals Probe", "A Vitals block uses this.")
  end,
}

-- The resource on screen for a machine, or nil.
local function resource_of(self, id)
  local ui = self.ui
  return (ui.machine or HERE) == id and ui.resource or nil
end

local function show_mine(self)
  local mine = self.mine
  local now = machine.read(resource_of(self, HERE))
  mine.now = now.ready and now or nil
  mine.name = now.host or "This machine"
end

local function update(self)
  if machine.latest and machine.latest ~= self.seen then
    self.seen = machine.latest
    reading.remember(self.mine.history, machine.latest)
  end
  if self.ui.paused then return end
  show_mine(self)
  self:redraw()
end

-- Asks the other machines. Keys wait while it does, so a machine that doesn't
-- answer is left alone for a while.
local function ask_others(self)
  if self.ui.paused or not machine.latest then return end
  local ui = self.ui
  others.refresh(self, machine.latest, ui.machine, ui.resource)
  for _, other in ipairs(self.machines) do
    other.history = other.history or reading.history()
    if other.now then reading.remember(other.history, other.now) end
  end
  self:redraw()
end

local function list(self)
  local all = { self.mine }
  for _, other in ipairs(self.machines) do
    if not other.duplicate then
      other.name = other.label
      all[#all + 1] = other
    end
  end
  return all
end

-- Shows a screen: a machine's resource, a machine, or with neither, all.
local function go(self, id, resource, selected)
  local ui = self.ui
  ui.machine, ui.resource = id, resource
  ui.selected, ui.follow, ui.top, ui.sort = selected, true, 1, nil
  self.state.machine, self.state.resource = id, resource
  if ui.paused then return end
  show_mine(self)
  if id and id ~= HERE then self:after(0, ask_others) end
end

local function back(self)
  local ui = self.ui
  if ui.resource then
    go(self, ui.machine, nil, (ui.machine or HERE) .. "/" .. ui.resource)
  elseif ui.machine then
    go(self, nil, nil, ui.machine .. "/cpu")
  end
end

local ACTIONS = {
  open = function(self, action)
    go(self, action.machine, action.resource, action.select)
  end,
  back = back,
  sort = function(self, action) self.ui.sort = action.key end,
  toggle = function(self, action)
    local opened = self.ui.opened
    opened[action.name] = not opened[action.name] or nil
  end,
  select = function() end,
}

local function act(self, target)
  if target.key then self.ui.selected = target.key end
  ACTIONS[target.action.type](self, target.action)
  self:redraw()
end

local function move(step)
  return function(self)
    local ui = self.ui
    local order = ui.order or {}
    if #order == 0 then return end
    local at = step > 0 and 0 or #order + 1
    for i, key in ipairs(order) do
      if key == ui.selected then at = i end
    end
    ui.selected = order[math.max(1, math.min(#order, at + step))]
    ui.follow = true
    self:redraw()
  end
end

local function has(other, resource)
  return resource ~= "gpu" or #(other.now.gpus or {}) > 0
end

-- Goes to another machine and stays on the same resource. With only one
-- machine, it moves through what is on screen instead.
local function switch(step)
  return function(self)
    local ui, ready, at = self.ui, {}, nil
    local id, resource = (ui.selected or ""):match("^(.*)/(.*)$")
    if ui.machine or ui.resource then id = ui.machine or HERE end
    for _, other in ipairs(list(self)) do
      if other.now then
        ready[#ready + 1] = other
        if other.id == id then at = #ready end
      end
    end
    -- The table of machines has a line for each, so there moving is the same.
    if #ready < 2 or not at then return move(step)(self) end
    -- Side by side, the machine above or below is a whole row away.
    local side = not ui.machine and not ui.resource and ui.columns or 1
    local other = ready[at + step * side]
    if not other then return end
    if ui.resource then
      go(self, other.id, has(other, ui.resource) and ui.resource or "cpu")
    else
      if not has(other, (resource or ""):match("^gpu") or "") then
        resource = "cpu"
      end
      local selected = other.id .. "/" .. (resource or "cpu")
      if ui.machine then
        go(self, other.id, nil, selected)
      else
        ui.selected = selected
      end
    end
    self:redraw()
  end
end

local function enter(self)
  for _, target in ipairs(self.ui.targets or {}) do
    if target.key and target.key == self.ui.selected then
      return act(self, target)
    end
  end
end

local function turn(step)
  return function(self)
    local ui = self.ui
    if not ui.resource then return move(step)(self) end
    local shown, at = {}, 1
    for _, target in ipairs(ui.targets) do
      if target.y == 1 and target.action.type == "open" then
        shown[#shown + 1] = target
        if target.action.resource == ui.resource then at = #shown end
      end
    end
    if #shown > 0 then act(self, shown[(at + step - 1) % #shown + 1]) end
  end
end

local function sort(self)
  self.ui.sort = self.ui.sort == "b" and "a" or "b"
  self:redraw()
end

local function pause(self)
  self.ui.paused = not self.ui.paused
  if not self.ui.paused then update(self) end
  self:redraw()
end

rex.block_type{
  name = "anubop.vitals.monitor",
  title = "Vitals",
  description = "Shows how busy your machines are, and which programs use"
    .. " their CPU, memory, GPU, disk and network.",

  create = function(self)
    self.ui = {
      opened = {}, machine = self.state.machine,
      resource = self.state.resource,
    }
    self.machines = {}
    self.mine = { id = HERE, history = reading.history() }
    others.close(self) -- what a crash left
    machine.join(self.id, function() update(self) end)
    self:every(rex.settings.interval, ask_others)
  end,

  close = function(self) machine.leave(self.id) end,

  keys = {
    up = switch(-1), down = switch(1), k = move(-1), j = move(1),
    left = turn(-1), right = turn(1), h = turn(-1), l = turn(1),
    enter = enter, escape = back, backspace = back,
    s = sort, space = pause, r = function() machine.retry() end,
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
        for _, target in ipairs(ui.targets or {}) do
          if event.y >= target.y
              and event.y < target.y + (target.height or 1)
              and event.x >= target.x
              and event.x < target.x + target.width then
            return act(self, target)
          end
        end
      end
    end,
  },

  methods = {
    read = read,
    read_all = {
      description = "Return the newest reading of every machine as JSON.",
      run = function(self)
        local all = rex.json.array{ machine.read() }
        for _, other in ipairs(self.machines) do
          if not other.duplicate then
            all[#all + 1] = other.now or {
              ready = false, host = other.label, problem = other.problem,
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
    if machine.problem then
      view.message(frame, "No readings. Press r to try again.",
        machine.problem, true)
    elseif not self.mine.now then
      view.message(frame, "Vitals", "Taking the first reading…")
    else
      self.ui.frame = frame
      view.draw(self.ui, list(self))
      self.ui.frame = nil
    end
  end,
}
