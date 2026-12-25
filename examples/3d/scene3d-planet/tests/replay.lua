-- Replay a walk across the planet's east edge: stand the hiker on open
-- ground just before it, walk east, and check that the hiker comes back on
-- the west side, on the ground, with the camera and the drawn ground
-- following without a jump. Then try the cliff around the peak at its
-- foot: the start's stamina, even with a jump, does not get the hiker up.
-- Walk into a pair of climbing gloves past the first hub, which takes
-- every pair away and gives two more pips, and try again: now the hiker
-- gets up. verify() also checks that the heights and the
-- collider repeat across the edges, that paths join the places along
-- gentle steps with no tree on them, that the generator's level design
-- rules hold on many seeds, and that a seed always builds the same planet.
local Gloves = require("gloves")
local Hiker = require("hiker")
local Paths = require("paths")
local Planet = require("planet")

local START, STOP = 10, 110
-- The frame the crossing is checked at, once the hiker has stopped.
local SETTLED = 115
-- The frames of the first try at the gate, with the start's stamina and a
-- jump, the walk to a pair of gloves, and the try with the gloves. The
-- replay ends at GATE_END.
local GATE_TRY, GLOVES_WALK, GATE_GEAR, GATE_END = 120, 460, 560, 900
-- How tall a climb up the gate can be, as Planet.climbAt measures it. Over
-- sixty seeds the climbs measure 4.8 to 5.1. At the lowest of them the
-- start's two pips with the best jump got the hiker 4.3 units above the
-- foot and one more pip 5.6, while at the tallest foot two more pips got
-- them up. The first try below gets up a gate 3.2 units tall but not one
-- 3.6 tall.
local GATE_BLOCKS = 4.6
local GATE_OPENS = 5.3
-- The seeds whose layouts the level design rules are checked on. Seed 107
-- lays its paths twice: the first time they meet nowhere. On seed 11 a
-- path passes 1.4 units from the first hub's middle and still leaves it.
local RULE_SEEDS = { 1, 2, 3, 4, 5, 6, 7, 8, 11, 107 }
-- The most route steps from the start to the first hub, and to a pair of
-- gloves.
local HUB_WALK = 60
local GLOVES_STEPS = 70
-- How much lower all ground far from the peak lies than its top.
local LONE_PEAK = 4
-- The most a path's drawn line turns from one step to the next on average,
-- in degrees, and how far it strays from the cells the search found. The
-- cells alone turn about 16 degrees a step. A line strays most where it
-- rounds a hook, such as the last bend into the gate's foot.
local SMOOTH_TURN = 8
local LINE_STRAY = 2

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
-- The hiker at the end of the crossing, and whether they stood on the
-- ground inside the gate during the first try at it.
local crossed
local climbedEarly = false
-- Where the pairs of gloves were, and whether a pair moved to its copy
-- nearest a point across an edge.
local glovesAt = {}
local wrapped = false

local function chunkAt(planet, x, z)
  local per = planet.size / Planet.CHUNK
  return planet.chunks[math.floor(z / Planet.CHUNK) * per + math.floor(x / Planet.CHUNK) + 1]
end

-- Stand the hiker at a point, rested, with the camera behind them, so up
-- walks toward another point.
local function standAt(running, x, z, toward)
  local planet, hiker = running.planet, running.hiker
  local feet = {
    x = x,
    y = Planet.height(planet, x, z) + 0.05,
    z = z,
  }
  -- On a slope the hiker's capsule reaches into the ground, so lift them
  -- until they fit and let them drop.
  local lifted = 0
  while not hiker.body:place(feet, Hiker.FILTER) do
    lifted = lifted + 1
    assert(lifted <= 20, "the hiker fits where the replay stands them")
    feet.y = feet.y + 0.05
  end
  hiker.feet = hiker.body:shape().feet
  hiker.velocity = {
    x = 0,
    y = 0,
    z = 0,
  }
  hiker.mode = "air"
  hiker.wall = nil
  hiker.tired = false
  hiker.stamina = hiker.staminaMax
  local towardX = Planet.across(x, toward.x)
  local towardZ = Planet.across(z, toward.z)
  running.orbit.yaw = math.atan2(-towardX, -towardZ)
  running.view.target = Hiker.chest(hiker)
end

-- Stand the hiker at the gate's foot, facing the cliff.
local function standAtFoot(running)
  local planet = running.planet
  local gate = planet.gate
  local foot = planet.places[gate.foot]
  standAt(running, foot.x, foot.z, planet.places[gate.top])
