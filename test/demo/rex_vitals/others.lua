-- Takes the place of lua/rex_vitals/others.lua, with sample.lua's machines.
local reading = require("rex_vitals.reading")
local sample = require("rex_vitals.sample")

local M = {}
M.__index = M

function M.watch(watch)
  watch.machines, watch.listed = {}, true
  for i, name in ipairs{ "studio", "den", "attic" } do
    watch.machines[i] = { id = name, name = name }
  end
  return setmetatable(watch, M)
end

function M:ask(machine)
  self.answered(machine, sample.read(machine.id, 200, self.wanted(machine)))
  self.changed()
end

function M:tick()
  for _, machine in ipairs(self.machines) do
    if not machine.now then
      machine.history = reading.history()
      for step = 1, 199 do
        reading.remember(machine.history, sample.read(machine.id, step))
      end
    end
    self:ask(machine)
  end
end

function M:retry() end
function M:stop() end

return M
