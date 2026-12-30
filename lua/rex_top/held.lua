-- Holds the commands that run for longer than one callback. Rex stops a
-- command when the callback that started it returns, and runs the callbacks
-- that belong to no block one at a time. So there is only one of those, which
-- stays for as long as anything here needs it.
local M = {}

local PAUSE = 0.25 -- seconds between steps

local steps = {}
local holding = false

-- Calls step() again and again, until it returns false. The commands that it
-- starts can run until then, and so can those of every other step.
function M.add(step)
  steps[#steps + 1] = step
  if holding then return end
  holding = true
  rex.after(0, function()
    while steps[1] do
      for i = #steps, 1, -1 do
        if steps[i]() == false then table.remove(steps, i) end
      end
      if steps[1] then rex.sleep(PAUSE) end
    end
    holding = false
  end)
end

return M
