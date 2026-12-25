-- Where things go in a pane of any size, and where the arrow keys lead.
-- Run from the repository with Lua 5.1 or LuaJIT: lua test/screen_test.lua
package.path = "test/?.lua;" .. package.path
local check = require("check")
local cursor = require("rex_top.cursor")
local layout = require("rex_top.layout")
local same = check.same

-- Cards never go past the edges of the pane, and have a line for everything.
for machines = 1, 7 do
  for most = 1, 9 do
    local sizes = {}
    for i = 1, machines do sizes[i] = math.max(1, most - i % 3) end
    for width = 10, 220, 7 do
      for height = 1, 90, 4 do
        local plan = layout.cards(sizes, width, height)
        if plan then
          local total = 0
          for _, lines in ipairs(plan.heights) do total = total + lines end
          same(#plan.heights, math.ceil(machines / plan.columns), "rows")
          same(plan.columns * (plan.width + 1) + 1 <= width, true, "width")
          same(total <= height, true, "height")
          same(plan.bar >= 6 and plan.bar <= plan.width - 6, true, "bar")
          for i, size in ipairs(sizes) do
            local lines = plan.heights[math.ceil(i / plan.columns)]
            same(size * plan.step + 2 <= lines, true, "every resource")
          end
        end
      end
    end
  end
end
same(layout.cards({ 5, 6 }, 90, 40).columns, 1, "one above the other")
same(layout.cards({ 5, 6 }, 180, 40).columns, 2, "side by side")
same(layout.cards({ 5, 6 }, 90, 40).note, true, "room for notes")
same(layout.cards({ 5, 6 }, 90, 40).gap, 1, "room for blank lines")
same(layout.cards({ 5, 6 }, 90, 20).gap, 0, "no room for blank lines")
same(layout.cards({ 5, 6 }, 74, 50).step, 1, "bars beside where they fit")
same(layout.cards({ 5, 6 }, 34, 50).step, 2, "bars below in a narrow pane")
same(layout.cards({ 5, 6 }, 34, 35).gap, 0, "closer in a short one")
same(layout.cards({ 5, 6 }, 40, 25).step, 1, "bars beside in a shorter one")
same(layout.cards({ 5, 5, 5 }, 40, 10), nil, "no cards without room")

-- Up and down go through every machine in a column, and stop at the ends.
local function down(at, tile, step, columns)
  local a, b = cursor.vertical({ 5, 4, 6 }, at, tile, step, columns)
  return a .. "/" .. b
end
same(down(1, 1, 1, 1), "1/2", "down")
same(down(1, 5, 1, 1), "2/1", "down from the last tile")
same(down(2, 1, -1, 1), "1/5", "up from the first tile")
same(down(1, 1, -1, 1), "1/1", "up from the first of all")
same(down(3, 6, 1, 1), "3/6", "down from the last of all")
same(down(1, 5, 1, 2), "3/1", "down in the first column")
same(down(2, 4, 1, 2), "3/1", "down to a row that is shorter")
same(down(3, 1, -1, 2), "1/5", "up in the first column")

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
same(cursor.tile(two, "vram1"), 2, "a card without memory of its own")
same(cursor.tile(none, nil), 1, "no tile")
same(cursor.tile({}, "cpu"), 1, "no tiles")
same(table.concat(cursor.resources(two), " "), "cpu gpu disk", "resources")
same(cursor.turn({ "a", "b", "c" }, "c", 1), "a", "the next, around")
same(cursor.turn({ "a", "b", "c" }, "a", -1), "c", "the one before, around")
same(cursor.turn({ "a", "b" }, "gone", 1), "a", "the next of none")
same(cursor.turn({ "a", "b" }, "gone", -1), "b", "the one before none")
same(cursor.place({ { id = 7 } }, 8), nil, "no such machine")

check.finish()