end

-- Stand the hiker on the path a few steps before a pair of gloves, facing
-- it.
local function standBeforeGloves(running, pair)
  local spot = pair.spot
  local nearest, best = nil, math.huge
  for _, link in ipairs(running.planet.links) do
    for index = 5, #link.line do
      local at = link.line[index]
      local dx, dz = Planet.across(spot.x, at[1]), Planet.across(spot.z, at[2])
      if dx * dx + dz * dz < best then
        nearest, best = link.line[index - 4], dx * dx + dz * dz
      end
    end
  end
  local size = running.planet.size
  standAt(running, nearest[1] % size, nearest[2] % size, spot)
end

-- Ask the gloves to follow a point a few units across the map's west edge
-- from the first pair: that pair should move to its copy a map width west.
local function checkWrap(running)
  local gloves, size = running.gloves, running.planet.size
  local pair = gloves.pairs[1]
  local spot = pair.spot
  local pips = Gloves.update(gloves, {
    x = spot.x - size + 3,
    y = spot.y,
    z = spot.z,
  }, 0)
  wrapped = pips == 0 and pair.shiftX == -size and pair.shiftZ == 0
end

-- Where the hiker is, and whether they stand inside the gate, past the
-- middle of its cliff. A climber can reach past the middle; only standing
-- there counts as getting up.
local function where(running)
  local planet, hiker = running.planet, running.hiker
  local feet = hiker.feet
  return {
    x = feet.x,
    y = feet.y,
    z = feet.z,
    mode = hiker.mode,
    wraps = running.view.wraps,
    up = hiker.mode == "ground" and Planet.inside(planet.gate.center, feet.x, feet.z),
  }
end

local function climbGate(context, running)
  local frame = context.frame
  if frame > GATE_TRY and frame < GLOVES_WALK and where(running).up then
    climbedEarly = true
  end
  if frame == 2 then
    for _, pair in ipairs(running.gloves.pairs) do
      table.insert(glovesAt, pair.spot)
    end
  elseif frame == GATE_TRY or frame == GATE_GEAR then
    standAtFoot(running)
  elseif frame == GLOVES_WALK - 1 then
    checkWrap(running)
  elseif frame == GLOVES_WALK then
    standBeforeGloves(running, running.gloves.pairs[1])
  elseif frame == GATE_TRY + 5 or frame == GLOVES_WALK + 5 or frame == GATE_GEAR + 5 then
    context.key("up", true)
  elseif frame == GATE_TRY + 15 then
    -- A jump as the hiker nears the cliff, which reaches highest.
    context.key("space", true)
  elseif frame == GATE_TRY + 17 then
    context.key("space", false)
  elseif frame == GLOVES_WALK - 2 or frame == GATE_GEAR - 1 or frame == GATE_END - 5 then
    context.key("up", false)
  end
end

local function beforeFrame(context)
  local running = game()
  local frame = context.frame
  climbGate(context, running)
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
  if frame == SETTLED then
    crossed = where(running)
  end
  if frame >= START and frame <= STOP then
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
  local planet = running.planet
  local size = planet.size
  assert(crossed.wraps == 1, "the hiker crossed one edge")
  assert(crossed.x > 0 and crossed.x < 4, "the hiker came back on the west side")
  assert(math.abs(crossed.z - row) < 0.3, "the hiker kept walking east")
  assert(crossed.mode == "ground", "the hiker stands on the ground")
  local ground = Planet.height(planet, crossed.x, crossed.z)
  assert(math.abs(crossed.y - ground) < 0.4, "the hiker stands on the ground under them")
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

-- One main peak, so climbing is progress: the peak is the highest
-- ground, it rises above the hills, and all ground farther than the
-- peak's radius from it lies at least LONE_PEAK units lower.
local function verifyPeak(layout)
  local peak = layout.peak
  local top = Planet.height(layout, peak.x, peak.z)
  assert(top > 10, "the peak rises above the hills")
  local radius = Planet.PEAK_RADIUS
  for z = 0, layout.size - 1 do
    for x = 0, layout.size - 1 do
      local y = Planet.height(layout, x, z)
      assert(y <= top + 1e-6, "the peak is the highest ground")
      local dx, dz = Planet.across(peak.x, x), Planet.across(peak.z, z)
      if dx * dx + dz * dz > radius * radius then
        assert(y <= top - LONE_PEAK, "no other ground rivals the peak")
      end
    end
  end
