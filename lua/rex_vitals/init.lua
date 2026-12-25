-- Declares the Vitals block and an action that opens it. Rex runs the block
-- itself, block.lua, in a process of its own.
local M = {}

local DEFAULTS = {
  interval = 2, -- seconds between readings, from 1 to 60
  hosts = true, -- true for all of Rex's hosts, false for none, or a list of
                -- their labels
  resources = { "cpu", "memory", "gpu", "disk", "network" },
  nvidia = true, -- false never runs nvidia-smi
  alert_at = 90, -- percent from which a resource gets the alert color
  -- Anything that rex.tui.style() takes. Names are the theme's own colors.
  colors = {
    cpu = "blue", memory = "magenta", gpu = "green", disk = "yellow",
    network = "cyan", alert = "red", warning = "yellow",
    track = { light = "#e4e6ea", dark = 236 }, -- behind graphs, and the cursor
  },
}

local function merge(defaults, opts)
  local out = {}
  for key, default in pairs(defaults) do
    local value = opts[key]
    if value == nil then value = default end
    out[key] = value
  end
  for key in pairs(opts) do
    if defaults[key] == nil then
      rex.log("warn", "rex-vitals: no option named " .. tostring(key))
    end
  end
  return out
end

-- Declares the block. opts can have any of the names in DEFAULTS.
function M.setup(opts)
  opts = opts or {}
  if not rex.plugin then
    rex.log("warn", "rex-vitals needs Rex Server 1.1 or later")
    return
  end

  local settings = merge(DEFAULTS, opts)
  settings.colors = merge(DEFAULTS.colors, opts.colors or {})
  local interval = math.floor(tonumber(settings.interval) or 2)
  settings.interval = math.max(1, math.min(60, interval))
  rex.plugin{
    name = "anubop.vitals", module = "rex_vitals.block", settings = settings,
  }

  rex.action{
    name = "vitals",
    title = "Open Vitals",
    description = "Show how busy your machines are, and with what.",
    run = function(ctx)
      local split, err = rex.session.new_split{
        anchor_id = ctx.block_id,
        direction = "horizontal",
        side = "after",
        focus = true,
        layout = rex.layout.block{ flavor = "anubop.vitals.monitor" },
      }
      if not split then error(err, 0) end
    end,
  }
end

return M
