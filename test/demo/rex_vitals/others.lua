-- Takes the place of lua/rex_vitals/others.lua, with sample.lua's machines.
local sample = require("rex_vitals.sample")

local M = {}

function M.refresh(self, _, on_screen, resource)
  self.machines = {}
  for i, name in ipairs{ "studio", "den", "attic" } do
    self.machines[i] = {
      id = name, label = name, history = sample.history(name, 199),
      now = sample.read(name, 200, on_screen == name and resource or nil),
    }
  end
end

function M.close(self) self.machines = {} end

return M
