-- This machine's readings. The commands behind them run once for all open
-- blocks, and only while something needs them.
local reading = require("rex_vitals.reading")
local samplers = require("rex_vitals.samplers")

local settings = rex.settings
local HEALTHY = 30 -- a command that ends sooner than this has failed
local TRIES = 3    -- failures before giving up on one that never worked
local WANTED = 20  -- seconds to keep reading details after someone asks
local MOST = 300   -- programs sent to another machine

local M = {
  latest = nil,  -- the newest reading, or nil
  problem = nil, -- why there is none, or nil
}

local users = {}    -- called with each new reading, by block ID
local cards = {}    -- the newest reading of each NVIDIA card, by index
local commands = {} -- by name
local details = {}  -- the newest details, by resource
local wanted = {}   -- until when details are needed, by resource
local system
local tending = false

local function tell()
  for _, changed in pairs(users) do changed() end
end

local function sampler()
  local read_at, network
  return {
    argv = samplers.reading(system, settings.interval),
    stdout = reading.reader(function(now)
      local at = rex.time.monotonic()
      if read_at then
        now.rates = reading.rates(network, now.network, at - read_at)
      end
      read_at, network = at, now.network
      now.gpus = reading.cards(now.gpus, cards)
      M.latest, M.problem = now, nil
      tell()
    end),
    failed = function(why)
      M.latest, M.problem = nil, why
      tell()
    end,
  }
end

local function nvidia()
  return {
    argv = samplers.nvidia(settings.interval),
    stdout = reading.lines(function(line)
      local card = reading.nvidia(line)
      if card then cards[card.index] = card end
    end),
    failed = function() cards = {} end, -- most machines have no NVIDIA card
  }
end

local function detail(resource)
  local before, read_at
  return {
    argv = samplers.details(system, resource, settings.interval),
    stdout = reading.reader(function(now)
      local at = rex.time.monotonic()
      now.kind = now.kind or resource
      local uses = reading.settle(before, now, at - (read_at or at))
      before, read_at = now, at
      details[resource] = {
        uses = uses, volumes = now.volumes, kind = now.kind,
      }
      tell()
    end),
    failed = function(why)
      details[resource] = { problem = why }
      tell()
    end,
  }
end

-- The first line of what a command said went wrong. PowerShell writes a
-- "#< CLIXML" heading there even when nothing did.
local function complaint(text)
  for line in text:gmatch("[^\r\n]+") do
    if line:sub(1, 2) ~= "#<" then return line end
  end
  return "the command ended early"
end

-- Starts a command that isn't running, unless it has failed too often.
local function tend(command)
  if command.handle and command.handle:running() then return end
  local at = rex.time.monotonic()
  if command.handle then
    command.handle = nil
    command.worked = command.worked or at - command.started > HEALTHY
    command.failures = (command.failures or 0) + 1
    command.retry_at = at + (command.worked and 10 or command.failures)
    command.failed(complaint(command.complaint))
    command.stopped = not command.worked and command.failures >= TRIES
  end
  if command.stopped or at < (command.retry_at or 0) then return end
  command.started, command.complaint = at, ""
  local handle, err = rex.exec.start(command.argv, {
    timeout = math.huge,
    stdout = command.stdout,
    stderr = function(piece)
      command.complaint = (command.complaint .. piece):sub(-1000)
    end,
  })
  command.handle = handle
  if not handle then
    command.stopped = true
    command.failed(tostring(err))
  end
end

local function drop(name)
  local command = commands[name]
  if command and command.handle then command.handle:kill() end
  commands[name], details[name] = nil, nil
end

-- Rex stops a command when the callback that started it returns, so this one
-- stays for as long as a block is open.
local tend_all
function tend_all()
  if tending then return end
  tending = true
  rex.after(0, function()
    local err
    system, err = samplers.system()
    if system then
      commands = { reading = sampler() }
      if settings.nvidia then commands.nvidia = nvidia() end
    else
      M.problem = tostring(err)
      tell()
    end
    while system and next(users) do
      for resource, untill in pairs(wanted) do
        if untill < rex.time.monotonic() then
          wanted[resource] = nil
          drop(resource)
        else
          commands[resource] = commands[resource] or detail(resource)
        end
      end
      for _, command in pairs(commands) do tend(command) end
      rex.sleep(0.25)
    end
    for name in pairs(commands) do drop(name) end
    cards, wanted, M.latest, tending = {}, {}, nil, false
    -- A block can have opened while the commands were ending.
    if system and next(users) then tend_all() end
  end)
end

-- Calls changed() after each reading, until M.leave(id).
function M.join(id, changed)
  users[id] = changed
  tend_all()
end

function M.leave(id)
  users[id] = nil
end

function M.retry()
  if not M.problem then return end
  M.problem = nil
  for _, command in pairs(commands) do
    command.stopped, command.failures, command.retry_at = false, 0, 0
  end
  tend_all()
end

-- The programs that matter most by either column, for a list that is too long.
local function busiest(uses)
  if #uses <= MOST then return uses end
  local a, b = 1, 1
  for _, use in ipairs(uses) do
    a, b = math.max(a, use.a or 0), math.max(b, use.b or 0)
  end
  local function weight(use) return (use.a or 0) / a + (use.b or 0) / b end
  table.sort(uses, function(x, y) return weight(x) > weight(y) end)
  local out = {}
  for i = 1, MOST do out[i] = uses[i] end
  return out
end

local DETAILS = { gpu = true, disk = true, network = true }

-- The newest reading. With a resource ("cpu", "memory", "gpu", "disk" or
-- "network"), it has the programs behind that resource in `uses`. Those are
-- nil until the first ones arrive.
function M.read(resource)
  local now = M.latest
  if not now then return { ready = false, problem = M.problem } end
  local out = {
    ready = true, host = now.host, cores = now.cores, uptime = now.uptime,
    cpu = now.cpu, memory = now.memory, disk = now.disk, rates = now.rates,
    gpus = rex.json.array(now.gpus), resource = resource,
  }
  if resource == "cpu" or resource == "memory" then
    out.uses = reading.uses(now, resource)
  elseif DETAILS[resource] then
    wanted[resource] = rex.time.monotonic() + WANTED + settings.interval
    local found = details[resource] or {}
    out.kind, out.problem = found.kind, found.problem
    out.volumes = found.volumes and rex.json.array(found.volumes)
    out.uses = found.uses
    -- macOS shortens names here, so take them from the reading.
    local names = {}
    for _, program in ipairs(now.programs) do
      names[program.pid] = program.name
    end
    for _, use in ipairs(out.uses or {}) do
      use.name = names[use.pid] or use.name
    end
  end
  if out.uses then out.uses = rex.json.array(busiest(out.uses)) end
  return out
end

return M
