-- Readings from the server's other hosts. Each host runs a hidden block, the
-- probe, which belongs to this session. This needs Vitals on that host too.
local M = {}

local CREATOR = "anubop.vitals"
local RETRY = 30 -- seconds before asking a host again after it failed

local function reason(err)
  err = tostring(err)
  if err:find("flavor") or err:find("creator") or err:find("not_found") then
    return "Vitals isn't installed there"
  end
  return (err:match("[^\r\n]+"))
end

-- A probe is { block_id, session_id }.
local function close(probe)
  local _, err = rex.call("block.close", probe)
  -- A probe that nobody reads closes itself, so it can be gone already.
  if err and not tostring(err):find("not.found") then
    rex.log("warn", "vitals: can't close a probe: " .. tostring(err))
  end
end

local function close_probe(machine)
  if machine.probe then close(machine.probe) end
  machine.probe = nil
end

-- Two labels can lead to one machine, and a list can name its own machine.
local function same(a, b)
  return a.host == b.host and a.cores == b.cores
    and a.memory and b.memory and a.memory.total == b.memory.total
    and math.abs((a.uptime or 0) - (b.uptime or 0)) < 30
end

local function read(machine, resource)
  local block = machine.probe and rex.block(machine.probe.block_id, CREATOR)
  if not block then return nil end
  return block:read{ resource = resource }
end

-- resource is the one on screen, if this machine is.
local function ask(machine, resource)
  local at = rex.time.monotonic()
  if machine.duplicate or at < (machine.retry_at or 0) then return end
  local now, err = read(machine, resource)
  if not now then
    close_probe(machine)
    local made
    made, err = rex.session.new_block{
      flavor = CREATOR .. ".probe", host = machine.id, label = "vitals probe",
    }
    if made then
      local block = rex.block(made.block_id, CREATOR)
      machine.probe = {
        block_id = made.block_id, session_id = block and block.session_id,
      }
      now, err = read(machine, resource)
    end
  end
  if now and now.ready then
    machine.now, machine.problem = now, nil
  elseif now and not now.problem then
    machine.problem = nil -- still taking its first reading
  else
    close_probe(machine)
    machine.now, machine.retry_at = nil, at + RETRY
    machine.problem = reason(now and now.problem or err)
  end
end

local function included(label)
  local hosts = rex.settings.hosts
  if type(hosts) ~= "table" then return hosts end
  for _, name in ipairs(hosts) do
    if name == label then return true end
  end
  return false
end

-- Brings self.machines up to date. mine is this machine's own reading, and
-- on_screen the ID of the machine whose resource is shown, if any.
function M.refresh(self, mine, on_screen, resource)
  local list, err = rex.call("hosts.list", {})
  if not list then
    rex.log("warn", "vitals: hosts.list: " .. tostring(err))
    return
  end
  local known, machines = {}, {}
  for _, machine in ipairs(self.machines) do known[machine.id] = machine end
  for _, host in ipairs(list.hosts or {}) do
    if included(host.label) then
      local machine = known[host.id] or { id = host.id }
      known[host.id] = nil
      machine.label = host.label
      machines[#machines + 1] = machine
    end
  end
  for _, gone in pairs(known) do close_probe(gone) end
  self.machines = machines

  local seen = { mine }
  for _, machine in ipairs(machines) do
    ask(machine, on_screen == machine.id and resource or nil)
    for _, other in ipairs(seen) do
      if machine.now and same(other, machine.now) then
        machine.duplicate = true
        close_probe(machine)
        break
      end
    end
    if machine.now and not machine.duplicate then
      seen[#seen + 1] = machine.now
    end
  end
  -- Saved, so that probes left by a crash can be closed.
  local probes = {}
  for _, machine in ipairs(machines) do
    probes[#probes + 1] = machine.probe
  end
  self.state.probes = probes
end

function M.close(self)
  for _, probe in ipairs(self.state.probes or {}) do
    if type(probe) == "table" then close(probe) end
  end
  self.state.probes, self.machines = {}, {}
end

return M