end

-- Whether the links join every place into one network, so the paths from
-- any place lead to all the others.
local function joinsAll(layout)
  local group = {}
  local function find(place)
    while group[place] ~= place do
      place = group[place]
    end
    return place
  end
  for index = 1, #layout.places do
    group[index] = index
  end
  for _, link in ipairs(layout.links) do
    group[find(link.from)] = find(link.to)
  end
  -- A climb joins the gate's foot to its top.
  group[find(layout.gate.foot)] = find(layout.gate.top)
  for index = 2, #layout.places do
    if find(index) ~= find(1) then
      return false
    end
  end
  return true
end

-- How many route steps the hiker walks from the start to the nearest hub,
-- or nil if no path reaches one.
local function walkToHub(layout)
  local size = layout.size
  local function cell(x, z)
    return (math.floor(z) % size) * size + math.floor(x) % size
  end
  local neighbors = {}
  for _, link in ipairs(layout.links) do
    local route = link.route
    for index = 2, #route do
      local a = cell(route[index - 1][1], route[index - 1][2])
      local b = cell(route[index][1], route[index][2])
      neighbors[a] = neighbors[a] or {}
      neighbors[b] = neighbors[b] or {}
      neighbors[a][b] = true
      neighbors[b][a] = true
    end
  end
  local hubs = {}
  for _, hub in ipairs(layout.hubs) do
    hubs[cell(hub.x, hub.z)] = true
  end
  local first = cell(layout.start.x, layout.start.z)
  local steps = {
    [first] = 0,
  }
  local queue, head = { first }, 1
  while head <= #queue do
    local at = queue[head]
    head = head + 1
    if hubs[at] then
      return steps[at]
    end
    for beside in pairs(neighbors[at] or {}) do
      if steps[beside] == nil then
        steps[beside] = steps[at] + 1
        table.insert(queue, beside)
      end
    end
  end
  return nil
end

