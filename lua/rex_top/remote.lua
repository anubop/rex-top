-- Reads another machine for others.lua, which runs this file with `rex do`,
-- connected to that machine. For each line on standard input, a resource or
-- nothing, it prints a line of JSON: a reading, or { problem }.
--
-- The readings come from a hidden probe block. It goes into a session that is
-- open there anyway. A block that Rex itself starts on another host would
-- show up there as a new session.
local CREATOR = "anubop.top"

local probe

-- The first session, but rather not one that Rex made for another host's
-- block, as that should end with it.
local function choose(sessions)
  for _, session in ipairs(sessions) do
    if not (session.label or ""):find("%(remote%)$") then return session end
  end
  return sessions[1]
end

-- Starts a probe, or returns nil and why not.
local function start()
  -- Without an answer to this, the connection is gone. End, so that
  -- others.lua makes a new one.
  local found, err = rex.call("session.list", {})
  if not found then error(err, 0) end
  local session = choose(found.sessions or {})
  if not session then return nil, "no session is open there" end
  local id, done = session.session_id, nil
  done, err = rex.call("session.attach", { session_id = id })
  if not done then return nil, err end
  done, err = rex.session.new_block{
    session_id = id, flavor = CREATOR .. ".probe", label = "rex-top probe",
  }
  if not done then return nil, err end
  return rex.block(done.block_id, CREATOR)
end

local function read(resource)
  if probe then
    local now = probe:read{ resource = resource }
    if now then return now end
  end
  local now, err
  probe, err = start()
  if probe then now, err = probe:read{ resource = resource } end
  return now or { problem = tostring(err) }
end

for line in io.lines() do
  local now = read(line:match("%a+"))
  io.stdout:write(rex.json.encode(now), "\n")
  io.stdout:flush()
end
if probe then probe:stop() end
