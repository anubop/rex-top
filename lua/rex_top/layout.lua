-- Fits machines into a pane of any size. Nothing here calls Rex, so tests can
-- run it anywhere.
local M = {}

-- Columns in a resource's line: its name, its value and a note, with the bar
-- in between.
M.NAME = 9
M.VALUE = 9
M.NOTE = 14
local GAP = 2       -- columns around the bar
local EDGE = 6      -- columns that a card's outline and margins take
local SHORTEST = 6  -- columns in a bar, at least
local NOTED = 24    -- and beside a note
local NARROWEST = 17
local WIDEST = 110  -- columns from which cards are better side by side

-- Lines for `size` resources in a card with its outline.
local function lines(size, plan)
  return size * plan.step + (size - 1) * plan.gap + 2 + 2 * plan.pad
end

-- The ways to fill a card with resources, from airy to tight.
local SPACES = {
  { gap = 1, pad = 1, score = 4 }, { gap = 0, pad = 1, score = 3 },
  { gap = 0, pad = 0, score = 0 },
}

-- A card for each machine, in columns. sizes has how many resources each has.
-- Returns nil when the pane is too small, or a plan:
--   columns, width  cards side by side, and the width of each
--   heights         the height of each row of cards
--   step            lines for a resource: 2 when its bar goes below its name
--   gap, pad        blank lines between resources, and inside the outline
--   bar, note       the width of a bar, and whether there is room for notes
function M.cards(sizes, width, height)
  local best, most
  local function try(columns, card, step, space)
    local plan = {
      columns = columns, width = card, step = step, gap = space.gap,
      pad = space.pad, bar = card - EDGE, heights = {},
    }
    if step == 1 then
      plan.bar = plan.bar - M.NAME - M.VALUE - GAP
      plan.note = plan.bar - GAP - M.NOTE >= NOTED
      if plan.note then plan.bar = plan.bar - GAP - M.NOTE end
      if plan.bar < SHORTEST then return end
    end
    local total = 0
    for first = 1, #sizes, columns do
      local tallest = 0
      for i = first, math.min(#sizes, first + columns - 1) do
        tallest = math.max(tallest, lines(math.max(1, sizes[i]), plan))
      end
      plan.heights[#plan.heights + 1], total = tallest, total + tallest
    end
    -- Long bars and blank lines are good, and so are cards that aren't far
    -- wider than what they say. Bars beside names are thicker than below.
    local score = math.min(NOTED, plan.bar) / 8 + space.score - columns / 2
      - (step == 2 and 0.5 or 0) - (card > WIDEST and 3 or 0)
    if total <= height and (not best or score > most) then
      best, most = plan, score
    end
  end

  for columns = 1, #sizes do
    local card = math.floor((width - 1 - columns) / columns)
    if card - EDGE < NARROWEST then break end
    for _, space in ipairs(SPACES) do
      try(columns, card, 1, space)
      try(columns, card, 2, space)
    end
  end
  return best
end

return M
