-- Replay a walk across the planet's east edge: stand the hiker on open
-- ground just before it, walk east, and check that the hiker comes back on
-- the west side, on the ground, with the camera and the drawn ground
-- following without a jump. verify() also checks that the heights and the
-- collider repeat across the edges, that the peak is the highest ground,
-- and that a seed always builds the same planet.
local Hiker = require("hiker")
local Planet = require("planet")

local START, STOP = 10, 110

local function game()
  return package.loaded.__tua_replay_game
end

-- A row where the ground runs gently across the east edge, with no tree or
-- rock in the way on either side of it.
local function crossing(planet)
  local size = planet.size
  local filter = {
    mask = {
      trees = true,
      props = true,
    },
  }
  for step = 0, size * 2 - 1 do
    local z = (step + 0.5) / 2
    local base = Planet.height(planet, size - 4, z)
    local open = true
    for i = 0, 16 do
      local x = size - 4 + i * 0.5
      local steep = Planet.grade(planet, x, z) > 0.2
      local rise = math.abs(Planet.height(planet, x, z) - base) > 0.8
      if steep or rise then
        open = false
        break
      end
    end
    for _, lane in ipairs({ -0.6, 0, 0.6 }) do
      if open then
        local hit = planet.world:raycast({
          origin = {
            x = size - 4,
            y = base + 0.9,
            z = z + lane,
          },
          direction = {
            x = 1,
            y = 0,
            z = 0,
          },
        }, 9, filter)
        open = hit == nil
      end
    end
    if open then
      return z
    end
  end
  error("no open row across the east edge")
end

local row
local records = {}

local function chunkAt(planet, x, z)
  local per = planet.size / Planet.CHUNK
  return planet.chunks[math.floor(z / Planet.CHUNK) * per + math.floor(x / Planet.CHUNK) + 1]
end

local function beforeFrame(context)
  local running = game()
  local frame = context.frame
  if frame == 2 then
    local planet, hiker = running.planet, running.hiker
    row = crossing(planet)
    local x = planet.size - 3
    local feet = {
      x = x,
      y = Planet.height(planet, x, row) + 0.05,
      z = row,
    }
    assert(hiker.body:place(feet, Hiker.FILTER), "the hiker fits before the edge")
    hiker.feet = hiker.body:shape().feet
    hiker.velocity = {
      x = 0,
      y = 0,
      z = 0,
    }
    -- Up walks away from the camera: with the camera to the west, east.
    running.orbit.yaw = -math.pi / 2
    running.view.target = Hiker.chest(hiker)
  elseif frame == START then
    context.key("up", true)
  elseif frame == STOP then
    context.key("up", false)
  end
  if frame >= START then
    local planet = running.planet
    local feet, eye = running.hiker.feet, running.camera.eye
    table.insert(records, {
      x = feet.x,
      z = feet.z,
      eyeX = eye.x - feet.x,
      eyeZ = eye.z - feet.z,
      wraps = running.view.wraps,
      -- Where the chunks on either side of the edge draw.
      east = chunkAt(planet, planet.size - 8, row).offsetX,
      west = chunkAt(planet, 8, row).offsetX,
    })
  end
end

local function verifyCrossing(running)
  local planet, hiker = running.planet, running.hiker
  local size = planet.size
  assert(running.view.wraps == 1, "the hiker crossed one edge")
  assert(hiker.feet.x > 0 and hiker.feet.x < 4, "the hiker came back on the west side")
  assert(math.abs(hiker.feet.z - row) < 0.3, "the hiker kept walking east")
  assert(hiker.mode == "ground", "the hiker stands on the ground")
  local ground = Planet.height(planet, hiker.feet.x, hiker.feet.z)
  assert(math.abs(hiker.feet.y - ground) < 0.4, "the hiker stands on the ground under them")
  -- Every frame moves the hiker a step east, across the edge too, and the
  -- camera keeps its place behind them.
  local crossed = 0
  for i = 2, #records do
    local before, after = records[i - 1], records[i]
    local step = Planet.across(before.x, after.x)
    assert(step >= 0 and step < 0.1, ("frame %d steps the hiker east, not %g"):format(i, step))
    if after.wraps ~= before.wraps then
      crossed = crossed + 1
      assert(after.x - before.x < -size / 2, "the crossing frame carries the hiker back")
    end
    local turn = math.abs(after.eyeX - before.eyeX) + math.abs(after.eyeZ - before.eyeZ)
    assert(turn < 0.2, ("frame %d keeps the camera behind the hiker"):format(i))
  end
  assert(crossed == 1, "one frame carried the hiker")
  -- Before the edge, the west side of the map draws a map width east,
  -- ahead of the hiker. After it, the east side draws a map width west,
  -- behind them, and each side draws next to the hiker.
  local first, last = records[1], records[#records]
  assert(first.east == 0 and first.west == size, "the west side draws ahead of the edge")
  assert(last.east == -size and last.west == 0, "the east side draws behind the hiker")
end

local function verifyRepeats(planet)
  local size = planet.size
  for _, spot in ipairs({
    { 3.25, 17.5 },
    { 50.5, 0.75 },
    { 91.25, 64.25 },
  }) do
    local x, z = spot[1], spot[2]
    local here = Planet.shapeAt(x, z, planet.seed, planet.peak)
    assert(math.abs(here - Planet.shapeAt(x + size, z, planet.seed, planet.peak)) < 1e-9)
    assert(math.abs(here - Planet.shapeAt(x, z - size, planet.seed, planet.peak)) < 1e-9)
  end
  -- Past each edge the collider has the heights of the other side.
  for z = 0.3, size, 7.9 do
    for _, x in ipairs({ -3.4, -0.15, size + 0.15, size + 2.6 }) do
      local inside = x % size
      local there = planet.field:surface(x, z)
      local here = planet.field:surface(inside, z)
      assert(math.abs(there - here) < 1e-6, ("the collider repeats at x %g"):format(x))
      there = planet.field:surface(z, x)
      here = planet.field:surface(z, inside)
      assert(math.abs(there - here) < 1e-6, ("the collider repeats at z %g"):format(x))
    end
  end
end

local function verifyPeak(planet)
  local highest, hx, hz = -math.huge, 0, 0
  for z = 0, planet.size - 1 do
    for x = 0, planet.size - 1 do
      local y = Planet.height(planet, x, z)
      if y > highest then
        highest, hx, hz = y, x, z
      end
    end
  end
  local dx = Planet.across(planet.peak.x, hx)
  local dz = Planet.across(planet.peak.z, hz)
  assert(dx * dx + dz * dz < 8 * 8, "the highest ground is on the peak")
  assert(highest > 10, "the peak rises above the hills")
end

local function verifySeed(planet)
  local started = os.clock()
  local again = Planet.create(planet.seed)
  local seconds = os.clock() - started
  assert(again.trees == planet.trees and again.rocks == planet.rocks, "a seed plants the same")
  assert(again.peak.x == planet.peak.x and again.peak.z == planet.peak.z)
  Planet.release(again)
  print(("TUA_PLANET_BUILD\t%.3f"):format(seconds))
end

local function verify()
  local running = game()
  verifyCrossing(running)
  verifyRepeats(running.planet)
  verifyPeak(running.planet)
  verifySeed(running.planet)
end

return {
  beforeFrame = beforeFrame,
  verify = verify,
}
