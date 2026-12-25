-- Checks a sampler on the machine that runs this.
--
--   lua test/sampler.lua script SYSTEM PART [RESOURCE]   prints the script
--   lua test/sampler.lua check PART                      reads its output
--
-- test/samplers.sh and test/samplers.ps1 put the two together.
package.path = "lua/?.lua;" .. package.path
local reading = require("rex_vitals.reading")

local what, system, part, resource = arg[1], arg[2], arg[3], arg[4]

if what == "script" then
  local script = require("rex_vitals.samplers." .. system)[part]
  if system == "windows" then
    script = script:gsub("SECONDS", "1"):gsub("RESOURCE", resource or "")
  end
  io.write((script))
  return
end

part = system
local readings = {}
local take = reading.reader(function(now) readings[#readings + 1] = now end)
take((io.read("*a")))
local last = readings[#readings]

local function check(good, why)
  if good then return end
  print(part .. ": " .. why)
  os.exit(1)
end

check(#readings >= 2, "only " .. #readings .. " readings")
if part == "reading" then
  check(last.host and last.cores >= 1 and last.uptime > 0, "host")
  check(last.cpu and last.cpu >= 0 and last.cpu <= 100, "cpu")
  for _, name in ipairs{ "memory", "disk" } do
    local value = last[name]
    check(value and value.used > 0 and value.used < value.total, name)
  end
  check(last.network and last.network.received >= 0, "network")
  check(#last.programs > 0, "programs")
elseif part == "disk" then
  check(#last.volumes > 0, "volumes")
  check(#last.uses > 0, "programs")
end
for _, use in ipairs(last.uses) do
  check(use.pid and use.name ~= "", "a program without a name")
end
print(("%s: %d readings, %d programs"):format(
  part, #readings, #last.programs + #last.uses))
