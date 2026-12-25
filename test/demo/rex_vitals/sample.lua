-- Made-up machines, for pictures of Vitals that show nobody's own.
local reading = require("rex_vitals.reading")

local M = {}

local GB = 1024 * 1024 * 1024

local MACHINES = {
  here = {
    host = "laptop", cores = 10, uptime = 193000, cpu = 24, memory = 0.58,
    ram = 32, disk = 0.61, size = 994, net = 420,
    gpus = { { name = "Apple M4 Pro", use = 18 } },
    programs = {
      { "Safari", 6, 3.1, 1.9 }, { "clang", 8, 7.4, 2.2 },
      { "Xcode", 1, 4.2, 3.8 }, { "WindowServer", 1, 2.1, 0.4 },
      { "nvim", 3, 0.6, 0.2 }, { "node", 4, 1.8, 1.1 },
      { "rex", 2, 0.4, 0.1 }, { "Music", 1, 0.3, 0.3 },
      { "Spotlight", 1, 0.2, 0.1 }, { "coreaudiod", 1, 0.1, 0.05 },
    },
  },
  studio = {
    host = "studio", cores = 32, uptime = 912000, cpu = 71, memory = 0.77,
    ram = 128, disk = 0.44, size = 3700, net = 5200,
    gpus = {
      { name = "NVIDIA GeForce RTX 5090", use = 93, used = 27.4, total = 32,
        heat = 66, power = 512 },
    },
    programs = {
      { "blender", 1, 48.2, 31 }, { "python3", 4, 14.6, 22 },
      { "ffmpeg", 2, 5.3, 1.2 }, { "chrome", 14, 1.7, 4.8 },
      { "steam", 3, 0.4, 0.8 }, { "sshd", 2, 0.1, 0.05 },
    },
  },
  attic = {
    host = "attic", cores = 4, uptime = 5210000, cpu = 7, memory = 0.31,
    ram = 8, disk = 0.92, size = 1820, net = 88, gpus = {},
    programs = {
      { "postgres", 9, 2.8, 0.9 }, { "caddy", 1, 1.2, 0.1 },
      { "restic", 1, 0.9, 0.3 }, { "tailscaled", 1, 0.4, 0.08 },
    },
  },
}

MACHINES.den = {
  host = "den", cores = 16, uptime = 40100, cpu = 38, memory = 0.46,
  ram = 32, disk = 0.7, size = 1900, net = 900,
  gpus = {
    { name = "AMD Radeon RX 9070 XT", use = 64, used = 9.1, total = 16 },
  },
  programs = {
    { "game", 1, 22.4, 7.5 }, { "firefox", 11, 6.1, 3.4 },
    { "discord", 6, 2.2, 0.9 }, { "pipewire", 2, 0.5, 0.05 },
  },
}

-- A wave that looks alive and comes out the same each time.
local function wave(step, seed)
  return math.sin(step / 3 + seed) * 0.5
    + math.sin(step / 1.3 + seed * 7) * 0.3
    + math.sin(step * 1.9 + seed * 3) * 0.2
end

function M.read(name, step, resource)
  local m, seed = MACHINES[name], #name
  local function near(value, spread, offset)
    local moved = value * (1 + spread * wave(step, seed + (offset or 0)))
    return math.max(0, moved)
  end
  local net = near(m.net, 0.9, 5) * 1024
  local now = {
    ready = true, host = m.host, cores = m.cores, uptime = m.uptime + step,
    cpu = math.min(99, near(m.cpu, 0.45)),
    memory = { total = m.ram * GB, used = near(m.memory, 0.05) * m.ram * GB },
    disk = { name = "/", total = m.size * GB, used = m.disk * m.size * GB },
    rates = { received = net * 0.8, sent = net * 0.2 },
    gpus = {}, resource = resource or "cpu", uses = {},
  }
  for i, gpu in ipairs(m.gpus) do
    now.gpus[i] = {
      index = i, name = gpu.name, heat = gpu.heat, power = gpu.power,
      use = math.min(99, near(gpu.use, gpu.use > 90 and 0.05 or 0.6, 2)),
      used = gpu.used and gpu.used * GB, total = gpu.total and gpu.total * GB,
    }
  end
  if resource == "disk" then now.volumes = { now.disk } end
  local pid = 300
  for i, program in ipairs(m.programs) do
    local count, cpu, memory = program[2], program[3], program[4] * GB
    for member = 1, count do
      local part = (count - member + 1) / (count * (count + 1) / 2)
      pid = pid + 37 + member * i
      local a, b = near(cpu * part, 0.2, i), memory * part
      if resource == "memory" then
        a, b = b, a
      elseif resource == "gpu" then
        a = i < 4 and now.gpus[1] and now.gpus[1].use * part / (i * 1.7) or 0
        b = m.gpus[1] and m.gpus[1].used and i < 5 and memory * part * 0.6
      elseif resource == "disk" then
        a, b = a * 9e5, a * 3e5
      elseif resource == "network" then
        a, b = net * part / (i * 2), net * part / (i * 8)
      end
      now.uses[#now.uses + 1] = {
        pid = pid, name = program[1], a = a, b = b or nil,
      }
    end
  end
  return now
end

function M.history(name, steps)
  local history = reading.history()
  for step = 1, steps do reading.remember(history, M.read(name, step)) end
  return history
end

return M
