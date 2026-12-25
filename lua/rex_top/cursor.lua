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

-- The place of a tile, or else of one like it, or else 1. So the cursor can
-- pass a machine without a GPU and still be on the GPU after.
function M.tile(tiles, id)
  local kind, like, near = (id or ""):match("^%a+"), nil, nil
  local resource = kind == "vram" and "gpu" or kind
  for i, tile in ipairs(tiles) do
    if tile.id == id then return i end
    if tile.id:match("^%a+") == kind then like = like or i end
    if tile.resource == resource then near = near or i end
  end
  return like or near or 1
end

-- The machine and tile above (step -1) or below (step 1), in cards with their
-- tiles from top to bottom. It is the same one at the ends. sizes has how many
-- tiles each machine has, and columns is how many cards are side by side.
function M.vertical(sizes, at, tile, step, columns)
  if tile + step >= 1 and tile + step <= sizes[at] then
    return at, tile + step
  end
  local row = math.floor((at - 1) / columns) + step
  if row < 0 or row >= math.ceil(#sizes / columns) then return at, tile end
  at = math.min(#sizes, row * columns + (at - 1) % columns + 1)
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