-- Paths that meet at hubs, so following one leads back: the paths join
-- every place, a round clearing marks each place where three or more of
-- them meet, the start's path soon reaches one, and only one path climbs
-- to the summit.
local function verifyHubs(layout)
  assert(#layout.places >= 4, "the generator finds places for paths to join")
  assert(joinsAll(layout), "the paths and the gate join every place")
  local gate = layout.gate
  assert(Paths.meeting(layout.links, gate.foot) == 1, "one path ends at the gate's foot")
  local trails = Paths.meeting(layout.links, gate.summit)
  assert(trails == 1, "a trail climbs from the gate to the summit")
  assert(#layout.hubs >= 1, "paths meet at a hub")
  for _, hub in ipairs(layout.hubs) do
    assert(Paths.leaving(layout.paths, hub, Paths.HUB_RING) >= 3, "three paths leave each hub")
    for turn = 0, 7 do
      local angle = turn * math.pi / 4
      local x = hub.x + math.cos(angle) * (Paths.CLEARING - 0.3)
      local z = hub.z + math.sin(angle) * (Paths.CLEARING - 0.3)
      assert(Paths.coverAt(layout.paths, x, z) > 0.5, "a round clearing marks each hub")
    end
  end
  local walk = walkToHub(layout)
  assert(walk ~= nil and walk <= HUB_WALK, "the start's path soon reaches a hub")
end

-- Several copies of a key item near the start, where taking one removes
-- the rest: pairs of climbing gloves lie past the hub the paths reach
-- first from the start, on different paths, each a short walk from the
-- start and outside the gate.
local function verifyGloves(layout)
  local size = layout.size
  local steps = Paths.walks(size, layout.links, layout.start)
  local hubSteps = math.huge
  for _, hub in ipairs(layout.hubs) do
    hubSteps = math.min(hubSteps, steps[Paths.cellAt(size, hub.x, hub.z)] or math.huge)
  end
  assert(#layout.gloves >= 2, "at least two pairs of gloves lie near the start")
  for index, pair in ipairs(layout.gloves) do
    local walk = steps[Paths.cellAt(size, pair.cell[1], pair.cell[2])]
    assert(walk and walk > hubSteps, "each pair lies past the first hub")
    assert(walk <= GLOVES_STEPS, "each pair lies a short walk from the start")
    assert(Paths.coverAt(layout.paths, pair.x, pair.z) > 0.5, "each pair lies on a path")
    local center = layout.gate.center
    assert(not Planet.inside(center, pair.x, pair.z), "the gloves lie outside the gate")
    for other = index + 1, #layout.gloves do
      local dx = Planet.across(pair.x, layout.gloves[other].x)
      local dz = Planet.across(pair.z, layout.gloves[other].z)
      assert(dx * dx + dz * dz > 9, "the pairs lie on different paths")
    end
  end
end

-- A cliff as a gate between regions, passable with a new ability: the
-- gate rings the summit and its trail and leaves every other place
-- outside. Nowhere around it can the start's stamina climb it, and at its
-- foot, where the path ends, four pips can.
local function verifyGate(layout)
  local gate = layout.gate
  for index, place in ipairs(layout.places) do
    local above = index == gate.top or index == gate.summit
    assert(Planet.inside(gate.center, place.x, place.z) == above, "the gate rings the summit")
  end
  for turn = 0, 179 do
    local climb = Planet.climbAt(layout, turn * math.pi / 90)
    assert(climb >= GATE_BLOCKS, "the start's stamina climbs the gate nowhere")
  end
  local foot, center = layout.places[gate.foot], gate.center
  local angle = math.atan2(Planet.across(center.z, foot.z), Planet.across(center.x, foot.x))
  assert(Planet.climbAt(layout, angle) <= GATE_OPENS, "four pips climb the gate at its foot")
end

-- The level design rules hold on every seed checked, not only the one the
-- replay walks on.
local function verifyRules()
  local started = os.clock()
  for _, seed in ipairs(RULE_SEEDS) do
    local layout = Planet.layout(seed)
    verifyPeak(layout)
    verifyHubs(layout)
    verifyGate(layout)
    verifyGloves(layout)
  end
  print(("TUA_PLANET_RULES\t%d\t%.3f"):format(#RULE_SEEDS, os.clock() - started))
end

-- The angle, in degrees, between each step of a line and the next.
local function turns(line, into)
  for index = 2, #line - 1 do
    local ax = line[index][1] - line[index - 1][1]
    local az = line[index][2] - line[index - 1][2]
    local bx = line[index + 1][1] - line[index][1]
    local bz = line[index + 1][2] - line[index][2]
    local lengths = math.sqrt((ax * ax + az * az) * (bx * bx + bz * bz))
    local cosine = math.max(-1, math.min(1, (ax * bx + az * bz) / lengths))
    table.insert(into, math.deg(math.acos(cosine)))
  end
end

-- Paths draw along smooth lines that stay near the cells the search found
-- and end at their places.
local function verifySmooth(planet)
  local angles = {}
  for _, link in ipairs(planet.links) do
    local line, route = link.line, link.route
    for _, ends in ipairs({ { 1, 1 }, { #line, #route } }) do
      local drawn, found = line[ends[1]], route[ends[2]]
      assert(drawn[1] == found[1] and drawn[2] == found[2], "a path ends at its place")
    end
    turns(link.line, angles)
    for index, at in ipairs(link.route) do
      local dx = link.line[index][1] - at[1]
      local dz = link.line[index][2] - at[2]
      assert(dx * dx + dz * dz <= LINE_STRAY * LINE_STRAY, "a path stays near its route")
    end
  end
  local total = 0
  for _, angle in ipairs(angles) do
    total = total + angle
  end
  assert(total / #angles < SMOOTH_TURN, "paths draw along smooth lines")
end

-- Paths join the start and the places along steps between neighboring
-- cells, none steeper than a path takes. Their material map repeats with
-- the map past each edge, and no tree stands on their drawn lines or in a
-- hub's clearing.
local function verifyPaths(planet)
  local size = planet.size
  local onPath = {
    mask = {
      trees = true,
    },
  }
  local summit = planet.gate.summit
  for _, link in ipairs(planet.links) do
    -- The trail to the summit climbs a mountain and may be steeper.
    local trail = link.from == summit or link.to == summit
    local steepest = trail and Paths.TRAIL_RISE or Paths.MAX_RISE
    local points = link.route
    for index = 2, #points do
      local a, b = points[index - 1], points[index]
      local dx, dz = math.abs(b[1] - a[1]), math.abs(b[2] - a[2])
      assert(dx <= 1 and dz <= 1 and dx + dz > 0, "a path steps between neighboring cells")
      local rise = math.abs(Planet.height(planet, b[1], b[2]) - Planet.height(planet, a[1], a[2]))
      assert(rise <= steepest, "a path takes no step steeper than its limit")
    end
    for _, at in ipairs(link.line) do
      local x, z = at[1] % size, at[2] % size
      local center = {
        x = x,
        y = Planet.height(planet, x, z) + 1,
        z = z,
      }
      assert(#planet.world:overlapSphere(center, 0.5, onPath) == 0, "no tree stands on a path")
    end
  end
  for _, hub in ipairs(planet.hubs) do
    local center = {
      x = hub.x,
      y = Planet.height(planet, hub.x, hub.z) + 1,
      z = hub.z,
    }
    local trees = planet.world:overlapSphere(center, Paths.CLEARING - 0.4, onPath)
    assert(#trees == 0, "no tree stands in a hub's clearing")
  end
  local start = planet.start
  assert(Paths.coverAt(planet.paths, start.x, start.z) > 0.5, "a path leaves the start")
  -- The map's margin past each edge has the pixels from inside the other.
  local image = Paths.image(planet.paths, Planet.MARGIN)
  local margin = Planet.MARGIN * Paths.RESOLUTION
  local pixels = planet.paths.pixels
  local painted = 0
  for row = 0, image:getHeight() - 1 do
    for column = 0, margin - 1 do
      local inside = image:getPixel(column + pixels, row)
      assert(image:getPixel(column, row) == inside, "the west margin repeats the east side")
      assert(image:getPixel(row, column) == image:getPixel(row, column + pixels))
    end
  end
  for row = 0, image:getHeight() - 1 do
    for column = 0, image:getWidth() - 1 do
      if image:getPixel(column, row) > 0.5 then
        painted = painted + 1
      end
    end
  end
  image:release()
  assert(painted > 100, "the paths cover some ground")
end

local function verifySeed(planet)
  local started = os.clock()
  local again = Planet.create(planet.seed)
  local seconds = os.clock() - started
  assert(again.trees == planet.trees and again.rocks == planet.rocks, "a seed plants the same")
  assert(again.peak.x == planet.peak.x and again.peak.z == planet.peak.z)
  assert(#again.links == #planet.links, "a seed lays the same paths")
  assert(#again.hubs == #planet.hubs, "a seed makes the same hubs")
  assert(#again.gloves == #planet.gloves, "a seed lays the same gloves")
  Planet.release(again)
  print(("TUA_PLANET_BUILD\t%.3f"):format(seconds))
end

-- The start's stamina, with a jump, does not get the hiker up the gate at
-- its foot. Walking into a pair of gloves takes every pair away and gives
-- two more pips, which do. No tree or rock stands near the gate to help a
-- climber up.
local function verifyClimb(running)
  assert(not climbedEarly, "the start's stamina does not climb the gate")
  assert(wrapped, "a pair of gloves moves to its copy nearest the hiker")
  local gloves, hiker = running.gloves, running.hiker
  assert(gloves.taken, "the hiker takes a pair of gloves")
  assert(#gloves.pairs == 0, "taking one pair takes the others away")
  local sensors = {
    sensors = "only",
    mask = {
      pickups = true,
    },
  }
  for _, spot in ipairs(glovesAt) do
    assert(#running.planet.world:overlapSphere(spot, 1, sensors) == 0, "no pair is left to take")
  end
  assert(hiker.staminaMax == Hiker.START_STAMINA + 2, "the gloves give two pips")
  assert(where(running).up, "with the gloves the hiker climbs the gate")
  local planet = running.planet
  local gate = planet.gate
  local helpers = {
    mask = {
      trees = true,
      props = true,
    },
  }
  -- Spheres along the ground from 2 units outside the middle of the cliff
  -- to 2 inside.
  for turn = 0, 119 do
    local angle = turn * math.pi / 60
    for step = -2, 2 do
      local distance = gate.radius + step
      local x = gate.center.x + math.cos(angle) * distance
      local z = gate.center.z + math.sin(angle) * distance
      local center = {
        x = x % planet.size,
        y = Planet.height(planet, x, z) + 0.5,
        z = z % planet.size,
      }
      assert(#planet.world:overlapSphere(center, 0.8, helpers) == 0, "nothing helps a climber up")
    end
  end
end

local function verify()
  local running = game()
  verifyCrossing(running)
  verifyClimb(running)
  verifyRepeats(running.planet)
  verifyRules()
  verifyPaths(running.planet)
  verifySmooth(running.planet)
  verifySeed(running.planet)
end

return {
  beforeFrame = beforeFrame,
  verify = verify,
}
