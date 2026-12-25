-- Where the arrow keys lead. Nothing here calls Rex, so tests can run it
-- anywhere.
--
-- The cursor is on one tile of one machine, and stays there when that tile's
-- page opens or closes. A tile is { id, resource }, such as "gpu2" and "gpu".
local M = {}

-- The place of an ID in a list, or nil.
function M.place(list, id)
  for i, one in ipairs(list) do
    if one.id == id then return i end
  end
end

-- The place of a tile, or else of one for the same resource, or else 1. So
-- the cursor can pass a machine without a GPU and still be on the GPU after.
function M.tile(tiles, id)
  local resource, like = (id or ""):match("^%a+"), nil
  for i, tile in ipairs(tiles) do
    if tile.id == id then return i end
    if tile.resource == resource then like = like or i end
  end
  return like or 1
end

-- The place above (step -1) or below (step 1) in a grid, or the same one when
-- there is none.
function M.vertical(count, at, step, columns)
  if not at then return step > 0 and 1 or count end
  local rows = math.ceil(count / columns)
  local row = math.floor((at - 1) / columns) + step
  if row < 0 or row >= rows then return at end
  return math.min(count, row * columns + (at - 1) % columns + 1)
end

-- The machine and tile to the left (step -1) or right (step 1) in a grid of
-- machines, around the ends of its row. sizes has each machine's tile count.
function M.horizontal(sizes, at, tile, step, columns)
  if tile + step >= 1 and tile + step <= sizes[at] then
    return at, tile + step
  end
  local first = at - (at - 1) % columns
  local last = math.min(#sizes, first + columns - 1)
  at = first + (at - first + step) % (last - first + 1)
  return at, step > 0 and 1 or math.max(1, sizes[at])
end

-- Each resource that the tiles are for, once.
function M.resources(tiles)
  local out, seen = {}, {}
  for _, tile in ipairs(tiles) do
    if not seen[tile.resource] then out[#out + 1] = tile.resource end
    seen[tile.resource] = true
  end
  return out
end

-- The next thing in a list, around its ends.
function M.turn(all, current, step)
  local at = step > 0 and 0 or 1
  for i, one in ipairs(all) do
    if one == current then at = i end
  end
  return all[(at + step - 1) % #all + 1]
end

return M
