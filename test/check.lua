-- What the tests share. Run them from the repository.
package.path = "lua/?.lua;" .. package.path

local M = { run = 0, failed = 0 }

function M.same(got, want, what)
  M.run = M.run + 1
  if got == want then return end
  M.failed = M.failed + 1
  if M.failed <= 20 then
    print(("%s: got %s, want %s"):format(what, tostring(got), tostring(want)))
  end
end

function M.finish()
  print(("%d checks, %d failed"):format(M.run, M.failed))
  os.exit(M.failed == 0 and 0 or 1)
end

return M
