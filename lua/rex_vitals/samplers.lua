-- The commands that read a machine. They run for as long as they are needed,
-- print tab-separated lines, and change nothing. A reading is:
--
--   host NAME CORES UPTIME    cpu PERCENT           mem USED TOTAL
--   disk NAME USED TOTAL      net RECEIVED SENT     proc PID CPU MEMORY NAME
--   gpu INDEX PERCENT NAME USED TOTAL               end
--
-- Details of one resource are:
--
--   vol NAME USED TOTAL       use KIND PID A B NAME       end
--
-- Sizes are bytes, times are seconds, and CPU is a share of the whole machine.
-- net, and use's disk, network and gpu_time, count up from when the machine
-- or program started.
local M = {}

local DIGITS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
  .. "0123456789+/"

local function base64(bytes)
  local out = {}
  for i = 1, #bytes, 3 do
    local a, b, c = bytes:byte(i, i + 2)
    local n = a * 65536 + (b or 0) * 256 + (c or 0)
    local function digit(shift)
      local at = math.floor(n / shift) % 64 + 1
      return DIGITS:sub(at, at)
    end
    out[#out + 1] = digit(262144) .. digit(4096)
      .. (b and digit(64) or "=") .. (c and digit(1) or "=")
  end
  return table.concat(out)
end

-- The name of this system, or nil and why it has no sampler.
function M.system()
  if package.config:sub(1, 1) == "\\" then return "windows" end
  local result, err = rex.exec({ "uname", "-s" }, { timeout = 5 })
  if not result then return nil, err end
  local name = result.stdout:lower():match("%a+")
  if name == "linux" or name == "darwin" then return name end
  return nil, "Vitals doesn't know this system: " .. tostring(name)
end

local function command(system, part, interval, resource)
  local script = require("rex_vitals.samplers." .. system)[part]
  if system ~= "windows" then
    return {
      "/bin/sh", "-c", script, "rex-vitals", tostring(interval), resource,
    }
  end
  script = script:gsub("SECONDS", tostring(interval))
  script = script:gsub("RESOURCE", resource or "")
  -- PowerShell takes a whole script safely only as UTF-16. For plain ASCII,
  -- that is a zero after each byte.
  return {
    "powershell.exe", "-NoProfile", "-NonInteractive",
    "-EncodedCommand", base64((script:gsub(".", "%0\0"))),
  }
end

function M.reading(system, interval)
  return command(system, "reading", interval)
end

-- resource is "gpu", "disk" or "network".
function M.details(system, resource, interval)
  return command(system, "details", interval, resource)
end

function M.nvidia(interval)
  return {
    "nvidia-smi",
    "--query-gpu=index,utilization.gpu,memory.used,memory.total,"
      .. "temperature.gpu,power.draw,name",
    "--format=csv,noheader,nounits", "-l", tostring(interval),
  }
end

return M
