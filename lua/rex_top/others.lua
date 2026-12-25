-- Readings from the server's other hosts. For each host there are two hidden
-- blocks: the probe runs there and reads it, and the link runs here and asks
-- the probe. This needs rex-top on that host too.
--
-- Rex runs the callbacks of one block one at a time, but those of different
-- blocks side by side. Waiting in a link keeps a slow host from holding up the
-- keys, or any other host.
local M = {}
M.__index = M

local CREATOR = "anubop.top"
local LISTED = 10   -- seconds between looks at the list of hosts
local RETRY = 10    -- seconds before asking a host again after it failed
local SOON = 0.25   -- seconds before asking again for what isn't ready yet
local PATIENCE = 40 -- how often to do that before leaving it to tick()

local links = {} -- link blocks, by ID
local owned = {} -- those that a machine below uses

local function reason(err)
  err = tostring(err)
  if err:find("flavor") or err:find("creator") or err:find("not_found") then
    return "rex-top isn't installed there"
  end
  return (err:match("[^\r\n]+"))
end

-- Two labels can lead to one machine, and a list can name its own machine.
local function same(a, b)
  return a.host == b.host and a.cores == b.cores
    and a.memory and b.memory and a.memory.total == b.memory.total
    and math.abs((a.uptime or 0) - (b.uptime or 0)) < 30
end

local function included(label)
  local hosts = rex.settings.hosts
  if type(hosts) ~= "table" then return hosts end
  for _, name in ipairs(hosts) do
    if name == label then return true end
  end
  return false
end

-- Starts reading the hosts for a block. watch has:
--
--   block             the block
--   mine()            this machine's own reading, or nil
--   wanted(machine)   the resource to ask it for, or nil
--   answered(machine, now), changed()
--
-- Returns it with `machines`, each { id, name, problem }, and `listed`, which
-- is true once the hosts are known.
function M.watch(watch)
  watch.machines, watch.list_at = {}, 0
  return setmetatable(watch, M)
end

-- Call this when a link block starts. Rex also brings back links from before
-- a restart, which nothing uses any more.
function M.linked(link)
  links[link.id] = link
  link:every(5, function()
    if not owned[link.id] then link:close() end
  end)
end

function M.unlinked(link)
  links[link.id], owned[link.id] = nil, nil
end

local function connect(machine)
  if machine.link and links[machine.link.id] then return end
  local made, err = rex.session.new_block{
    flavor = CREATOR .. ".link", label = "rex-top link",
  }
  machine.link = made and links[made.block_id]
  machine.asking, machine.probe = false, nil
  if machine.link then
    owned[machine.link.id] = true
  else
    machine.problem = reason(err)
  end
end

local function disconnect(machine)
  local link, probe = machine.link, machine.probe
  machine.link, machine.probe = nil, nil
  if not link or not links[link.id] then return end
  owned[link.id] = nil
  link:after(0, function()
    if probe then probe:stop() end -- only the probe can close itself
    link:close()
  end)
end

function M:stop()
  self.stopped = true
  for _, machine in ipairs(self.machines) do disconnect(machine) end
end

-- Asks a machine, through a new probe if there is none or it is gone. Call
-- this in the machine's link.
local function read(machine, resource)
  if machine.probe then
    local now = machine.probe:read{ resource = resource }
    if now then return now end
    machine.probe = nil
  end
  local made, err = rex.session.new_block{
    flavor = CREATOR .. ".probe", host = machine.id, label = "rex-top probe",
  }
  if not made then return nil, err end
  local probe
  probe, err = rex.block(made.block_id, CREATOR)
  if not probe then return nil, err end
  machine.probe = probe
  return probe:read{ resource = resource }
end

local function find_duplicates(self)
  local seen = { self.mine() }
  for _, machine in ipairs(self.machines) do
    if machine.now and not machine.duplicate then
      for _, other in ipairs(seen) do
        if same(other, machine.now) then machine.duplicate = true end
      end
      if machine.duplicate then
        disconnect(machine)
      else
        seen[#seen + 1] = machine.now
      end
    end
  end
end

-- Keeps one answer. Returns whether to ask again soon.
local function take(self, machine, resource, now, err)
  if now and now.ready then
    machine.problem = nil
    self.answered(machine, now)
    find_duplicates(self)
    return resource and not now.uses and not now.problem
  elseif now and not now.problem then
    return true -- it is taking its first reading
  end
  machine.now, machine.probe = nil, nil
  machine.problem = reason(now and now.problem or err)
  machine.retry_at = rex.time.monotonic() + RETRY
end

-- Asks a machine now. Only one question at a time is on its way to each, so
-- that no answer overtakes a later one.
function M:ask(machine)
  if machine.asking then
    machine.again = true
    return
  end
  if not machine.link or rex.time.monotonic() < (machine.retry_at or 0) then
    return
  end
  machine.asking = true
  local link = machine.link
  link:after(0, function()
    local tries = 0
    repeat
      machine.again = false
      local resource = self.wanted(machine)
      local now, err = read(machine, resource)
      if self.stopped or machine.link ~= link then return end
      local early = take(self, machine, resource, now, err)
      self.changed()
      if early and tries < PATIENCE then
        tries, machine.again = tries + 1, true
        rex.sleep(SOON)
      end
    until not machine.again or self.stopped
    machine.asking = false
  end)
end

local function list(self)
  local found, err = rex.call("hosts.list", {})
  if not found then
    rex.log("warn", "rex-top: hosts.list: " .. tostring(err))
    return
  end
  local known, machines = {}, {}
  for _, machine in ipairs(self.machines) do known[machine.id] = machine end
  for _, host in ipairs(found.hosts or {}) do
    if included(host.label) then
      local machine = known[host.id] or { id = host.id }
      known[host.id] = nil
      machine.name = host.label
      machines[#machines + 1] = machine
    end
  end
  for _, gone in pairs(known) do disconnect(gone) end
  self.machines = machines
end

-- Asks every machine. Call this once for each interval.
function M:tick()
  self.block:after(0, function()
    local at = rex.time.monotonic()
    if at >= self.list_at then
      self.list_at = at + LISTED
      if rex.settings.hosts then list(self) end
      self.listed = true
      self.changed()
    end
    for _, machine in ipairs(self.machines) do
      if not machine.duplicate then
        connect(machine)
        self:ask(machine)
      end
    end
  end)
end

-- Asks again right away, even those that failed.
function M:retry()
  for _, machine in ipairs(self.machines) do machine.retry_at = nil end
  self.list_at = 0
  self:tick()
end

return M
