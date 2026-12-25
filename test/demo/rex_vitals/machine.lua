-- Takes the place of lua/rex_vitals/machine.lua, with sample.lua's readings.
local sample = require("rex_vitals.sample")

local M = { latest = {}, step = 200 }

function M.join(id, changed)
  rex.after(0, function()
    for step = 1, M.step do
      M.latest = sample.read("here", step)
      changed()
    end
  end)
end

function M.leave() end
function M.retry() end
function M.read(resource) return sample.read("here", M.step, resource) end

return M
