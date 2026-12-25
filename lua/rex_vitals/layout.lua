-- Fits machines and their tiles into a pane of any size. Nothing here calls
-- Rex, so tests can run it anywhere.
local M = {}

M.GAP = 3         -- columns between tiles
M.TILE = 10       -- columns in a tile, at least
local EDGE = 6    -- columns that a card's outline and margins take
local LOWEST = 2  -- lines in a tile, at least: a name and a value
local TALLEST = 6 -- and at most

-- How many rows `count` tiles need in `width` columns, and how many go in
-- each. Rows are about as long as each other: three and two, not four and one.
function M.rows(count, width)
  local most = math.floor((width + M.GAP) / (M.TILE + M.GAP))
  local rows = math.max(1, math.ceil(count / math.max(1, most)))
  return rows, math.max(1, math.ceil(count / rows))
end

-- Lines that `rows` rows of tiles take, with a blank one between them.
function M.lines(rows, tall) return rows * (tall + 1) - 1 end

-- How tall tiles can be when `rows` rows of them share `room` lines, or nil.
function M.tall(rows, room)
  local tall = math.floor((room + 1) / rows) - 1
  return tall >= LOWEST and math.min(TALLEST, tall) or nil
end

-- A card for each machine, in columns. Returns { columns, width, height, rows,
-- across, tall, pad }, or nil when the pane is too small for that. pad is 1
-- when there is room for a blank line inside the outline.
function M.cards(machines, tiles, width, height)
  local best, most
  for columns = 1, machines do
    local card = math.floor((width - 1 - columns) / columns)
    if card - EDGE < M.TILE then break end
    local rows, across = M.rows(tiles, card - EDGE)
    local each = math.floor(height / math.ceil(machines / columns))
    local pad = 1
    local tall = M.tall(rows, each - 4)
    if not tall or tall < 4 then
      pad, tall = 0, M.tall(rows, each - 2)
    end
    -- Taller is better, and so are fewer rows and fewer cards side by side.
    local score = tall and 4 * math.min(4, tall) + tall - 3 * rows - columns
    if score and (not best or score > most) then
      most = score
      best = {
        columns = columns, width = card, rows = rows, across = across,
        tall = tall, pad = pad, height = M.lines(rows, tall) + 2 + 2 * pad,
      }
    end
  end
  return best
end

return M
