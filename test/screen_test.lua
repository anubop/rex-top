-- Where things go in a pane of any size, and where the arrow keys lead.
-- Run from the repository with Lua 5.1 or LuaJIT: lua test/screen_test.lua
package.path = "test/?.lua;" .. package.path
local check = require("check")
local cursor = require("rex_vitals.cursor")
local layout = require("rex_vitals.layout")
local same = check.same

-- Rows of tiles are about as long as each other, and none is left out.
for count = 1, 9 do
  for width = 1, 200 do
    local rows, across = layout.rows(count, width)
    same(rows * across >= count, true, "room for every tile")
    same((rows - 1) * across < count, true, "no empty row")
    local need = across * (layout.TILE + layout.GAP) - layout.GAP
    same(across == 1 or need <= width, true, "tiles side by side fit")
  end
end

-- Cards never go past the edges of the pane.
for machines = 1, 7 do
  for tiles = 1, 7 do
    for width = 10, 220, 7 do
      for height = 1, 90, 4 do
        local plan = layout.cards(machines, tiles, width, height)
        if plan then
          local down = math.ceil(machines / plan.columns)
          same(plan.columns * (plan.width + 1) + 1 <= width, true, "width")
          same(down * plan.height <= height, true, "height")
          same(plan.rows * plan.across >= tiles, true, "every tile")
          same(plan.tall >= 2, true, "room for a name and a value")
        end
      end
    end
  end
end
same(layout.cards(2, 5, 40, 40).rows, 3, "a narrow card wraps its tiles")
same(layout.cards(2, 5, 92, 40).rows, 1, "a wide one doesn't")
same(layout.cards(9, 5, 40, 10), nil, "no cards without room")

-- Up and down stay in their column, and stop at the ends.
same(cursor.vertical(3, 1, 1, 1), 2, "down")
same(cursor.vertical(3, 3, 1, 1), 3, "down from the last")
same(cursor.vertical(3, 1, -1, 1), 1, "up from the first")
same(cursor.vertical(4, 2, 1, 2), 4, "down in the second column")
same(cursor.vertical(4, 4, 1, 2), 4, "down from the last row")
same(cursor.vertical(3, 2, 1, 2), 3, "down to a row that is shorter")
same(cursor.vertical(3, nil, 1, 1), 1, "down from nowhere")
same(cursor.vertical(3, nil, -1, 1), 3, "up from nowhere")

-- Left and right stay in their row of machines and go around.
local function across(at, tile, step, columns)
  local a, b = cursor.horizontal({ 5, 4, 5 }, at, tile, step, columns)
  return a .. "/" .. b
end
same(across(1, 1, 1, 1), "1/2", "right")
same(across(1, 5, 1, 1), "1/1", "right from the last tile")
same(across(1, 1, -1, 1), "1/5", "left from the first tile")
same(across(1, 5, 1, 2), "2/1", "right to the card beside")
same(across(2, 4, 1, 2), "1/1", "right from the last card in the row")
same(across(1, 1, -1, 2), "2/4", "left from the first card in the row")
same(across(3, 5, 1, 2), "3/1", "right with no card beside")

-- The cursor keeps to its resource on machines that differ.
local two = {
  { id = "cpu", resource = "cpu" }, { id = "gpu1", resource = "gpu" },
  { id = "gpu2", resource = "gpu" }, { id = "disk", resource = "disk" },
}
local none = {
  { id = "cpu", resource = "cpu" }, { id = "disk", resource = "disk" },
}
same(cursor.tile(two, "gpu2"), 3, "the second card")
same(cursor.tile(two, "gpu4"), 2, "a card that this machine doesn't have")
same(cursor.tile(two, "gpu"), 2, "a resource")
same(cursor.tile(none, "gpu2"), 1, "no card at all")
same(cursor.tile(none, nil), 1, "no tile")
same(cursor.tile({}, "cpu"), 1, "no tiles")
same(table.concat(cursor.resources(two), " "), "cpu gpu disk", "resources")
same(cursor.turn({ "a", "b", "c" }, "c", 1), "a", "the next, around")
same(cursor.turn({ "a", "b", "c" }, "a", -1), "c", "the one before, around")
same(cursor.turn({ "a", "b" }, "gone", 1), "a", "the next of none")
same(cursor.turn({ "a", "b" }, "gone", -1), "b", "the one before none")
same(cursor.place({ { id = 7 } }, 8), nil, "no such machine")

check.finish()
