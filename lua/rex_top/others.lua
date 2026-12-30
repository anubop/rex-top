-- Readings from the server's other hosts. For each host, the rex command runs
-- remote.lua here, connected to that host, and passes on what it reads. This
-- needs rex-top on that host too.
local held = require("rex_top.held")
local reading = require("rex_top.reading")

local M = {}
M.__index = M

local LISTED = 10   -- seconds between looks at the list of hosts
local RETRY = 10    -- seconds before asking a host again after it failed
local SOON = 0.25   -- seconds before asking again for what isn't ready yet
local PATIENCE = 40 -- how often to do that before leaving it to tick()
local SILENT = 30   -- seconds without an answer after which a host is gone
local ENDING = 5    -- seconds for a command to close its probe

-- The server runs this plugin with its own rex command, which may not be on
-- the PATH. "$PPID" is this plugin.
local FIND_REX = [[
rex=$(readlink "/proc/$PPID/exe" 2>/dev/null || ps -o comm= -p "$PPID")
case $rex in */rex) ;; *) rex=rex ;; esac
exec "$rex" "$@"
]]

local function command(endpoint)
  local root = package.path:match("([^;]*)%?%.lua")
  local out = {
    "--autostart=false", "--timeout=10s", "-S", endpoint,
    "do", root .. "rex_top/remote.lua",
  }
  if package.config:sub(1, 1) == "\\" then
    table.insert(out, 1, "rex.exe")
  else
    for i, word in ipairs{ "/bin/sh", "-c", FIND_REX, "rex-top" } do
      table.insert(out, i, word)
    end
  end
  return out
end

local function reason(err)
  err = tostring(err)
  if err:find("flavor") or err:find("creator") then
    return "rex-top isn't installed there"
  elseif err:find("connecting to") or err:find("no Rex server") then
    return "no answer"
  end
  err = err:gsub("^Error: ", "")
  return err:match("[^\r\n]+") or "no answer"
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

-- Leaves a machine. Its command then ends, in connect() below.
local function disconnect(machine)
  machine.wire = nil
end

function M:stop()
  self.stopped = true
  for _, machine in ipairs(self.machines) do disconnect(machine) end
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

local function fail(self, machine, err)
  machine.now, machine.problem = nil, reason(err)
  machine.retry_at = rex.time.monotonic() + RETRY
  self.changed()
end

-- Takes one answer, and asks again for what wasn't ready.
local function take(self, machine, wire, now)
  local resource = wire.resource
  wire.asked_at = nil
  local early
  if now.ready then
    machine.problem = nil
    self.answered(machine, now)
    find_duplicates(self)
    early = resource and not now.uses and not now.problem
    self.changed()
  elseif now.problem then
    wire.again = false
    return fail(self, machine, now.problem)
  else
    early = true -- it is taking its first reading
  end
  if wire.again then
    self:ask(machine)
  elseif early and not wire.waiting and wire.tries < PATIENCE then
    wire.waiting = true
    self.block:after(SOON, function()
      wire.waiting = false
      if machine.wire == wire then self:ask(machine, wire.tries + 1) end
    end)
  end
end

-- Starts the command for a machine. A host can have several addresses: this
-- takes the next one after a failure.
local function start(self, machine, wire)
  local endpoints = machine.endpoints
  local at = (machine.failures or 0) % #endpoints + 1
  return rex.exec.start(command(endpoints[at]), {
    stdin = true, timeout = math.huge,
    stdout = reading.lines(function(line)
      local now = machine.wire == wire and rex.json.decode(line)
      if not now then return end
      machine.failures = 0
      take(self, machine, wire, now)
    end),
    stderr = function(piece)
      wire.complaint = (wire.complaint .. piece):sub(1, 1000)
    end,
  })
end

-- Connects to a machine, unless it is or that failed a moment ago.
local function connect(self, machine)
  if machine.wire or rex.time.monotonic() < (machine.retry_at or 0) then
    return
  end
  local wire = { tries = 0, complaint = "" }
  machine.wire = wire
  held.add(function()
    local now, handle, err = rex.time.monotonic(), wire.handle, nil
    if machine.wire == wire then
      if not handle then
        handle, err = start(self, machine, wire)
        wire.handle = handle
        if handle then self:ask(machine) end
      end
      local silent = wire.asked_at and now - wire.asked_at > SILENT
      if handle and handle:running() and not silent then return true end
      machine.wire, machine.failures = nil, (machine.failures or 0) + 1
      fail(self, machine, err or wire.complaint)
    elseif handle and not wire.ending then
      -- At the end of its input, the command closes its probe.
      wire.ending = now + ENDING
      handle:close_stdin()
    end
    if not handle then return false end
    if wire.ending and now < wire.ending and handle:running() then
      return true
    end
    handle:kill()
    return false
  end)
end

-- Asks a machine now. Only one question at a time is on its way to each, so
-- that no answer overtakes a later one.
function M:ask(machine, tries)
  local wire = machine.wire
  if self.stopped or not wire or not wire.handle then return end
  if wire.asked_at then
    wire.again = true
    return
  end
  if rex.time.monotonic() < (machine.retry_at or 0) then return end
  wire.again, wire.tries = false, tries or 0
  wire.asked_at, wire.resource = rex.time.monotonic(), self.wanted(machine)
  wire.handle:write((wire.resource or "") .. "\n")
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
      machine.name, machine.endpoints = host.label, host.endpoints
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
        connect(self, machine)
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
