local scene = require("tuascene3d")

-- These checks place their scenes in front of a camera that looks toward +Z,
-- so +X lies to the left of each view. A new camera looks toward -Z.
local function facingPlusZ(options)
  local view = scene.camera(options)
  view:lookAt({ x = 0, y = 0, z = 0 }, { x = 0, y = 0, z = 1 })
  return view
end

local world = scene.world()
local bridge = world:addBox({ center = { x = 0, y = 3, z = 0 }, size = { x = 8, y = 1, z = 4 } })
local camera = facingPlusZ({ projection = "orthographic", span = 10 })
camera:setViewport(20, 40, 200, 100)
camera:lookAt({ x = 0, y = 8, z = 0 }, { x = 0, y = 0, z = 0 })
local ray = camera:screenRay(120, 90)
local deck = assert(world:raycast(ray, 5))
assert(deck.instance == bridge and deck.normal.y == 1 and deck.point.y == 3.5)
local crate = world:addBox({
  center = { x = deck.point.x, y = deck.point.y + 0.5, z = deck.point.z },
  size = { x = 2, y = 1, z = 1 },
})
assert(world:raycast(ray, 3.5).instance == crate)
assert(world:raycast(ray, 3.49) == nil)
local under = { origin = { x = 0, y = 1, z = -10 }, direction = { x = 0, y = 0, z = 4 } }
assert(world:raycast(under, 30) == nil)
under.origin.y = 4
local side = assert(world:raycast(under, 30))
assert(side.distance == 9.5 and side.normal.z == -1)
under.origin.z = 0
local inside = assert(world:raycast(under, 0))
assert(inside.inside and inside.distance == 0)

local contactWorld = scene.world()
local boxSize = { x = 2, y = 2, z = 2 }
for _, field in ipairs({ "center", "size", "color" }) do
  local invalid = { center = deck.point, size = boxSize }
  invalid[field] = 42
  local ok, message = pcall(contactWorld.addBox, contactWorld, invalid)
  assert(not ok and message:find("addBox." .. field, 1, true))
end
local handle = contactWorld:addBox({ center = { x = 0, y = 0, z = 0 }, size = boxSize })
local origin = { x = -3, y = 0, z = -2 }
for _, scale in ipairs({ 1, 1e-250, 1e250 }) do
  local hit = assert(contactWorld:raycast({
    origin = origin,
    direction = { x = scale, y = 0, z = scale },
  }, 3))
  assert(hit.instance == handle and hit.normal.x == -1)
  assert(math.abs(hit.distance - math.sqrt(8)) < 1e-12)
  assert(math.abs(hit.point.x + 1) < 1e-12 and math.abs(hit.point.z) < 1e-12)
end

local function rejectsRay(input, limit, diagnostic)
  local ok, message = pcall(contactWorld.raycast, contactWorld, input, limit)
  assert(not ok and message:find(diagnostic, 1, true), tostring(message))
end

rejectsRay(nil, 1, "raycast expects a ray")
rejectsRay({ direction = origin }, 1, "raycast.origin")
rejectsRay({ origin = origin, direction = { x = math.huge, y = 0, z = 0 } }, 1, "raycast.direction")
rejectsRay({ origin = origin, direction = { x = 0, y = 0, z = 0 } }, 1, "raycast.direction")
rejectsRay(ray, -1, "raycast.maxDistance")

for _, axis in ipairs({ "x", "y", "z" }) do
  for _, sign in ipairs({ -1, 1 }) do
    local origin = { x = 0, y = 0, z = 0 }
    origin[axis] = sign
    for _, direction in ipairs({
      { x = 1, y = 0, z = 0 },
      { x = -1, y = 0, z = 0 },
      { x = 0, y = 1, z = 0 },
      { x = 0, y = -1, z = 0 },
      { x = 0, y = 0, z = 1 },
      { x = 0, y = 0, z = -1 },
    }) do
      local contact = assert(contactWorld:raycast({ origin = origin, direction = direction }, 0))
      assert(contact.instance == handle and not contact.inside and contact.distance == 0)
      assert(contact.normal[axis] == sign)
    end
  end
end
local corner = assert(contactWorld:raycast({
  origin = { x = -1, y = 1, z = 1 },
  direction = { x = 0, y = -1, z = 0 },
}, 0))
assert(not corner.inside and corner.normal.x == -1 and corner.normal.y == 0)
assert(inside.normal.x == 0 and inside.normal.y == 0 and inside.normal.z == 0)

local wedges = scene.world()
local placement = {
  center = { x = 1, y = 2, z = 4 },
  size = { x = 2, y = 2, z = 1 },
  scale = { x = 2, y = 0.5, z = 1 },
  yaw = math.pi / 2,
}
local wedge = wedges:addRamp(placement)
local function downward(world, z, x)
  return world:raycast({
    origin = { x = x or 1, y = 8, z = z },
    direction = { x = 0, y = -1, z = 0 },
  }, 10)
end
for _, z in ipairs({ 2, 3, 4, 5 }) do
  local hit = assert(downward(wedges, z))
  assert(hit.instance == wedge and math.abs(hit.point.y - (2 + (4 - z) / 4)) < 1e-9)
  assert(math.abs(hit.normal.z - 1 / math.sqrt(17)) < 1e-9)
  assert(math.abs(hit.normal.y - 4 / math.sqrt(17)) < 1e-9)
end
assert(not downward(wedges, 4, 1.6))
local cap = assert(wedges:raycast({
  origin = { x = 1, y = 2, z = 0 },
  direction = { x = 0, y = 0, z = 1 },
}, 2))
assert(cap.distance == 2 and cap.normal.z == -1)
local rotatedBox = scene.world()
rotatedBox:addBox(placement)
assert(downward(rotatedBox, 2.5).point.y == 2.5 and not downward(rotatedBox, 4, 1.6))

-- Roll sends local X to +Y, pitch sends it to +Z, then yaw sends it to +X.
local compound = scene.world()
compound:addBox({
  center = placement.center,
  size = { x = 4, y = 2, z = 1 },
  roll = math.pi / 2,
  pitch = math.pi / 2,
  yaw = math.pi / 2,
})
assert(downward(compound, 4.8, 2.8).point.y == 2.5)
assert(not downward(compound, 5.1))
local tilted = scene.world()
tilted:addBox({ center = placement.center, size = { x = 4, y = 1, z = 2 }, roll = math.pi / 4 })
local tiltHit = assert(downward(tilted, 4))
assert(math.abs(tiltHit.point.y - 2 - math.sqrt(0.5)) < 1e-9)
assert(math.abs(tiltHit.normal.x + math.sqrt(0.5)) < 1e-9)
assert(math.abs(tiltHit.normal.y - math.sqrt(0.5)) < 1e-9)

local oblique = scene.world()
placement.yaw = math.rad(37)
local ramp = oblique:addRamp(placement)
local c, s = math.cos(placement.yaw), math.sin(placement.yaw)
local sloped = assert(downward(oblique, 4 - s, 1 + c))
assert(sloped.instance == ramp and math.abs(sloped.point.y - 2.25) < 1e-9)
assert(math.abs(sloped.normal.x + c / math.sqrt(17)) < 1e-9)
assert(math.abs(sloped.normal.z - s / math.sqrt(17)) < 1e-9)
for _, invalid in ipairs({
  { field = "yaw", value = math.huge, message = ".yaw" },
  { field = "scale", value = { x = 1, y = 0, z = 1 }, message = ".scale" },
  { field = "material", value = { outlineWidth = -1 }, message = "outlineWidth" },
  { field = "material", value = { ditherLevels = 2.5 }, message = "ditherLevels" },
}) do
  local spec = { center = placement.center, size = placement.size }
  spec[invalid.field] = invalid.value
  local ok, message = pcall(oblique.addRamp, oblique, spec)
  assert(not ok and message:find(invalid.message, 1, true))
end

local perspective = facingPlusZ({ projection = "perspective", fovY = math.pi / 2 })
perspective:setViewport(20, 40, 200, 100)
local projected = perspective:project({ x = 4, y = 2, z = 10 })
assert(projected.visible and projected.depth == 10)
-- The default camera looks toward +Z, so +X lies to its left.
assert(math.abs(projected.x - 100) < 1e-9 and math.abs(projected.y - 80) < 1e-9)
local pick = perspective:screenRay(projected.x, projected.y)
assert(pick.origin.x == 0 and pick.origin.z == 0)
assert(math.abs(pick.direction.x / pick.direction.z - 0.4) < 1e-9)
assert(math.abs(pick.direction.y / pick.direction.z - 0.2) < 1e-9)
assert(not perspective:project({ x = 0, y = 0, z = 0.005 }).visible)
assert(perspective:project({ x = 0, y = 0, z = -1 }).x == nil)
assert(not pcall(scene.camera, { projection = "perspective", fovY = math.pi }))

-- A new camera looks toward -Z with +X on its right and +Y up.
local fresh = scene.camera({ projection = "perspective", fovY = math.pi / 2 })
fresh:setViewport(0, 0, 200, 100)
local ahead = fresh:project({ x = 1, y = 1, z = -5 })
assert(ahead.visible and ahead.x > 100 and ahead.y < 50)
-- Seen from the south or from straight above, north (-Z) is at the top and
-- east (+X) on the right, as in a map image.
for _, eye in ipairs({ { x = 0, y = 10, z = 10 }, { x = 0, y = 10, z = 0 } }) do
  fresh:lookAt(eye, { x = 0, y = 0, z = 0 })
  local northEast = fresh:project({ x = 1, y = 0, z = -1 })
  assert(northEast.visible and northEast.x > 100 and northEast.y < 50)
end
local top = camera:project(deck.point)
assert(top.visible and top.x == 120 and top.y == 90 and top.depth == 4.5)

local crossing = scene.world()
crossing:addBox({ center = { x = 0, y = 0, z = 0 }, size = { x = 2, y = 2, z = 2 } })
local lines = 0
local farthest = 0
love = {
  graphics = {
    push = function() end,
    pop = function() end,
    intersectScissor = function() end,
    line = function(ax, ay, bx, by)
      lines = lines + 1
      farthest = math.max(farthest, math.abs(ax - 120), math.abs(bx - 120))
      assert(ay == ay and by == by)
    end,
  },
}
crossing:draw(perspective)
assert(lines == 8 and math.abs(farthest - 5000) < 1e-6)

-- Exercise the same typed integrator used by the interactive beacon.
local falling = require("falling")
world:addBox({ center = { x = 0, y = -0.25, z = 0 }, size = { x = 24, y = 0.5, z = 24 } })
local body = falling.create(2, 4.5, 0)
falling.update(body, world, 0.1)
assert(not body.grounded and math.abs(body.feet.y - 4.44) < 0.000001)
falling.update(body, world, 1)
assert(body.grounded and body.feet.y == 3.5 and body.velocityY == 0)
body.feet.z = 3
falling.update(body, world, 0.1)
assert(not body.grounded and body.feet.y > 3 and body.velocityY < 0)
falling.update(body, world, 1)
assert(body.grounded and body.feet.y == 0)
body.feet.z = 0
falling.update(body, world, 0.1)
assert(body.grounded and body.feet.y == 0, "walking underneath must not select the deck")
local below = falling.create(2, 1.5, 0)
falling.update(below, world, 1)
assert(below.grounded and below.feet.y == 0)
local onCrate = falling.create(0, 8, 0)
falling.update(onCrate, world, 2)
assert(onCrate.grounded and onCrate.feet.y == 4.5, "large steps must land on the nearest top")

-- Drop onto the demo's transformed wedge and continue ticking after first contact.
local slopeWorld = scene.world()
local yaw = math.rad(25)
slopeWorld:addRamp({
  center = { x = -2.3, y = 0.5, z = -1.4 },
  size = { x = 2, y = 1, z = 1 },
  yaw = yaw,
  scale = { x = 1.2, y = 1, z = 1 },
})
for _, hz in ipairs({ 30, 60, 120 }) do
  for i = -11, 11 do
    local x, z = i / 10, 0.4
    local height = 0.5 + x / 2.4
    local marker = falling.create(
      -2.3 + math.cos(yaw) * x + math.sin(yaw) * z,
      height + 2,
      -1.4 - math.sin(yaw) * x + math.cos(yaw) * z
    )
    local landed = false
    for _ = 1, hz * 2 do
      falling.update(marker, slopeWorld, 1 / hz)
      if landed then
        assert(marker.grounded, "beacon lost ramp support after landing")
      end
      landed = marker.grounded
    end
    assert(landed and math.abs(marker.feet.y - height) < 1e-8)
    marker.feet.z = marker.feet.z + 3
    falling.update(marker, slopeWorld, 1 / hz)
    assert(not marker.grounded and marker.feet.y < height, "beacon must fall beyond ramp edge")
  end
end

local bodies = scene.colliders()
local base = { x = -3, y = -1, z = 1 }
local function cast(x, y, z, ex, ey, ez)
  return bodies:castSegment({ x = x, y = y, z = z }, { x = ex, y = ey, z = ez })
end
for i = 1, 32 do
  bodies:setCylinder(i, { x = 10 + i, y = 0, z = 0 }, 1, 1)
end
bodies:setCylinder(8, base, 1, 2)
bodies:setCylinder(2, base, 1, 2)
base.z = 0
assert(cast(-3, 2, 1, -3, 1, 1).fraction == 1)
assert(cast(-3, -2, 1, -3, 0, 1).point.y == -1)
assert(cast(-3, 0, 1, -3, 0, 1).fraction == 0)
assert(cast(-4, 0, -1, -4, 0, 3).fraction == 0.5)
assert(cast(-5, 0, 1, 0, 0, 1).id == 2)
assert(not cast(-3, 2, 1, -3, 2, 1))
bodies:remove(2)
assert(cast(-5, 0, 1, 0, 0, 1).id == 8)
bodies:setCylinder(8, { x = 7, y = 5, z = 6 }, 3, 2)
assert(not cast(-5, 0, 1, 0, 0, 1))
assert(cast(9, 6, 6, 9, 6, 6).id == 8)
assert(cast(10000, 6, 6, -10000, 6, 6).id == 8)

local grid = { originX = 0, originZ = 0, cellsX = 1, cellsZ = 1, spacingX = 4, spacingZ = 2 }
local field = scene.heightfield(grid, { 0, 0, 0, 4 })
do
  local samples = {}
  local generated = scene.heightfield({
    originX = -2,
    originZ = 7,
    spacingX = 3,
    spacingZ = 2,
    cellsX = 2,
    cellsZ = 1,
  }, function(x, z)
    samples[#samples + 1] = { x, z }
    return x + 2 * z
  end)
  assert(#samples == 6)
  for i, coordinates in ipairs(samples) do
    assert(coordinates[1] == -2 + 3 * ((i - 1) % 3))
    assert(coordinates[2] == 7 + 2 * math.floor((i - 1) / 3))
  end
  local generatedWorld = scene.world()
  generatedWorld:addTerrain(generated)
  assert(generated:surface(1, 8) == 17)
  local ray = { origin = { x = 1, y = 20, z = 8 }, direction = { x = 0, y = -1, z = 0 } }
  assert(generatedWorld:raycast(ray, 10).distance == 3)
  assert(#samples == 6)
  assert(not pcall(scene.heightfield, grid, function()
    return math.huge
  end))
end
do
  -- A decoded PGM, three samples wide and two tall, read as a height map.
  local raster = {
    width = 3,
    height = 2,
    maxValue = 10,
    samples = { 0, 5, 10, 2, 4, 6 },
  }
  function raster:get(column, row)
    return self.samples[row * self.width + column + 1]
  end
  local field = scene.heightmap(raster, { low = -1, high = 9, spacing = 2 })
  -- Centered on the origin: columns along +X, rows along +Z, black at low.
  local size = field:grid()
  assert(size.cellsX == 2 and size.cellsZ == 1 and size.spacingX == 2 and size.spacingZ == 2)
  assert(size.originX == -2 and size.originZ == -1)
  size.cellsX = 9
  assert(field:grid().cellsX == 2, "grid returns a copy")
  assert(field:corners(0, 0) == -1)
  assert(field:surface(-2, -1) == -1 and field:surface(2, -1) == 9)
  assert(field:surface(0, -1) == 4 and field:surface(-2, 1) == 1)
  local placed = scene.heightmap(raster, { low = 0, high = 10, originX = 5, originZ = 7 })
  assert(placed:surface(5, 7) == 0 and placed:surface(7, 7) == 10 and placed:surface(5, 8) == 2)

  -- Image data reports the red channel from 0 to 1.
  local image = {}
  function image:getDimensions()
    return 2, 2
  end
  function image:getPixel(column, row)
    return (column + 2 * row) / 3, 0, 0, 1
  end
  local imaged = scene.heightmap(image, { low = 0, high = 3 })
  assert(imaged:surface(-0.5, -0.5) == 0 and imaged:surface(0.5, 0.5) == 3)
  assert(imaged:surface(0.5, -0.5) == 1)

  -- Terraces: shelves every step above base, the rise taking 1 - hardness of it.
  local ramp = { width = 9, height = 2, maxValue = 8 }
  function ramp:get(column)
    return column
  end
  local function heights(terrace)
    local field = scene.heightmap(ramp, { low = 0, high = 8, terrace = terrace })
    local result = {}
    for column = 0, 8 do
      result[column + 1] = field:surface(column - 4, -0.5)
    end
    return result
  end
  local smooth = heights({ step = 4, hardness = 0 })
  for column = 0, 8 do
    assert(smooth[column + 1] == column, "hardness 0 keeps the painted heights")
  end
  local hard = heights({ step = 4, hardness = 1 })
  local shelves = { 0, 0, 4, 4, 4, 4, 8, 8, 8 }
  for i, expected in ipairs(shelves) do
    assert(hard[i] == expected, "hardness 1 snaps to shelves")
  end
  local half = heights({ step = 4, hardness = 0.5 })
  local ramped = { 0, 0, 2, 4, 4, 4, 6, 8, 8 }
  for i, expected in ipairs(ramped) do
    assert(math.abs(half[i] - expected) < 1e-9, "hardness 0.5 rises over half of each step")
  end
  local based = heights({ step = 4, hardness = 1, base = 3 })
  local fromBase = { 0, 1, 2, 3, 3, 7, 7, 7, 7 }
  for i, expected in ipairs(fromBase) do
    assert(based[i] == expected, "heights below base stay as painted")
  end

  -- Between pixels, terraces follow contour lines. The collider samples
  -- them `detail` times per pixel, four by default, so a hardness 1 wall
  -- stands on the halfway line between two shelves.
  local walled = scene.heightmap(ramp, { low = 0, high = 8, terrace = { step = 4, hardness = 1 } })
  local fine = walled:grid()
  assert(fine.cellsX == 32 and fine.cellsZ == 4 and fine.spacingX == 0.25 and fine.originX == -4)
  assert(walled:surface(-2.25, -0.5) == 0, "below the halfway line, the lower shelf")
  assert(walled:surface(-1.75, -0.5) == 4, "above it, the upper shelf")
  local coarse = scene.heightmap(ramp, {
    low = 0,
    high = 8,
    terrace = { step = 4, hardness = 1, detail = 1 },
  })
  assert(coarse:grid().cellsX == 8 and coarse:surface(-2, -0.5) == 4)
  local flat = scene.heightmap(ramp, { low = 0, high = 8, terrace = { step = 4, hardness = 0 } })
  assert(flat:grid().cellsX == 8, "hardness 0 everywhere needs no finer collider")

  -- A hardness map gives each corner its own hardness: here the left half
  -- keeps its painted slope and the right half has vertical walls.
  local halves = { width = 9, height = 2, maxValue = 255 }
  function halves:get(column)
    return column < 4 and 0 or 255
  end
  local mixed = heights({ step = 4, hardness = 1, hardnessMap = halves })
  local split = { 0, 1, 2, 3, 4, 4, 8, 8, 8 }
  for i, expected in ipairs(split) do
    assert(math.abs(mixed[i] - expected) < 1e-9, "a hardness map mixes slopes and walls")
  end
  -- A corner as hard as the terrace's ramps is ramped like them.
  local even = { width = 9, height = 2, maxValue = 2 }
  function even:get()
    return 1
  end
  local mapped = heights({ step = 4, hardness = 0.5, hardnessMap = even })
  for i, expected in ipairs(ramped) do
    assert(math.abs(mapped[i] - expected) < 1e-9, "map hardness equal to the ramps' hardness")
  end

  local function rejects(source, settings, text)
    local ok, message = pcall(scene.heightmap, source, settings)
    assert(not ok and tostring(message):find(text, 1, true), tostring(message))
  end
  rejects(raster, { low = 1, high = 1 }, "high above low")
  rejects(raster, { low = 0, high = 1, spacing = 0 }, "spacing")
  rejects(raster, { low = 0, high = 1, terrace = { step = 0, hardness = 0 } }, "step")
  rejects(raster, { low = 0, high = 1, terrace = { step = 1, hardness = 1.5 } }, "hardness")
  for _, detail in ipairs({ 0, 1.5, 17 }) do
    local terrace = { step = 1, hardness = 1, detail = detail }
    rejects(raster, { low = 0, high = 1, terrace = terrace }, "detail")
  end
  rejects(
    ramp,
    { low = 0, high = 8, terrace = { step = 4, hardness = 1, hardnessMap = raster } },
    "hardnessMap must be 9 x 2 pixels"
  )
  rejects(
    { width = 1, height = 1, maxValue = 1, get = raster.get },
    { low = 0, high = 1 },
    "2 pixels"
  )
  rejects({}, { low = 0, high = 1 }, "image path")
  if not love then
    rejects("maps/height.png", { low = 0, high = 1 }, "love.image")
  end
end
do
  -- Rivers on a heightmap. The valley slopes down toward +X, half a unit
  -- per cell, and rises a quarter unit per cell to either side of z = 0.
  local valley = { width = 13, height = 9, maxValue = 1 }
  function valley:get(column, row)
    return ((12 - column) * 0.5 + math.abs(row - 4) * 0.25) / 7
  end
  local function close(a, b, text)
    assert(math.abs(a - b) < 1e-9, ("%s: %s is not %s"):format(text, tostring(a), tostring(b)))
  end
  local stream = {
    points = {
      { x = -5, z = 0 },
      { x = 5, z = 0 },
    },
    width = 2,
    depth = 0.5,
    bank = 1,
  }
  local field = scene.heightmap(valley, {
    low = 0,
    high = 7,
    rivers = {
      stream = stream,
    },
  })
  local river = field:river("stream")
  assert(river.width == 2 and river.depth == 0.5 and river.bank == 1 and river.mouth == false)
  -- The water runs downhill at the lowest ground across the river: down
  -- the valley's middle. The rounded end at x = 5 holds water too, so the
  -- last stations come down to the ground beyond it.
  local points = river.points
  assert(#points == 41, "a station every quarter cell")
  close(points[1].x, -5, "the river starts at its first point")
  close(points[#points].x, 5, "and ends at its last")
  for k, p in ipairs(points) do
    assert(p.z == 0, "a straight path stays straight")
    if k > 1 then
      assert(p.y <= points[k - 1].y, "the water only runs downhill")
    end
    if p.x <= 3 then
      close(p.y, 0.5 * (6 - p.x), "the water stands at the valley's floor")
    end
  end
  river.points[1].y = 99
  assert(field:river("stream").points[1].y ~= 99, "river returns a copy")

  -- The channel: a rounded bed below the water, banks that ease back up,
  -- and the ground beyond them untouched.
  close(field:surface(0, 0), 2.5, "the bed lies depth below the water in the middle")
  close(field:surface(0, 1), 3, "the bank meets the water at its edge")
  close(field:surface(0, 2), 3.5, "beyond the bank the ground is as painted")
  close(field:surface(0, -4), 4, "far from the river the ground is as painted")
  -- Behind the source the channel ends in a rounded basin.
  close(field:surface(-6, 0), 5.5, "the source's basin")
  local e = math.sqrt(2) - 1
  close(field:surface(-6, 1), 5.5 + 0.75 * e * e * (3 - 2 * e), "the basin's bank eases back up")
  assert(not pcall(field.river, field, "missing"), "a river must exist to be read")

  -- A river into the sea ends where its water comes down to the sea's level.
  local mouthed = scene.heightmap(valley, {
    low = 0,
    high = 7,
    rivers = {
      stream = {
        points = stream.points,
        width = 2,
        depth = 0.5,
        bank = 1,
        outlet = 2,
      },
    },
  })
  local outlet = mouthed:river("stream")
  local last = outlet.points[#outlet.points]
  assert(outlet.mouth == true and last.y == 2, "the river ends at its outlet")
  assert(last.x >= 2 and last.x < 2.25, "where the valley comes down to it")
  close(mouthed:surface(3, 0), 1.5, "carving never raises the ground")
  close(mouthed:surface(4, 0), 1, "the ground past the mouth is as painted")

  -- On terraces, the channel keeps one slope between corners, while walls
  -- stand beside it.
  local terraced = scene.heightmap(valley, {
    low = 0,
    high = 7,
    terrace = {
      step = 1,
      hardness = 1,
    },
    rivers = {
      stream = stream,
    },
  })
  assert(terraced:grid().cellsX == 48, "the walls beside the river keep the fine collider")
  local a, b = terraced:surface(1, 0), terraced:surface(2, 0)
  for step = 1, 3 do
    local x = 1 + step / 4
    close(terraced:surface(x, 0), a + (b - a) * step / 4, "a smooth channel between corners")
  end
  -- Past its banks the terraces stand as before: 3.75 and 3.25 round to
  -- different shelves on either side of a wall.
  local unchanged = scene.heightmap(valley, {
    low = 0,
    high = 7,
    terrace = {
      step = 1,
      hardness = 1,
    },
  })
  assert(terraced:surface(0.25, -3) == 4 and terraced:surface(0.75, -3) == 3, "a wall beside it")
  for step = 0, 48 do
    local x = -6 + step / 4
    assert(terraced:surface(x, -3) == unchanged:surface(x, -3), "the terraces past the banks")
  end
  local terracedRiver = terraced:river("stream")
  for k = 2, #terracedRiver.points do
    assert(terracedRiver.points[k].y <= terracedRiver.points[k - 1].y)
  end

  local function rejects(rivers, text)
    local ok, message = pcall(scene.heightmap, valley, { low = 0, high = 7, rivers = rivers })
    assert(not ok and tostring(message):find(text, 1, true), tostring(message))
  end
  rejects(4, "rivers must be a table")
  rejects({ stream = { points = { { x = 0, z = 0 } }, width = 1 } }, "two points")
  rejects({ stream = { points = { { x = 0, z = 0 }, { x = 0, z = 0 } }, width = 1 } }, "distinct")
  rejects({ stream = { points = stream.points, width = 0 } }, "width")
  rejects({ stream = { points = stream.points, width = 1, depth = 0 } }, "depth")
  rejects({ stream = { points = stream.points, width = 1, bank = -1 } }, "bank")
  rejects({ stream = { points = stream.points, width = 1, outlet = 9 } }, "starts at or below")
  rejects({ stream = { points = { { x = 0 }, { x = 1, z = 0 } }, width = 1 } }, "point 1")

  -- A river surface: a ribbon over the water and its banks, closed at the
  -- source and at an end that does not reach an outlet.
  local previousLove = love
  local sent, releases = {}, 0
  love = {
    math = {
      noise = function()
        return 0.5
      end,
    },
    image = {
      newImageData = function(width, height)
        local data = { width = width, height = height }
        function data:setPixel(_, _, r, g, b, a)
          self.pixel = { r, g, b, a }
        end
        function data:mapPixel() end
        function data:release() end
        return data
      end,
    },
    graphics = {
      newImage = function(data)
        local image = { data = data }
        function image:typeOf(kind)
          return kind == "Image"
        end
        function image:setWrap() end
        function image:setFilter() end
        function image:release()
          releases = releases + 1
        end
        return image
      end,
      newMesh = function(_, rows)
        local mesh = { rows = rows }
        function mesh:setVertexMap(map)
          self.map = map
        end
        function mesh:setTexture(image)
          self.texture = image
        end
        function mesh:release()
          releases = releases + 1
        end
        return mesh
      end,
    },
  }
  local water = scene.riverSurface(river, { speed = 2, color = { 0.1, 0.2, 0.3 } })
  local captured
  local frame = {
    mesh = function(_, asset)
      captured = asset
    end,
    _shore = function(_, surface)
      assert(surface == water)
    end,
  }
  water:_draw(frame, 0.5)
  local rows = captured.buffer.rows
  assert(#rows == 2 * #points + 20, "two vertices a station and two half discs")
  assert(#captured.buffer.map == 6 * (#points - 1) + 2 * 3 * 8)
  -- The first station's banks, two units to either side, with the distance
  -- across and along the river as texture coordinates.
  local left, right = rows[1], rows[2]
  assert(left[1] == -5 and left[3] == 2 and left[4] == 2 and left[5] == 0)
  assert(right[1] == -5 and right[3] == -2 and right[4] == -2 and right[5] == 0)
  close(left[2], points[1].y, "the ribbon stands at the water")
  local tip = rows[2 * #points + 6]
  close(tip[1], -7, "the source's half disc reaches back behind it")
  close(tip[5], -2, "its texture coordinates continue back")
  local color = captured.buffer.texture.data.pixel
  assert(color[1] == 0.1 and color[3] == 0.3, "the water's deep color")

  close(water:level(0, 0), 3, "the water's height in the river")
  close(water:level(0, 0.9), 3, "within its width")
  assert(water:level(0, 1.5) == nil, "and nothing beyond it")

  -- Waves run down the river at its speed through the shore pass.
  water:update(0.5)
  local target = {
    send = function(_, name, ...)
      sent[name] = { ... }
    end,
  }
  water:_bindShore(target)
  assert(sent.flowCoordinates[1] == true, "the waves follow the river")
  close(sent.waveFlow[1][3], 0.5 * 2 * 0.075, "the crests scroll at the river's speed")
  assert(sent.shoreFoam[1][3] == 0.5, "the daylight passed to the frame lights the foam")
  for i = 1, 5 do
    assert(sent.swellLiftPhase[i][1] == 0, "a river has no swells")
  end
  water:release()
  water:release()
  assert(releases == 2, "release frees the ribbon and its color once")
  assert(not pcall(water.level, water, 0, 0), "a released river is gone")

  for _, case in ipairs({
    { {}, "expects a river" },
    { river, "speed", { speed = -1 } },
    { river, "foam", { foam = 0 } },
    { river, "river color", { color = { 2, 0, 0 } } },
    { river, "settings table", 4 },
  }) do
    local ok, message = pcall(scene.riverSurface, case[1], case[3])
    assert(not ok and tostring(message):find(case[2], 1, true), tostring(message))
  end
  love = previousLove
end
do
  -- Stand-ins record the palette texels and mesh rows a ground mesh uploads.
  local previousLove = love
  local released = {}
  love = {
    image = {
      newImageData = function(width, height)
        local data = { width = width, height = height, texels = {} }
        function data:setPixel(x, y, r, g, b, a)
          self.texels[y * width + x] = { r, g, b, a }
        end
        function data:release() end
        return data
      end,
    },
    graphics = {
      newImage = function(data)
        local image = { data = data }
        function image:setFilter(min, mag)
          self.filter = { min, mag }
        end
        function image:setWrap() end
        function image:release()
          released[#released + 1] = self
        end
        return image
      end,
      newMesh = function(_, rows)
        local mesh = { rows = rows }
        function mesh:setTexture(image)
          self.texture = image
        end
        function mesh:release() end
        return mesh
      end,
    },
  }
  -- Each facet's color comes from the palette texel its UVs sample.
  local function facetColors(asset)
    local rows, data = asset.buffer.rows, asset.buffer.texture.data
    local colors = {}
    for first = 1, #rows, 3 do
      local u, v = rows[first][4], rows[first][5]
      local texel =
        data.texels[math.floor(v * data.height) * data.width + math.floor(u * data.width)]
      colors[#colors + 1] = texel
      for corner = first + 1, first + 2 do
        local row = rows[corner]
        assert(row[4] == u and row[5] == v, "a facet has one color")
        assert(row[6] == rows[first][6] and row[8] == rows[first][8], "a facet has one normal")
        assert(row[7] > 0, "ground normals point up")
      end
    end
    return colors
  end
  local function same(color, expected)
    for i = 1, 3 do
      if math.abs(color[i] - expected[i]) > 0.5 / 255 then
        return false
      end
    end
    return true
  end
  local SAND, GRASS, ROCK, SNOW =
    { 0.9, 0.8, 0.6 }, { 0.4, 0.7, 0.3 }, { 0.5, 0.5, 0.5 }, { 1, 1, 1 }
  local bands = {
    { top = 1, color = SAND },
    { top = 4, color = GRASS, cliff = ROCK },
    { color = SNOW },
  }

  -- Three cells in a row. Facets follow the collision diagonal, cell by
  -- cell: the first half holds the cell's low-X, low-Z corner.
  local strip = scene.heightfield({
    originX = 0,
    originZ = 0,
    spacingX = 1,
    spacingZ = 1,
    cellsX = 3,
    cellsZ = 1,
  }, { 0, 0, 0, 5, 0, 0, 2, 5 })
  local asset = scene.groundMesh(strip, { bands = bands })
  local colors = facetColors(asset)
  assert(#colors == 6 and #asset.buffer.rows == 18)
  assert(same(colors[1], SAND) and same(colors[2], SAND) and same(colors[3], SAND))
  assert(same(colors[4], SAND), "a sand facet keeps its color however steep")
  assert(same(colors[5], ROCK), "a steep facet in a band with a cliff color")
  assert(same(colors[6], SNOW), "a facet centered at a band's top belongs to the next band")
  local first = asset.buffer.rows[1]
  assert(first[1] == 0 and first[2] == 0 and first[3] == 0)
  -- The mesh keeps the middle of its box and half its size.
  assert(asset.center.x == 1.5 and asset.center.y == 2.5 and asset.center.z == 0.5)
  assert(asset.extent.x == 1.5 and asset.extent.y == 2.5 and asset.extent.z == 0.5)
  local used = 0
  for _ in pairs(asset.buffer.texture.data.texels) do
    used = used + 1
  end
  assert(used == 3, "one texel per color used")
  local gentle = scene.groundMesh(strip, { bands = bands, cliffAngle = 1.5 })
  assert(same(facetColors(gentle)[5], GRASS), "cliffAngle sets how steep a cliff is")

  -- Paint covers gentle facets and leaves cliffs alone. The image stretches
  -- over the whole map, and transparent pixels leave the bands in charge.
  local TRAIL = { 0.8, 0.6, 0.4 }
  local paint = {}
  function paint:getDimensions()
    return 3, 1
  end
  function paint:getPixel(column)
    if column == 1 then
      return 0, 0, 0, 0
    end
    return TRAIL[1], TRAIL[2], TRAIL[3], 1
  end
  local painted =
    facetColors(scene.groundMesh(strip, { bands = bands, paint = paint, paintEdges = "facet" }))
  assert(same(painted[1], TRAIL) and same(painted[2], TRAIL))
  assert(same(painted[3], SAND) and same(painted[4], SAND), "transparent paint")
  assert(same(painted[5], ROCK), "paint leaves cliffs alone")
  assert(same(painted[6], TRAIL), "paint covers bands without a cliff color")

  -- Each palette texel's alpha keeps its facet's material code, as 255
  -- minus the code: the facet's texture tile, counted from 1, plus 64 where
  -- pixel paint may draw.
  local function facetCodes(asset)
    local rows, data = asset.buffer.rows, asset.buffer.texture.data
    local codes = {}
    for first = 1, #rows, 3 do
      local u, v = rows[first][4], rows[first][5]
      local texel =
        data.texels[math.floor(v * data.height) * data.width + math.floor(u * data.width)]
      codes[#codes + 1] = 255 - math.floor(texel[4] * 255 + 0.5)
    end
    return codes
  end
  assert(asset.ground == nil, "plain colors need no ground images")
  for _, code in ipairs(facetCodes(asset)) do
    assert(code == 0, "plain colors keep an opaque palette")
  end

  -- By pixel, the default, the facets keep their colors and the daylight
  -- shader draws the paint over every facet but the cliff.
  local layered = scene.groundMesh(strip, { bands = bands, paint = paint })
  local under = facetColors(layered)
  assert(same(under[1], SAND) and same(under[6], SNOW), "pixel paint leaves the facets alone")
  local codes = facetCodes(layered)
  for index, code in ipairs(codes) do
    assert(code == (index == 5 and 0 or 64), "paint may draw on facet " .. index)
  end
  assert(layered.ground.paint.data == paint and layered.ground.tiles == nil)
  local area = layered.ground.paintArea
  assert(area[1] == 0 and area[2] == 0 and area[3] == 1 / 3 and area[4] == 1)

  -- Textures shade the bands' colors. They pack side by side into one strip
  -- in the order the bands name them, once each.
  local function texture(width, height, shade)
    local image = {}
    function image:getDimensions()
      return width, height
    end
    function image:getPixel()
      return shade, shade, shade, 1
    end
    return image
  end
  local SANDY, STONY = texture(2, 1, 0.9), texture(2, 1, 0.7)
  local textured = scene.groundMesh(strip, {
    bands = {
      { top = 1, color = SAND, texture = SANDY },
      { top = 4, color = GRASS, cliff = ROCK, texture = SANDY, cliffTexture = STONY },
      { color = SNOW },
    },
    texelsPerUnit = 4,
    paint = paint,
  })
  codes = facetCodes(textured)
  for index, expected in ipairs({ 65, 65, 65, 65, 2, 64 }) do
    assert(codes[index] == expected, "facet " .. index .. " has code " .. codes[index])
  end
  local ground = textured.ground
  local tiles = ground.tiles.data
  assert(tiles.width == 4 and tiles.height == 1, "two tiles side by side")
  assert(tiles.texels[1][1] == 0.9 and tiles.texels[2][1] == 0.7)
  assert(ground.tiling[1] == 2 and ground.tiling[2] == 2 and ground.tiling[3] == 4)
  local images = { textured.palette, ground.tiles, ground.paint }
  textured:release()
  for index, image in ipairs(images) do
    assert(released[#released - #images + index] == image, "releasing the ground releases it all")
  end
  assert(textured.ground == nil and textured.buffer == nil)

  -- A terraced field draws its shelves along contour lines from the painted
  -- heights, with a wall on each halfway line that faces downhill.
  local ramp = { width = 9, height = 2, maxValue = 8 }
  function ramp:get(column)
    return column
  end
  local stepped = scene.heightmap(ramp, { low = 0, high = 8, terrace = { step = 4, hardness = 1 } })
  local terraced = scene.groundMesh(stepped, { bands = { { color = GRASS, cliff = ROCK } } })
  local walls, wallHeights = 0, {}
  for first = 1, #terraced.buffer.rows, 3 do
    local row = terraced.buffer.rows[first]
    if row[7] == 0 then
      walls = walls + 1
      assert(row[6] == -1 and row[8] == 0, "walls face downhill")
      for corner = first, first + 2 do
        local r = terraced.buffer.rows[corner]
        wallHeights[("%g:%g"):format(r[1], r[2])] = true
      end
    else
      assert(row[7] == 1, "with hardness 1 every shelf is flat")
    end
  end
  assert(walls == 4, "two walls of two triangles, not " .. walls)
  for _, key in ipairs({ "-2:0", "-2:4", "2:4", "2:8" }) do
    assert(wallHeights[key], "a wall from shelf to shelf at " .. key)
  end

  -- A speckle recolors about its share of a band, the same facets each time,
  -- with no row or column left a single color.
  local MEADOW = { 0.3, 0.6, 0.3 }
  local field = scene.heightfield({
    originX = 0,
    originZ = 0,
    spacingX = 1,
    spacingZ = 1,
    cellsX = 40,
    cellsZ = 40,
  }, function()
    return 2
  end)
  local speckled = {
    bands = {
      { top = 4, color = GRASS, speckle = { color = MEADOW, share = 0.35 } },
      { color = SNOW },
    },
  }
  local once = facetColors(scene.groundMesh(field, speckled))
  local again = facetColors(scene.groundMesh(field, speckled))
  local count, rowsMixed, columnsMixed = 0, 0, 0
  local byRow, byColumn = {}, {}
  for index, color in ipairs(once) do
    assert(same(color, again[index]), "speckle repeats exactly")
    local cell = math.floor((index - 1) / 2)
    local row, column = math.floor(cell / 40), cell % 40
    if same(color, MEADOW) then
      count = count + 1
      byRow[row] = (byRow[row] or 0) + 1
      byColumn[column] = (byColumn[column] or 0) + 1
    end
  end
  assert(math.abs(count / #once - 0.35) < 0.04, "speckle share " .. count / #once)
  for line = 0, 39 do
    local inRow, inColumn = byRow[line] or 0, byColumn[line] or 0
    rowsMixed = rowsMixed + ((inRow > 0 and inRow < 80) and 1 or 0)
    columnsMixed = columnsMixed + ((inColumn > 0 and inColumn < 80) and 1 or 0)
  end
  assert(rowsMixed == 40 and columnsMixed == 40, "speckle mixes every row and column")

  -- A patch covers about its share of a band's gentle ground in blobs, the
  -- same facets each time. A second patch covers its share of what the
  -- first leaves. A patch keeps the band's texture unless it names its own.
  local DRY, FLOWERS = { 0.8, 0.7, 0.4 }, { 0.9, 0.5, 0.7 }
  local wide = scene.heightfield({
    originX = -60,
    originZ = -60,
    spacingX = 1,
    spacingZ = 1,
    cellsX = 120,
    cellsZ = 120,
  }, function()
    return 2
  end)
  local patched = {
    bands = {
      {
        color = GRASS,
        texture = SANDY,
        patches = {
          { color = DRY, share = 0.3, size = 6 },
          { color = FLOWERS, share = 0.3, size = 3, texture = STONY },
        },
      },
    },
  }
  local patchedAsset = scene.groundMesh(wide, patched)
  local patchColors = facetColors(patchedAsset)
  local patchAgain = facetColors(scene.groundMesh(wide, patched))
  local patchCodes = facetCodes(patchedAsset)
  local function kind(color)
    if same(color, DRY) then
      return "dry"
    elseif same(color, FLOWERS) then
      return "flowers"
    end
    assert(same(color, GRASS), "a facet is grass or in a patch")
    return "grass"
  end
  local dry, flowers, alike = 0, 0, 0
  for index, color in ipairs(patchColors) do
    assert(same(color, patchAgain[index]), "patches repeat exactly")
    local name = kind(color)
    if name == "dry" then
      dry = dry + 1
    elseif name == "flowers" then
      flowers = flowers + 1
    end
    local expected = name == "flowers" and 2 or 1
    assert(patchCodes[index] == expected, "a patch facet has code " .. patchCodes[index])
    -- The same half of the next cell along X.
    local column = math.floor((index - 1) / 2) % 120
    if column < 119 and kind(patchColors[index + 2]) == name then
      alike = alike + 1
    end
  end
  local total = #patchColors
  assert(math.abs(dry / total - 0.3) < 0.05, "dry share " .. dry / total)
  assert(math.abs(flowers / total - 0.21) < 0.05, "flower share " .. flowers / total)
  -- Facets scattered in these shares would match their neighbor about two
  -- times in five; blobs match it far more often.
  local pairsAlong = total - 240
  assert(alike / pairsAlong > 0.7, "patches form blobs: " .. alike / pairsAlong)

  -- Patches leave cliffs alone, a share of 1 covers the rest, and a share
  -- of 0 covers nothing.
  local everywhere = { { color = DRY, share = 1, size = 2 } }
  local covered = facetColors(scene.groundMesh(strip, {
    bands = {
      { top = 1, color = SAND, patches = everywhere },
      { top = 4, color = GRASS, cliff = ROCK, patches = everywhere },
      { color = SNOW, patches = { { color = DRY, share = 0, size = 2 } } },
    },
  }))
  for index, color in ipairs(covered) do
    local expected = index == 5 and ROCK or index == 6 and SNOW or DRY
    assert(same(color, expected), "facet " .. index .. " under patches")
  end
  -- A patch speckles with its own speckle, not its band's.
  local speckledPatch = {
    {
      color = DRY,
      share = 1,
      size = 2,
      speckle = {
        color = FLOWERS,
        share = 1,
      },
    },
  }
  covered = facetColors(scene.groundMesh(strip, {
    bands = {
      { top = 1, color = SAND, speckle = { color = SNOW, share = 1 }, patches = speckledPatch },
      { top = 4, color = GRASS, cliff = ROCK, patches = speckledPatch },
      { color = SNOW },
    },
  }))
  for index, color in ipairs(covered) do
    local expected = index == 5 and ROCK or index == 6 and SNOW or FLOWERS
    assert(same(color, expected), "facet " .. index .. " under speckled patches")
  end

  -- A region builds the cells whose centers lie in it. Chunks that tile a
  -- field hold exactly the whole mesh's facets, colors and codes, with the
  -- speckle, patches, wobble and terraces of the whole.
  -- Each facet's corners, moved by dx and dz, its color and its code.
  local function facetKeys(asset, into, dx, dz)
    local keys, rows, codes = into or {}, asset.buffer.rows, facetCodes(asset)
    for index, color in ipairs(facetColors(asset)) do
      local first = (index - 1) * 3 + 1
      local parts = {}
      for corner = first, first + 2 do
        local r = rows[corner]
        parts[#parts + 1] = ("%.6f,%.6f,%.6f"):format(r[1] + (dx or 0), r[2], r[3] + (dz or 0))
      end
      parts[#parts + 1] = ("%.4f,%.4f,%.4f:%d"):format(color[1], color[2], color[3], codes[index])
      local key = table.concat(parts, ";")
      keys[key] = (keys[key] or 0) + 1
    end
    return keys
  end
  local function sameFacets(field, style, cuts)
    local whole, pieces = facetKeys(scene.groundMesh(field, style)), {}
    for i = 1, #cuts - 1 do
      for j = 1, #cuts - 1 do
        local region = {
          minX = cuts[i],
          maxX = cuts[i + 1],
          minZ = cuts[j],
          maxZ = cuts[j + 1],
        }
        facetKeys(scene.groundMesh(field, style, region), pieces)
      end
    end
    for key, count in pairs(whole) do
      assert(pieces[key] == count, "a chunk lost or doubled a facet: " .. key)
    end
    for key in pairs(pieces) do
      assert(whole[key], "a chunk made a facet the whole has not: " .. key)
    end
  end
  patched.wobble = {
    height = 1,
    size = 5,
  }
  sameFacets(wide, patched, { -60, -17, 0, 60 })
  patched.wobble = nil
  local hills = { width = 25, height = 25, maxValue = 100 }
  function hills:get(column, row)
    return math.floor(50 + 45 * math.sin(column / 4) * math.cos(row / 5))
  end
  local terracedHills = scene.heightmap(hills, {
    low = 0,
    high = 12,
    terrace = {
      step = 2,
      hardness = 0.6,
    },
  })
  sameFacets(terracedHills, {
    bands = {
      { top = 5, color = GRASS, cliff = ROCK, speckle = { color = MEADOW, share = 0.3 } },
      { color = SNOW, cliff = ROCK },
    },
    wobble = {
      height = 1,
      size = 4,
    },
  }, { -12, -3, 4.5, 12 })
  -- A cell belongs to the region its center lies in.
  local column = scene.groundMesh(wide, patched, {
    minX = -60,
    maxX = 0.4,
    minZ = -60,
    maxZ = -59,
  })
  assert(#column.buffer.rows == 60 * 2 * 3, "60 cells along X, one along Z")
  local corner = scene.groundMesh(wide, patched, {
    minX = 0,
    maxX = 60,
    minZ = 0,
    maxZ = 60,
  })
  assert(corner.center.x == 30 and corner.center.y == 2 and corner.center.z == 30)
  assert(corner.extent.x == 30 and corner.extent.y == 0 and corner.extent.z == 30)
  local outside, message = pcall(scene.groundMesh, wide, patched, {
    minX = 100,
    maxX = 120,
    minZ = 0,
    maxZ = 10,
  })
  assert(not outside and message:find("covers no cells"), message)
  outside, message = pcall(scene.groundMesh, wide, patched, { minX = 0 })
  assert(not outside and message:find("finite minX"), message)

  -- On a map that wraps every 24 units, with heights that repeat and a
  -- margin of 4 units past each edge, the margin past an edge looks like the
  -- ground inside the other edge: the same facets, colors and codes, moved
  -- by the wrap, with wobble, patches and speckle. Without the wrap it does
  -- not.
  local looped = { width = 33, height = 33, maxValue = 100 }
  function looped:get(column, row)
    local x, z = (column - 4) % 24, (row - 4) % 24
    return math.floor(50 + 45 * math.sin(math.pi * x / 12) * math.cos(math.pi * z / 12))
  end
  local wrapping = scene.heightmap(looped, {
    low = 0,
    high = 12,
    originX = -4,
    originZ = -4,
    terrace = {
      step = 2,
      hardness = 0.6,
    },
  })
  local looks = {
    bands = {
      {
        top = 5,
        color = GRASS,
        cliff = ROCK,
        speckle = { color = MEADOW, share = 0.3 },
        patches = { { color = DRY, share = 0.4, size = 7 } },
      },
      { color = SNOW, cliff = ROCK },
    },
    wobble = {
      height = 1,
      size = 5,
    },
    wrap = {
      x = 24,
      z = 24,
    },
  }
  local function repeats(dx, dz)
    -- The margin past the edge, and the same width inside the other edge.
    local beyond = {
      minX = dx > 0 and 24 or 0,
      maxX = dx > 0 and 28 or 24,
      minZ = dz > 0 and 24 or 0,
      maxZ = dz > 0 and 28 or 24,
    }
    local within = {
      minX = 0,
      maxX = dx > 0 and 4 or 24,
      minZ = 0,
      maxZ = dz > 0 and 4 or 24,
    }
    local past = facetKeys(scene.groundMesh(wrapping, looks, beyond), nil, -dx, -dz)
    local inside = facetKeys(scene.groundMesh(wrapping, looks, within))
    for key, count in pairs(inside) do
      if past[key] ~= count then
        return false
      end
    end
    for key in pairs(past) do
      if not inside[key] then
        return false
      end
    end
    return true
  end
  assert(repeats(24, 0), "the margin past the east edge repeats the west side")
  assert(repeats(0, 24), "the margin past the south edge repeats the north side")
  looks.wrap = nil
  assert(not repeats(24, 0), "without a wrap the noise does not repeat")
  looks.wrap = { x = 24.5 }
  outside, message = pcall(scene.groundMesh, wrapping, looks)
  assert(not outside and message:find("whole number of the field's cells"), message)
  looks.wrap = {}
  outside, message = pcall(scene.groundMesh, wrapping, looks)
  assert(not outside and message:find("needs an x or a z"), message)

  -- Wobble moves band edges off the contour lines by up to its height. On a
  -- slope rising 0.1 a unit along X, sand ends at x = 0 without it, and
  -- within ten units of 0 with a height of 1.
  local slope = scene.heightfield({
    originX = -80,
    originZ = -20,
    spacingX = 1,
    spacingZ = 1,
    cellsX = 160,
    cellsZ = 40,
  }, function(x)
    return x / 10
  end)
  local function reach(wobble)
    local wobbled = scene.groundMesh(slope, {
      bands = { { top = 0, color = SAND }, { color = GRASS } },
      wobble = wobble,
    })
    local rows = wobbled.buffer.rows
    local sandMost, grassLeast = -math.huge, math.huge
    for index, color in ipairs(facetColors(wobbled)) do
      local first = (index - 1) * 3 + 1
      local x = (rows[first][1] + rows[first + 1][1] + rows[first + 2][1]) / 3
      if same(color, SAND) then
        sandMost = math.max(sandMost, x)
      else
        grassLeast = math.min(grassLeast, x)
      end
    end
    return sandMost, grassLeast
  end
  local sandMost, grassLeast = reach(nil)
  assert(sandMost < 0 and grassLeast > 0, "without wobble the edge is a contour")
  local stillSand, stillGrass = reach({ height = 0, size = 2 })
  assert(stillSand == sandMost and stillGrass == grassLeast, "a height of 0 moves nothing")
  sandMost, grassLeast = reach({ height = 1, size = 2 })
  assert(sandMost > 3 and sandMost < 10, "sand reaches up to x = " .. sandMost)
  assert(grassLeast < -3 and grassLeast > -10, "grass reaches down to x = " .. grassLeast)

  -- Materials draw over every facet that is not a cliff, so those facets
  -- take the paintable code even without paint, and material textures join
  -- the strip after the bands'.
  local materialMap = {}
  function materialMap:getDimensions()
    return 3, 1
  end
  function materialMap:getPixel()
    return 1, 0, 0, 1
  end
  local PATH, PLAZA, EDGE = { 0.8, 0.7, 0.5 }, { 0.7, 0.7, 0.8 }, { 0.6, 0.5, 0.4 }
  local materialStyle = {
    bands = {
      { top = 1, color = SAND, texture = SANDY },
      { top = 4, color = GRASS, cliff = ROCK, texture = SANDY },
      { color = SNOW },
    },
    materials = {
      { color = PATH, rim = EDGE, texture = STONY },
      { color = PLAZA },
    },
    materialMap = materialMap,
  }
  local withMaterials = scene.groundMesh(strip, materialStyle)
  codes = facetCodes(withMaterials)
  for index, expected in ipairs({ 65, 65, 65, 65, 0, 64 }) do
    assert(codes[index] == expected, "facet " .. index .. " has code " .. codes[index])
  end
  local materialGround = withMaterials.ground
  assert(materialGround.materialMap.data == materialMap, "the map is drawn as given")
  assert(materialGround.paint == nil and materialGround.paintArea[3] == 1 / 3)
  local first = materialGround.materialColors[1]
  assert(first[1] == PATH[1] and first[4] == 2, "the path takes the second tile")
  assert(materialGround.materialColors[2][4] == 0, "the plaza has no texture")
  assert(materialGround.materialColors[3][1] == PATH[1], "unused slots repeat the first")
  local rim = materialGround.materialRims[1]
  -- A little over one texel of eight to a unit, over map pixels a unit wide.
  assert(rim[1] == EDGE[1] and rim[4] == 1.25 / 8, "the rim is about a texel wide")
  assert(materialGround.materialRims[2][4] == 0, "the plaza has no rim")
  assert(materialGround.edge[1] == 1 / 64, "edge noise changes over two map pixels")
  local noise = materialGround.noise
  assert(noise.data.width == 32 and noise.data.height == 32)
  local mapImage = materialGround.materialMap
  withMaterials:release()
  local releasedMap, releasedNoise = false, false
  for _, image in ipairs(released) do
    releasedMap = releasedMap or image == mapImage
    releasedNoise = releasedNoise or image == noise
  end
  assert(releasedMap and not releasedNoise, "grounds share the edge noise")
  local again = scene.groundMesh(strip, materialStyle)
  assert(again.ground.noise == noise, "a second ground reuses the noise")
  again:release()

  -- Releasing the mesh releases the palette it made.
  local palette = asset.palette
  asset:release()
  assert(released[#released] == palette and asset.palette == nil and asset.buffer == nil)

  local function rejects(target, style, text)
    local ok, message = pcall(scene.groundMesh, target, style)
    assert(not ok and tostring(message):find(text, 1, true), tostring(message))
  end
  rejects({}, { bands = bands }, "Scene3D heightfield")
  rejects(strip, { bands = {} }, "at least one band")
  rejects(strip, { bands = { { color = SAND }, { color = SNOW } } }, "bands[1] needs a top")
  rejects(
    strip,
    { bands = { { top = 2, color = SAND }, { top = 1, color = SNOW } } },
    "bands[2].top"
  )
  rejects(strip, { bands = { { color = { 2, 0, 0 } } } }, "bands[1].color")
  rejects(strip, { bands = { { color = SAND, cliff = 1 } } }, "bands[1].cliff")
  rejects(strip, { bands = { { color = SAND, speckle = { color = SNOW, share = 2 } } } }, "share")
  rejects(strip, { bands = bands, cliffAngle = 0 }, "cliffAngle")
  rejects(strip, { bands = bands, paint = 7 }, "paint")
  rejects(strip, { bands = bands, paintEdges = "round" }, "paintEdges")
  rejects(strip, { bands = bands, texelsPerUnit = 0 }, "texelsPerUnit")
  rejects(strip, { bands = { { color = SAND, texture = 7 } } }, "bands[1].texture")
  rejects(strip, { bands = bands, wobble = 1 }, "wobble needs a height and a size")
  rejects(strip, { bands = bands, wobble = { height = -1, size = 1 } }, "wobble.height")
  rejects(strip, { bands = bands, wobble = { height = 1, size = 0 } }, "wobble.size")
  rejects(strip, { bands = { { color = SAND, patches = 1 } } }, "bands[1].patches must be a list")
  local function patch(fields)
    local entry = { color = SNOW, share = 0.5, size = 1 }
    for key, value in pairs(fields) do
      entry[key] = value
    end
    return { bands = { { color = SAND, patches = { entry } } } }
  end
  rejects(strip, patch({ color = 1 }), "bands[1].patches[1].color")
  rejects(strip, patch({ share = 2 }), "bands[1].patches[1].share must be from 0 to 1")
  rejects(strip, patch({ size = 0 }), "bands[1].patches[1].size must be a positive number")
  rejects(strip, patch({ texture = 7 }), "bands[1].patches[1].texture")
  rejects(strip, { bands = bands, materialMap = materialMap }, "materials must list one to three")
  local function materialsOf(list, map)
    return { bands = bands, materials = list, materialMap = map }
  end
  rejects(strip, materialsOf({ { color = SAND } }, nil), "materialMap expects an image")
  rejects(strip, materialsOf({ { color = SAND } }, 7), "materialMap expects an image")
  local four = { { color = SAND }, { color = SAND }, { color = SAND }, { color = SAND } }
  rejects(strip, materialsOf(four, materialMap), "materials must list one to three")
  rejects(strip, materialsOf({ { color = 1 } }, materialMap), "materials[1].color")
  rejects(strip, materialsOf({ { color = SAND, rim = 1 } }, materialMap), "materials[1].rim")
  local badTexture = materialsOf({ { color = SAND, texture = 7 } }, materialMap)
  rejects(strip, badTexture, "materials[1].texture")
  rejects(
    strip,
    patch({ speckle = { color = SNOW, share = 2 } }),
    "bands[1].patches[1].speckle.share must be from 0 to 1"
  )
  local mixed = {
    color = GRASS,
    cliff = ROCK,
    texture = SANDY,
    cliffTexture = texture(4, 4, 1),
  }
  rejects(
    strip,
    { bands = { mixed } },
    "bands[1].cliffTexture is 4 x 4 pixels; every ground texture must be 2 x 1"
  )

  -- A light ramp steps from a lifted shade up to white, its steps closer
  -- together toward the light, and keeps them flat with nearest filtering.
  local function close(a, b)
    return math.abs(a - b) < 1e-9
  end
  local ramp = scene.lightRamp()
  local steps = ramp.data.texels
  assert(ramp.data.width == 4 and ramp.data.height == 1, "a light ramp has four steps")
  assert(ramp.filter[1] == "nearest" and ramp.filter[2] == "nearest", "the steps stay flat")
  assert(
    close(steps[0][1], 0.74) and close(steps[0][2], 0.7) and close(steps[0][3], 0.9),
    "the default shade is a lifted lavender"
  )
  assert(steps[3][1] == 1 and steps[3][2] == 1 and steps[3][3] == 1, "the top step is white")
  -- The second step is 1 - (2 / 3)^2 = 5 / 9 of the way to the light.
  assert(close(steps[1][1], 0.74 + 0.26 * 5 / 9), "the second step eases toward the light")
  assert(
    steps[2][1] - steps[1][1] < steps[1][1] - steps[0][1],
    "the steps come closer together toward the light"
  )
  local custom = scene.lightRamp({
    steps = 2,
    shade = { 0.5, 0.4, 0.3 },
    light = { 0.9, 0.8, 0.7 },
  })
  steps = custom.data.texels
  assert(custom.data.width == 2, "two steps")
  assert(close(steps[0][2], 0.4) and close(steps[1][3], 0.7), "a ramp takes its own colors")
  for _, case in ipairs({
    { 4, "settings table" },
    { { steps = 1 }, "whole number from 2 to 64" },
    { { steps = 2.5 }, "whole number from 2 to 64" },
    { { steps = 65 }, "whole number from 2 to 64" },
    { { shade = { 0.5, 2, 0.5 } }, "lightRamp shade needs RGB" },
    { { light = "white" }, "lightRamp light needs RGB" },
  }) do
    local ok, message = pcall(scene.lightRamp, case[1])
    assert(not ok and message:find(case[2], 1, true), tostring(message))
  end
  love = previousLove
end
local ground = scene.world()
local handle = ground:addTerrain(field)
local function terrainHit(x, y, z, dx, dy, dz, limit)
  return ground:raycast(
    { origin = { x = x, y = y, z = z }, direction = { x = dx, y = dy, z = dz } },
    limit
  )
end
assert(not terrainHit(3, 8, 1.5, 0, -10, 0, 5))
local hit = assert(terrainHit(3, 8, 1.5, 0, -10, 0, 6))
assert(hit.instance == handle and hit.distance == 6 and hit.normal.y > 0 and not hit.inside)
assert(terrainHit(3, 1, 1.5, 0, 1, 0, 0).inside)
assert(terrainHit(-2, -1, 1, 1, 0, 0, 2).normal.x == -1)
assert(not pcall(scene.heightfield, grid, { 1, 2, 3 }))
assert(not pcall(scene.heightfield, grid, { 1, 2, 3, 0 / 0 }))
assert(not pcall(field.corners, field, 1, 0))

local blockers = scene.world()
local blocker = blockers:addBox({
  center = { x = 0, y = 1, z = 0 },
  size = { x = 4, y = 2, z = 0.25 },
  yaw = math.pi / 2,
})
local function sweep(x, y, z, dx, dy, dz)
  return blockers:sweepCapsule({
    feet = { x = x, y = y, z = z },
    radius = 0.5,
    height = 2,
  }, { x = dx, y = dy, z = dz })
end
for _, sign in ipairs({ -1, 1 }) do
  local contact = assert(sweep(8 * sign, 0, 0, -16 * sign, 0, 0))
  assert(contact.instance == blocker and contact.normal.x == sign)
  assert(contact.fraction == (8 - 0.625) / 16 and contact.penetration == 0)
end
assert(not sweep(0.625, 0, 0, 0, 0, 1))
assert(not sweep(0.625, 0, 0, 1, 0, 0))
assert(sweep(0.625, 0, 0, -1, 0, 0).fraction == 0)
assert(sweep(0, 0, 0, 0, 0, 0).penetration == 0.625)
assert(not sweep(0, 2, 0, 0, 0, 0))

local path = { feet = { x = -8, y = 0, z = 0 }, radius = 0.5, height = 2 }
local across = { x = 16, y = 0, z = 0 }
local sight = { origin = { x = -8, y = 1, z = 0 }, direction = across }
local backdrop =
  blockers:addPlane({ center = { x = -4, y = 1, z = 0 }, width = 4, depth = 4, roll = math.pi / 2 })
local filter = { ignore = backdrop }
assert(blockers:raycast(sight, 16).instance == backdrop)
assert(blockers:raycast(sight, 16, filter).instance == blocker)
assert(blockers:sweepCapsule(path, across, filter).instance == blocker)
assert(not pcall(blockers.sweepCapsule, blockers, path, across))
local otherWorld = scene.world()
assert(not pcall(otherWorld.raycast, otherWorld, sight, 16, filter))
blockers:remove(backdrop)
assert(not pcall(blockers.sweepCapsule, blockers, path, across, filter))
assert(not blockers:sweepCapsule(path, across, { ignore = blocker }))

local center = { x = 0, y = 1, z = 0 }
local ballHit = blockers:sweepSphere({ x = -8, y = 1, z = 0 }, 0.5, across)
assert(ballHit.instance == blocker and ballHit.fraction == (8 - 0.625) / 16)
assert(ballHit.normal.x == -1)
assert(#blockers:overlapSphere({ x = 0.625, y = 1, z = 0 }, 0.5) == 0)
assert(not blockers:overlapCapsule(path))
assert(
  blockers:overlapCapsule({ feet = { x = 0, y = 0, z = 0 }, height = 2, radius = 0.5 }).instance
    == blocker
)
local tilted =
  blockers:addBox({ center = center, size = { x = 1, y = 1, z = 1 }, roll = math.pi / 4 })
local contacts = blockers:overlapSphere(center, 0.5)
assert(#contacts == 2 and contacts[1].instance == blocker and contacts[2].instance == tilted)
assert(contacts[2].penetration == 1)
local diagonal = math.sqrt(0.5)
local rotatedHit = blockers:sweepSphere({ x = 2 * diagonal, y = 1 + 2 * diagonal, z = 0 }, 0.25, {
  x = -2 * diagonal,
  y = -2 * diagonal,
  z = 0,
}, { ignore = blocker })
assert(rotatedHit.instance == tilted and math.abs(rotatedHit.fraction - 0.625) < 1e-10)
assert(math.abs(rotatedHit.normal.x - diagonal) < 1e-10)
assert(math.abs(rotatedHit.normal.y - diagonal) < 1e-10)
local onlyTilted = blockers:overlapSphere(center, 0.5, { ignore = blocker })
assert(#onlyTilted == 1 and onlyTilted[1].instance == tilted)
assert(not pcall(blockers.sweepSphere, blockers, center, -1, across))

do
  local space = scene.world()
  local owner = {}
  local direction = { x = 10, y = 0, z = 0 }
  local start = { x = 0, y = 1, z = 0 }
  local aim = { origin = start, direction = direction }
  local function place(x, layer, identity)
    return space:addBox({
      center = { x = x, y = 1, z = 0 },
      size = { x = 1, y = 2, z = 1 },
      layer = layer,
      owner = identity,
    })
  end
  local first = place(2, "actors", owner)
  place(4, "actors", owner)
  local other = place(6, "actors", {})
  local wall = place(8)
  local floor = space:addTerrain(field, nil, { layer = "ground", owner = 42 })
  local actorMask = { mask = { actors = true, ground = false } }
  first:setTransform({ yaw = math.pi / 4 })
  local hit = space:raycast(aim, 10, actorMask)
  assert(hit.instance == first and hit.layer == "actors" and hit.owner == owner)
  local filtered = { mask = actorMask.mask, ignoreOwner = owner }
  assert(space:sweepSphere(start, 0.25, direction, filtered).instance == other)
  assert(space:sweepCapsule(path, across, filtered).instance == other)
  filtered.ignore = other
  assert(not space:raycast(aim, 10, filtered))
  assert(#space:overlapSphere(start, 10, filtered) == 0)
  local overlaps = space:overlapSphere(start, 10, actorMask)
  assert(#overlaps == 3 and overlaps[2].owner == owner)
  assert(overlaps[3].instance == other and overlaps[3].layer == "actors")
  local wallHit = space:raycast(aim, 10, { mask = { default = true } })
  assert(wallHit.instance == wall and wallHit.layer == "default" and wallHit.owner == nil)
  local downRay = { origin = { x = 0, y = 8, z = 0 }, direction = { x = 0, y = -1, z = 0 } }
  local groundHit = space:raycast(downRay, 20, { mask = { ground = true } })
  assert(groundHit and groundHit.instance == floor and groundHit.owner == 42)
  assert(not space:raycast(aim, 10, { mask = {} }))
  assert(not pcall(space.raycast, space, aim, 10, { mask = { "actors" } }))
  assert(not pcall(place, 9, ""))
end

do
  local space = scene.world()
  local center = { x = 0, y = 1, z = 0 }
  space:addTerrain(field, nil, { collision = false })
  space:addPlane({ center = center, width = 2, depth = 2, collision = false })
  local hidden = space:addBox({ center = center, size = { x = 2, y = 2, z = 2 }, visible = false })
  assert(space:overlapSphere(center, 0.5)[1].instance == hidden)
  assert(space:overlapCapsule({ feet = center, radius = 0.5, height = 2 }).instance == hidden)
  space:remove(hidden)
  assert(#space:overlapSphere(center, 0.5) == 0)
  assert(not pcall(space.addTerrain, space, field, nil, { visible = 1 }))
  assert(not pcall(space.addTerrain, space, field, nil, { collision = "false" }))
end

do
  local space = scene.world()
  local center = { x = 0, y = 1, z = 0 }
  local size = { x = 2, y = 2, z = 2 }
  local pickup = space:addBox({
    center = center,
    size = size,
    sensor = true,
    visible = false,
    layer = "pickup",
    owner = 7,
  })
  local only = { sensors = "only", mask = { pickup = true } }
  pickup:setTransform({ yaw = math.pi / 2 })
  assert(not space:sweepCapsule(path, across))
  assert(not space:overlapCapsule({ feet = center, height = 2, radius = 0.5 }))
  assert(not space:raycast(sight, 16))
  assert(space:sweepSphere(center, 0.5, across, only).sensor)
  local hit = space:raycast(sight, 16, only)
  assert(hit.instance == pickup and hit.sensor and hit.owner == 7)
  space:addBox({ center = center, size = size, sensor = true, collision = false })
  space:addBox({ center = center, size = size })
  assert(#space:overlapSphere(center, 1, only) == 1)
  local both = space:overlapSphere(center, 1, { sensors = "include" })
  assert(#both == 2 and both[1].sensor and not both[2].sensor)
  assert(#space:overlapSphere(center, 1, { sensors = "exclude" }) == 1)
  only.ignoreOwner = 7
  assert(#space:overlapSphere(center, 1, only) == 0)
  assert(not pcall(space.overlapSphere, space, center, 1, { sensors = true }))
end

do
  local space = scene.world()
  local center = { x = 0, y = 0, z = 0 }
  local wedge = space:addRamp({ center = center, size = { x = 4, y = 2, z = 2 } })
  local down = { x = 0, y = -10, z = 0 }
  local r = 0.5
  local function near(a, b)
    assert(math.abs(a - b) < 1e-8, tostring(a) .. " differs from " .. tostring(b))
  end
  local contact = space:sweepSphere({ x = 0, y = 5, z = 0 }, r, down)
  near(contact.fraction, (5 - r * math.sqrt(1.25)) / 10)
  near(contact.normal.x, -1 / math.sqrt(5))
  near(contact.normal.y, 2 / math.sqrt(5))
  local capsule = { feet = { x = 0, y = 4.5, z = 0 }, radius = r, height = 2 }
  near(space:sweepCapsule(capsule, down).fraction, contact.fraction)
  capsule.feet.y = -5
  near(space:sweepCapsule(capsule, { x = 0, y = 10, z = 0 }).fraction, 0.2)
  local embedded = space:overlapSphere({ x = 0, y = -0.9, z = 0 }, r)[1]
  near(embedded.penetration, 0.6)
  near(embedded.normal.y, -1)
  local corner = space:sweepSphere({ x = 2.3, y = 5, z = 1.24 }, r, down)
  local cornerY = math.sqrt(r * r - 0.3 ^ 2 - 0.24 ^ 2)
  near(corner.fraction, (4 - cornerY) / 10)
  near(corner.normal.x, 0.3 / r)
  near(corner.normal.z, 0.24 / r)
  assert(not space:sweepSphere({ x = 2.5, y = 5, z = 0 }, r, down))
  assert(not space:sweepSphere({ x = 2.4, y = 5, z = 1.4 }, r, down))
  wedge:setTransform({ yaw = math.pi / 2, scale = { x = 2, y = 2, z = 1 } })
  local turned = space:sweepSphere({ x = 0, y = 5, z = 0 }, r, down)
  near(turned.fraction, contact.fraction)
  near(turned.normal.z, -contact.normal.x)
  wedge:setTransform({ roll = math.pi / 2, yaw = 0 })
  local sideways = space:sweepSphere({ x = -5, y = 0, z = 0 }, r, { x = 10, y = 0, z = 0 })
  near(sideways.fraction, contact.fraction)
  near(sideways.normal.x, -contact.normal.y)
  assert(not pcall(space.sweepCapsule, space, capsule, down))
end

do
  local function near(a, b)
    assert(math.abs(a - b) < 1e-8, tostring(a) .. " differs from " .. tostring(b))
  end
  local world = scene.world()
  local level = scene.heightfield(grid, { 0, 0, 0, 0 })
  local floor = world:addTerrain(level, nil, { layer = "terrain" })
  local down = { x = 0, y = -100, z = 0 }
  local radius = 0.5
  local top = world:sweepSphere({ x = 2, y = 10, z = 1 }, radius, down)
  assert(top.instance == floor and top.normal.y == 1)
  near(top.fraction, 0.095)
  local body = { feet = { x = 2, y = 9.5, z = 1 }, radius = radius, height = 3 }
  near(world:sweepCapsule(body, down).fraction, top.fraction)
  body.feet.y = 0
  assert(not world:overlapCapsule(body))
  assert(not world:sweepCapsule(body, { x = 1, y = 0, z = 0 }))
  assert(not world:sweepSphere({ x = -0.5, y = 10, z = 1 }, radius, down))
  local edge = world:sweepSphere({ x = -0.3, y = 10, z = 1 }, radius, down)
  near(edge.fraction, 0.096)
  near(edge.normal.x, -0.6)
  near(edge.normal.y, 0.8)
  local side = world:sweepSphere({ x = -2, y = -100, z = 1 }, radius, { x = 5, y = 0, z = 0 })
  near(side.fraction, 0.3)
  near(side.normal.x, -1)
  local embedded = world:overlapSphere({ x = 0.1, y = -5, z = 1 }, radius)[1]
  near(embedded.penetration, 0.6)
  near(embedded.normal.x, -1)
  assert(not world:sweepCapsule(body, down, { ignore = floor }))
  world:remove(floor)
  world:addTerrain(field)
  local length = math.sqrt(6)
  local slope = world:sweepSphere({ x = 3, y = 8, z = 1.5 }, 0.1, down)
  near(slope.fraction, (8 - 2 - 0.1 * length) / 100)
  near(slope.normal.x, -1 / length)
  near(slope.normal.y, 1 / length)
  near(slope.normal.z, -2 / length)
  local valley = scene.world()
  local valleyGrid =
    { originX = -2, originZ = -2, cellsX = 2, cellsZ = 1, spacingX = 2, spacingZ = 4 }
  valley:addTerrain(scene.heightfield(valleyGrid, { 2, 0, 2, 2, 0, 2 }))
  local stuck = { x = 0, y = 0.1, z = 0 }
  local escape = valley:overlapSphere(stuck, radius)[1]
  near(escape.normal.y, 1)
  near(escape.penetration, radius * math.sqrt(2) - stuck.y)
  stuck.y = stuck.y + escape.penetration
  assert(#valley:overlapSphere(stuck, radius) == 0)
end

do
  local space = scene.world()
  local spec = { center = { x = 0, y = 0, z = 0 }, width = 4, depth = 2 }
  local floor = space:addPlane(spec)
  local down, up = { x = 0, y = -4, z = 0 }, { x = 0, y = 4, z = 0 }
  local above, below = { x = 0, y = 2, z = 0 }, { x = 0, y = -2, z = 0 }
  assert(space:sweepSphere(above, 0.5, down).fraction == 0.375)
  assert(space:sweepSphere(below, 0.5, up).normal.y == -1)
  local edge = space:sweepSphere({ x = 2.3, y = 2, z = 0 }, 0.5, down)
  assert(math.abs(edge.fraction - 0.4) < 1e-8)
  assert(not space:sweepSphere({ x = 2.6, y = 2, z = 0 }, 0.5, down))
  local fast = { x = 0, y = -10000000, z = 0 }
  local grazing = { x = 2.499, y = 5000000, z = 0 }
  assert(space:sweepSphere(grazing, 0.5, fast).fraction < 0.5)
  grazing.x = 2.5
  assert(not space:sweepSphere(grazing, 0.5, fast))
  space:remove(floor)
  spec.collisionSide = "front"
  local platform = space:addPlane(spec)
  assert(not space:sweepSphere(below, 0.5, up))
  assert(not space:raycast({ origin = below, direction = up }, 4))
  assert(space:raycast({ origin = above, direction = down }, 4).instance == platform)
  local body = { feet = { x = 0, y = -0.7, z = 0 }, radius = 0.5, height = 2 }
  assert(not space:sweepCapsule(body, up))
  body.feet.y = -0.3
  assert(not space:sweepCapsule(body, up))
  assert(space:overlapCapsule(body).normal.y == 1)
  body.feet.y = 1
  assert(space:sweepCapsule(body, down).fraction == 0.25)
  platform:setTransform({ roll = math.pi / 2 })
  local left = { x = -2, y = 0, z = 0 }
  local right = { x = 4, y = 0, z = 0 }
  assert(space:sweepSphere(left, 0.5, right).normal.x < -0.999)
  assert(not space:sweepSphere(right, 0.5, left))
  space:remove(platform)
  spec.collisionSide = "back"
  space:addPlane(spec)
  assert(not space:sweepSphere(above, 0.5, down))
  assert(space:sweepSphere(below, 0.5, up).normal.y == -1)
end

do
  local space = scene.world()
  local wall = space:addBox({ center = { x = 2, y = 1, z = 0 }, size = { x = 1, y = 4, z = 20 } })
  local body = { feet = { x = 0, y = 0, z = 0 }, height = 2, radius = 0.5 }
  local delta = { x = 2, y = 0, z = 3 }
  local result = space:moveCapsule(body, delta)
  assert(not result.exhausted and #result.contacts == 1 and result.contacts[1].instance == wall)
  assert(result.feet.x == 1 and result.feet.z == 3 and result.displacement.x == 1)
  assert(body.feet.x == 0 and body.feet.z == 0 and delta.x == 2 and delta.z == 3)
  assert(space:moveCapsule(body, delta, { ignore = wall }).feet.x == 2)
  space:addBox({ center = { x = 0, y = 1, z = 3 }, size = { x = 20, y = 4, z = 1 } })
  local corner = space:moveCapsule(body, delta)
  assert(not corner.exhausted and #corner.contacts == 2)
  assert(corner.feet.x == 1 and corner.feet.z == 2)
  body.feet.x = 1.25
  local still = { x = 0, y = 0, z = 0 }
  assert(space:moveCapsule(body, still).displacement.x == -0.25)
  space:addBox({ center = { x = 0.1, y = 1, z = 0 }, size = { x = 1, y = 4, z = 20 } })
  local trapped = space:moveCapsule(body, still)
  assert(trapped.exhausted and #trapped.contacts == 6)
end

do
  local space = scene.world()
  local field = scene.heightfield({
    originX = -8,
    originZ = -4,
    spacingX = 4,
    spacingZ = 4,
    cellsX = 4,
    cellsZ = 2,
  }, function()
    return 0
  end)
  local ground = space:addTerrain(field)
  local ramp = space:addRamp({ center = { x = 0, y = 1, z = 0 }, size = { x = 4, y = 2, z = 3 } })
  local deck =
    space:addBox({ center = { x = 3, y = 1.8, z = 0 }, size = { x = 2, y = 0.4, z = 3 } })
  for _, hz in ipairs({ 30, 60, 120 }) do
    local body = { feet = { x = -3, y = 0, z = 0 }, radius = 0.35, height = 1.5 }
    local delta = { x = 2.5 / hz, y = -0.6 / hz, z = 0 }
    local visited = {}
    for tick = 1, 4 * hz do
      local result = space:moveCapsule(body, delta)
      assert(not result.exhausted)
      body.feet = result.feet
      for _, contact in ipairs(result.contacts) do
        visited[contact.instance] = true
      end
      if body.feet.x >= 3.3 then
        break
      end
    end
    assert(visited[ground] and visited[ramp] and visited[deck])
    assert(body.feet.x >= 3.3 and math.abs(body.feet.y - 2) < 1e-8)
  end
end

do
  local space = scene.world()
  local body = { feet = { x = 0, y = 0, z = 0 }, radius = 0.5, height = 1 }
  space:addBox({ center = { x = 0, y = -1, z = 0 }, size = { x = 4, y = 2, z = 4 } })
  local deck = space:addBox({ center = { x = 0, y = 2, z = 0 }, size = { x = 2, y = 1, z = 2 } })
  assert(space:canResizeCapsule(body, 1.5))
  assert(not space:canResizeCapsule(body, 1.51))
  assert(space:canResizeCapsule(body, 3, { ignore = deck }))
  assert(body.height == 1 and body.feet.y == 0)
  body.height = 2
  assert(space:canResizeCapsule(body, 1))
  assert(not pcall(space.canResizeCapsule, space, body, 0.9))
  assert(not pcall(space.canResizeCapsule, space, body, math.huge))
  space:remove(deck)
  local platform = { center = { x = 0, y = 2.5, z = 0 }, width = 4, depth = 4 }
  platform.collisionSide = "front"
  space:addPlane(platform)
  assert(space:canResizeCapsule(body, 3))
  platform.collisionSide = "back"
  space:addPlane(platform)
  assert(not space:canResizeCapsule(body, 3))
end

do
  local space = scene.world()
  local ground =
    space:addBox({ center = { x = 0, y = -1, z = 0 }, size = { x = 20, y = 2, z = 8 } })
  local ramp = space:addRamp({ center = { x = 0, y = 1, z = 0 }, size = { x = 4, y = 2, z = 3 } })
  local body = { feet = { x = 0, y = 2, z = 0 }, height = 1, radius = 0.5 }
  local hit = assert(space:supportCapsule(body, 3))
  assert(hit.instance == ramp and hit.normal.y > 0)
  assert(math.abs(hit.point.y - (1 + hit.point.x / 2)) < 1e-8)
  assert(math.abs(hit.gap - (1.5 - 0.5 * math.sqrt(1.25))) < 1e-8)
  assert(not space:supportCapsule(body, 3, 0.1))
  assert(space:supportCapsule(body, 2, 0, { ignore = ramp }).instance == ground)
  for i = -12, 12 do
    body.feet.x, body.feet.y = i / 10, 3
    body.feet.y = body.feet.y - assert(space:supportCapsule(body, 3)).gap
    assert(space:supportCapsule(body, 0).gap == 0)
    body.feet.y = body.feet.y + 1e-8
    assert(not space:supportCapsule(body, 0))
  end
  body.feet.x, body.feet.y = 4, 2
  assert(not space:supportCapsule(body, 1.99))
  assert(space:supportCapsule(body, 2).gap == 2)
  body.feet.y = 0
  assert(space:supportCapsule(body, 0).gap == 0)
  body.feet.y = -0.1
  assert(not space:supportCapsule(body, 2))
  assert(not pcall(space.supportCapsule, space, body, -1))
  assert(not pcall(space.supportCapsule, space, body, 0, math.huge))
end

do
  local space = scene.world()
  local deck = space:addBox({ center = { x = 0, y = -1, z = 0 }, size = { x = 4, y = 2, z = 4 } })
  local body = { feet = { x = 1.9, y = 0, z = 0 }, radius = 0.5, height = 2 }
  local follow = { maxDrop = 0.25 }
  local delta = { x = 0.3, y = 0, z = 0 }
  local move = space:moveCapsule(body, delta, nil, follow)
  assert(move.support.instance == deck and move.feet.y < 0 and move.feet.y > -0.25)
  assert(move.displacement.y == -move.support.gap and body.feet.y == 0)
  assert(not space:moveCapsule(body, delta, { ignore = deck }, follow).support)
  assert(space:moveCapsule(body, delta).feet.y == 0)
  delta.y = 0.1
  assert(not space:moveCapsule(body, delta, nil, follow).support)
  delta.x, delta.y = 1, 0
  assert(not space:moveCapsule(body, delta, nil, follow).support)
  assert(not pcall(space.moveCapsule, space, body, delta, nil, { maxDrop = -1 }))
end

do
  local space = scene.world()
  space:addBox({ center = { x = 0, y = -1, z = 0 }, size = { x = 10, y = 2, z = 4 } })
  local tread =
    space:addBox({ center = { x = 1, y = 0.15, z = 0 }, size = { x = 2, y = 0.3, z = 3 } })
  local body = { feet = { x = -0.5, y = 0, z = 0 }, height = 1, radius = 0.2 }
  local delta = { x = 1, y = 0, z = 0 }
  local settings = { maxDrop = 0.1, stepHeight = 0.35 }
  local step = space:moveCapsule(body, delta, nil, settings)
  assert(step.stepped and step.support.instance == tread and #step.contacts == 0)
  assert(step.feet.x == 0.5 and math.abs(step.displacement.y - 0.3) < 1e-8)
  assert(not space:moveCapsule(body, delta).stepped)
  settings.stepHeight = 0.25
  assert(not space:moveCapsule(body, delta, nil, settings).stepped)
  settings.stepHeight = 0.35
  body.feet.y = 0.01
  assert(not space:moveCapsule(body, delta, nil, settings).stepped)
  body.feet.y = 0
  local ceiling =
    space:addBox({ center = { x = 0, y = 1.4, z = 0 }, size = { x = 4, y = 0.4, z = 2 } })
  local blocked = space:moveCapsule(body, delta, nil, settings)
  assert(not blocked.stepped and blocked.feet.x < 0 and #blocked.contacts > 0)
  assert(space:moveCapsule(body, delta, { ignore = ceiling }, settings).stepped)
  settings.stepHeight = -0.1
  assert(not pcall(space.moveCapsule, space, body, delta, nil, settings))
end

do
  local stairs = scene.world()
  stairs:addBox({ center = { x = 0, y = -1, z = 0 }, size = { x = 10, y = 2, z = 4 } })
  for i = 1, 3 do
    stairs:addBox({
      center = { x = i - 0.5, y = i * 0.15, z = 0 },
      size = { x = 1, y = i * 0.3, z = 3 },
    })
  end
  local settings = { stepHeight = 0.35, maxDrop = 0.1 }
  for _, hz in ipairs({ 30, 60, 120 }) do
    local body = { feet = { x = -0.5, y = 0, z = 0 }, radius = 0.2, height = 1 }
    local delta = { x = 2 / hz, y = 0, z = 0 }
    for tick = 1, 1.5 * hz do
      local move = stairs:moveCapsule(body, delta, nil, settings)
      assert(move.support and not move.exhausted)
      body.feet = move.feet
      if move.stepped then
        local paused = stairs:moveCapsule(body, { x = 0, y = 0, z = 0 }, nil, settings)
        assert(paused.support and math.abs(paused.displacement.y) < 1e-8)
      end
    end
    assert(math.abs(body.feet.x - 2.5) < 1e-8 and math.abs(body.feet.y - 0.9) < 1e-8)
  end
end

do
  local space = scene.world()
  local ground =
    space:addBox({ center = { x = 0, y = -1, z = 0 }, size = { x = 10, y = 2, z = 10 } })
  local spec =
    { feet = { x = 0, y = 0, z = 0 }, radius = 0.5, height = 2, owner = "duck", layer = "actors" }
  local actor = space:addCharacter(spec)
  local actors = { mask = { actors = true } }
  local ray = { origin = { x = -2, y = 1, z = 0 }, direction = { x = 1, y = 0, z = 0 } }
  local hit = assert(space:raycast(ray, 1.5, actors))
  assert(hit.instance == actor and hit.owner == "duck" and hit.layer == "actors")
  assert(hit.distance == 1.5 and hit.normal.x == -1)
  ray.origin.z = 0.5
  assert(space:raycast(ray, 2, actors).normal.z == 1)
  ray.origin.z = 0.51
  assert(not space:raycast(ray, 5, actors))
  ray.origin = { x = 0, y = 3, z = 0 }
  ray.direction = { x = 0, y = -1, z = 0 }
  assert(space:raycast(ray, 1, actors).normal.y == 1)
  ray.origin.y = 1.7
  assert(space:raycast(ray, 0, actors).inside)
  local above = { x = 0.3, y = 3, z = 0 }
  local sphere = space:sweepSphere(above, 0.25, { x = 0, y = -3, z = 0 }, actors)
  local gap = 1.5 - math.sqrt(0.75 ^ 2 - 0.3 ^ 2)
  assert(sphere.instance == actor and math.abs(3 * sphere.fraction - gap) < 1e-8)
  assert(actor:support(0).instance == ground)
  assert(not actor:support(0, { ignore = ground }))
  spec.feet.x = 10
  local pose = actor:shape()
  pose.feet.x = 9
  assert(actor:shape().feet.x == 0)
  spec.feet = { x = 2, y = 0, z = 0 }
  local other = space:addCharacter(spec)
  local delta = { x = 4, y = 0, z = 0 }
  local move = actor:move(delta, true)
  assert(
    move.feet.x == 1 and move.contacts[1].instance == other and move.support.instance == ground
  )
  move.feet.x = 80
  assert(actor:shape().feet.x == 1)
  assert(#space:overlapSphere({ x = 0, y = 1, z = 0 }, 0.1, actors) == 0)
  assert(space:overlapSphere({ x = 1, y = 1, z = 0 }, 0.1, actors)[1].instance == actor)
  assert(actor:move(delta, false, { ignore = other }).feet.x == 5)
  assert(actor:tryHeight(1))
  local roof =
    space:addBox({ center = { x = 5, y = 1.6, z = 0 }, size = { x = 2, y = 0.2, z = 2 } })
  assert(not actor:tryHeight(2) and actor:shape().height == 1)
  assert(actor:tryHeight(2, { ignore = roof }) and actor:shape().height == 2)
  ray.origin = { x = 5, y = 3, z = 0 }
  assert(space:raycast(ray, 1, actors).instance == actor)
  -- place teleports past solids, standing on the ground, but refuses a spot
  -- that overlaps one.
  local feetY = actor:shape().feet.y
  assert(not actor:place({ x = 2, y = feetY, z = 0 }), "place refuses an overlap")
  assert(actor:shape().feet.x == 5, "a refused place leaves the capsule")
  assert(actor:place({ x = -3, y = feetY, z = 0 }), "place passes other solids")
  assert(actor:shape().feet.x == -3 and actor:support(0).instance == ground)
  ray.origin = { x = -3, y = 3, z = 0 }
  assert(space:raycast(ray, 1, actors).instance == actor, "queries find the placed capsule")
  assert(not actor:place({ x = 5, y = feetY, z = 0 }), "the roof blocks the tall capsule")
  assert(actor:place({ x = 5, y = feetY, z = 0 }, { ignore = roof }))
  assert(not pcall(actor.place, actor, { x = 0 / 0, y = 0, z = 0 }), "place needs a finite point")
  ray.origin = { x = 5, y = 3, z = 0 }
  space:remove(actor)
  assert(not space:raycast(ray, 2, actors))
  assert(not pcall(actor.move, actor, delta))
  spec.sensor = true
  local sensor = space:addCharacter(spec)
  space:remove(other)
  assert(#space:overlapSphere(spec.feet, 0.1) == 1)
  assert(space:overlapSphere(spec.feet, 0.1, { sensors = "only" })[1].instance == sensor)
  space:release()
  assert(not pcall(sensor.tryHeight, sensor, 2))
end

do
  local index = scene.colliders()
  local base = { x = 0, y = 0, z = 0 }
  local start = { x = 0.45, y = 1.95, z = -2 }
  local finish = { x = 0.45, y = 1.95, z = 2 }
  index:setCylinder(1, base, 0.5, 2)
  assert(index:castSegment(start, finish).id == 1)
  index:setCapsule(1, base, 0.5, 2)
  assert(not index:castSegment(start, finish))
  index:setCylinder(2, base, 0.5, 2)
  assert(index:castSegment(start, finish).id == 2)
  start.y, finish.y = 1, 1
  assert(index:castSegment(start, finish).id == 1)
  assert(not pcall(index.setCapsule, index, 1, base, 2, 1))
  assert(index:castSegment(base, base).fraction == 0)
end

for _, options in ipairs({
  { projection = "orthographic", span = 8 },
  { projection = "perspective", fovY = 1 },
}) do
  local view = facingPlusZ(options)
  view:setViewport(10, 20, 800, 600)
  view:lookAt({ x = 0, y = 0, z = 0 }, { x = 0, y = 0, z = 1 })
  view:setProjectionOffset(30, -50)
  local projected = view:project({ x = 0, y = 0, z = 3 })
  assert(projected.x == 440 and projected.y == 270 and projected.visible)
  local ray = view:screenRay(projected.x, projected.y)
  assert(ray.origin.x == 0 and ray.origin.y == 0 and ray.direction.z == 1)
  assert(not pcall(view.setProjectionOffset, view, 0, math.huge))
end

do
  local index = scene.colliders()
  local start = { x = -5, y = 2.3, z = 0 }
  local finish = { x = 5, y = 2.3, z = 0 }
  index:setCylinder(1, { x = 0, y = 0, z = 0 }, 1, 2)
  local rim = assert(index:castSphere(start, finish, 0.5))
  assert(math.abs(rim.point.x + 1.4) < 1e-8 and rim.id == 1)
  start.z, finish.z = 1.45, 1.45
  assert(not index:castSphere(start, finish, 0.5))
  start.x, start.z = 0, 0
  assert(index:castSphere(start, start, 0.5).fraction == 0)
  index:setCapsule(1, { x = 0, y = 0, z = 0 }, 1, 2)
  start.x, finish.x, finish.z = -5, 5, 0
  local cap = assert(index:castSphere(start, finish, 0.5))
  assert(math.abs(cap.point.x + math.sqrt(1.5 ^ 2 - 1.3 ^ 2)) < 1e-8)
  assert(not pcall(index.castSphere, index, start, finish, 0))
end

local planes = scene.world()
local panel = planes:addPlane({
  center = { x = 0, y = 1, z = 5 },
  width = 2,
  depth = 4,
  scale = { x = 2, y = 1, z = 1 },
  pitch = math.pi / 2,
  material = { outlineWidth = 0.02, ditherLevels = 4 },
})
local function panelHit(x, y, z, dx, dz)
  return planes:raycast(
    { origin = { x = x, y = y, z = z }, direction = { x = dx, y = 0, z = dz } },
    4
  )
end
assert(panelHit(2, 3, 1, 0, 1).instance == panel)
assert(panelHit(2, 3, 1, 0, 1).normal.z == -1)
assert(panelHit(0, 1, 9, 0, -1).normal.z == 1)
assert(not panelHit(2.001, 3, 1, 0, 1))
assert(panelHit(-4, 1, 5, 1, 0).distance == 2)
assert(not panelHit(0, 1, 5, 1, 0).inside)

local lens = facingPlusZ({ projection = "perspective", fovY = math.rad(55) })
lens:setViewport(0, 0, 100, 100)
local target = { x = 1, y = 0, z = 2 }
local before = lens:project(target)
lens:setFovY(math.rad(75))
local after = lens:project(target)
-- The target lies left of center, and a wider view draws it closer to the middle.
assert(after.x > before.x and after.x < 50)
local sight = lens:screenRay(after.x, after.y).direction
assert(math.abs(sight.x / sight.z - 0.5) < 1e-8)
assert(not pcall(lens.setFovY, lens, math.pi))

-- A curve lowers where points are drawn by the square of their distance on
-- X/Z from the point the camera looks at. Rays stay flat.
local round = facingPlusZ({ projection = "perspective", fovY = math.rad(55) })
round:setViewport(0, 0, 100, 100)
local ahead = { x = 0, y = 0, z = 10 }
local straightRay = round:screenRay(50, 20).direction
-- The camera looks at z = 1, so a point at z = 10 drops 9^2 / (2 * 50).
local lowered = round:project({ x = 0, y = -0.81, z = 10 })
local focusSpot = round:project({ x = 0, y = 0, z = 1 })
-- At z = 20 the top of the view is 10.4 high; the curve drops it 3.61.
local overhead = { x = 0, y = 11, z = 20 }
assert(not round:sphereVisible(overhead, 0.2))
round:setCurvature({ radius = 50 })
local dropped = round:project(ahead)
assert(math.abs(dropped.x - lowered.x) < 1e-9 and math.abs(dropped.y - lowered.y) < 1e-9)
assert(math.abs(round:project({ x = 0, y = 0, z = 1 }).y - focusSpot.y) < 1e-9)
assert(round:sphereVisible(overhead, 0.2))
local curvedRay = round:screenRay(50, 20).direction
assert(curvedRay.y == straightRay.y and curvedRay.z == straightRay.z)
round:setCurvature({ radius = 50, center = { x = 0, y = 5, z = 10 } })
assert(math.abs(round:project(ahead).y - round:project({ x = 0, y = 0, z = 10 }).y) < 1e-9)
local level = round:project({ x = 0, y = 0, z = 10 })
round:setCurvature(nil)
assert(round:project(ahead).y == level.y)
assert(not round:sphereVisible(overhead, 0.2))
for _, settings in ipairs({
  { radius = 0 },
  { radius = -1 },
  { radius = math.huge },
  { radius = 0 / 0 },
  { radius = 5, center = { x = 0 } },
  "flat",
}) do
  assert(not pcall(round.setCurvature, round, settings))
end

local lifetime = scene.world()
local authored = { center = { x = 0, y = 0, z = 0 }, size = { x = 4, y = 2, z = 1 } }
local moving = lifetime:addBox(authored)
local second = lifetime:addBox(authored)
local function downAt(x, z)
  return lifetime:raycast({
    origin = { x = x, y = 10, z = z },
    direction = { x = 0, y = -1, z = 0 },
  }, 30)
end
assert(downAt(1, 0).instance == moving)
authored.size.x = 100
local destination = { x = 5, y = 2, z = 0 }
moving:setTransform({ center = destination, yaw = math.pi / 2, scale = { x = 2, y = 1, z = 1 } })
destination.x = 100
assert(downAt(5, 3).instance == moving and downAt(5, 3).point.y == 3)
assert(downAt(1, 0).instance == second)
assert(not pcall(moving.setTransform, moving, { scale = { x = 0, y = 1, z = 1 } }))
assert(downAt(5, 3).instance == moving)
moving:setTransform({ scale = { x = 1, y = 1, z = 1 } })
assert(not downAt(5, 3))
assert(not pcall(scene.world().remove, scene.world(), moving))
lifetime:remove(moving)
local replacement = lifetime:addPlane({ center = { x = 5, y = 1, z = 0 }, width = 1, depth = 1 })
assert(not pcall(moving.setTransform, moving, { center = { x = 0, y = 0, z = 0 } }))
replacement:setTransform({ center = { x = 4, y = 3, z = 0 } })
assert(downAt(4, 0).instance == replacement)
local wedge =
  lifetime:addRamp({ center = { x = 10, y = 1, z = 0 }, size = { x = 4, y = 2, z = 1 } })
wedge:setTransform({ yaw = math.pi })
assert(downAt(9, 0).point.y > downAt(11, 0).point.y)
-- Capsule and sphere queries skip solids outside cached bounds. A moved box
-- and a moved character are found at their new places, not their old ones.
do
  local bounded = scene.world()
  local crate =
    bounded:addBox({ center = { x = 0, y = 0.5, z = 0 }, size = { x = 1, y = 1, z = 1 } })
  local body = { feet = { x = -3, y = 0, z = 0 }, radius = 0.3, height = 1.6 }
  local east = { x = 6, y = 0, z = 0 }
  assert(bounded:sweepCapsule(body, east).instance == crate)
  crate:setTransform({ center = { x = 0, y = 0.5, z = 5 } })
  assert(bounded:sweepCapsule(body, east) == nil)
  assert(bounded:overlapSphere({ x = 0, y = 0.5, z = 5 }, 0.6)[1].instance == crate)
  local walker =
    bounded:addCharacter({ feet = { x = 10, y = 0, z = 0 }, radius = 0.4, height = 1.8 })
  assert(bounded:sweepCapsule(body, east) == nil)
  walker:move({ x = -8, y = 0, z = 0 })
  assert(bounded:sweepCapsule(body, east).instance == walker)
  bounded:release()
end

lifetime:release()
lifetime:release()
assert(not pcall(downAt, 0, 0))
assert(not pcall(wedge.setTransform, wedge, { yaw = 0 }))

-- Track GPU ownership independently of the native pixel fixture.
local function verifyPassLifetime()
  local previousLove = love
  local width, failAt = 32, nil
  local canvases = {}
  local noop = function() end
  local graphics = {
    getDimensions = function()
      return width, 32
    end,
    getDPIScale = function()
      return 1
    end,
    getCanvas = function()
      return nil
    end,
    getCanvasFormats = function()
      return { r32f = true }
    end,
    push = noop,
    pop = noop,
    origin = noop,
    clear = noop,
    draw = noop,
    setCanvas = noop,
    setScissor = noop,
    setStencilTest = noop,
    setDepthMode = noop,
    setColorMask = noop,
    setWireframe = noop,
    setMeshCullMode = noop,
    setShader = noop,
    setBlendMode = noop,
    setColor = noop,
  }
  function graphics.newCanvas()
    if #canvases + 1 == failAt then
      error("injected allocation failure")
    end
    local canvas = { setFilter = noop }
    function canvas:release()
      assert(not self.released, "canvas released twice")
      self.released = true
    end
    table.insert(canvases, canvas)
    return canvas
  end
  love = { graphics = graphics }
  local shader = {
    typeOf = function(_, name)
      return name == "Shader"
    end,
  }
  local stack = scene.effectStack({ shader, shader })
  stack:draw(function()
    assert(not pcall(stack.release, stack))
  end)
  width, failAt = 64, 4
  assert(not pcall(stack.draw, stack, noop))
  assert(canvases[3].released and not canvases[1].released and not canvases[2].released)
  width, failAt = 32, nil
  stack:draw(noop)
  assert(#canvases == 3, "previous buffers must remain reusable after failed resize")
  width = 64
  stack:draw(noop)
  assert(#canvases == 5 and canvases[1].released and canvases[2].released)
  stack:release()
  stack:release()
  assert(canvases[4].released and canvases[5].released and not pcall(stack.draw, stack, noop))

  local pass = scene.depthPass()
  local first = pass:render(function()
    assert(not pcall(pass.release, pass))
  end)
  width = 128
  local second = pass:render(noop)
  assert(first ~= second and not first.released)
  pass:release()
  pass:release()
  assert(second.released and not first.released and not pcall(pass.render, pass, noop))
  first:release()
  love = previousLove
end
verifyPassLifetime()

local function verifyIndexedSubmission()
  local previous = love
  local geometry, uploads, draws = {}, 0, 0
  local saved = {}
  local texture = {
    typeOf = function(_, kind)
      return kind == "Image"
    end,
  }
  local noop = function() end
  local gfx = setmetatable({
    newMesh = function(format, rows, mode, usage)
      uploads = uploads + 1
      assert(format[3][1] == "VertexNormal" and mode == "triangles" and usage == "static")
      assert(rows[1][4] == 0.25 and rows[1][8] == -1)
      return geometry
    end,
    newCanvas = function(w, h)
      return {
        getWidth = function()
          return w
        end,
        getHeight = function()
          return h
        end,
        release = noop,
      }
    end,
    newShader = function()
      return {
        send = function(_, key, value)
          saved[key] = value
        end,
        release = noop,
      }
    end,
    draw = function(resource)
      if resource == geometry then
        draws = draws + 1
        assert(saved.rampEnabled == (draws == 1))
        if draws == 1 then
          assert(saved.rampTexture == texture and saved.rampLight[2] == 1)
        end
        assert(saved.meshEnabled and saved.meshRowX[4] == draws)
        assert(saved.meshRowX[3] == 3 and saved.meshRowZ[1] == -2)
        -- Turned a quarter, the mesh's X edge runs from depth 5 to 3, so
        -- the far plane lies just past depth 5, by the box around its middle.
        assert(saved.meshRowY[2] == 1 and saved.orthoFar >= 6 and saved.orthoFar <= 6.001)
      end
    end,
  }, {
    __index = function()
      return noop
    end,
  })
  love = { graphics = gfx }
  function geometry:setVertexMap(indices)
    assert(#indices == 3 and indices[3] == 3)
  end
  function geometry:setTexture(image)
    assert(image == texture)
  end
  function geometry:release()
    assert(not self.released)
    self.released = true
  end
  local vertices = {}
  for i = 1, 3 do
    vertices[i] = {
      position = { x = i == 2 and 1 or 0, y = i == 3 and 1 or 0, z = 0 },
      normal = { x = 0, y = 0, z = -2 },
      u = 0.25,
      v = 0,
    }
  end
  assert(not pcall(scene.indexedMesh, texture, vertices, { 1, 2, 4 }))
  local asset = scene.indexedMesh(texture, vertices, { 1, 2, 3 })
  local world = scene.world()
  local view = facingPlusZ({ projection = "orthographic", span = 4 })
  local pose =
    { position = { x = 1, y = 0, z = 5 }, yaw = math.pi / 2, scale = { x = 2, y = 1, z = 3 } }
  world:draw(view, "solid", function(frame)
    frame:mesh(asset, pose, { ramp = texture, lightDirection = { x = 0, y = 2, z = 0 } })
    pose.position.x = 2
    frame:mesh(asset, pose)
  end)
  assert(draws == 2 and uploads == 1)
  world:release()
  assert(not geometry.released)
  asset:release()
  asset:release()
  assert(geometry.released)
  love = previous
end
verifyIndexedSubmission()

local function verifyWorldStroke()
  local savedLove = love
  local noop = function() end
  love = { graphics = { push = noop, pop = noop } }
  local world = scene.world()
  local a, b = { x = -1, y = 0, z = 4 }, { x = 1, y = 0, z = 4 }
  local alongRay = { x = 0, y = 0, z = 5 }
  local style = { width = 0.5, color = { 0.2, 0.3, 0.4 } }
  for _, projection in ipairs({ "perspective", "orthographic" }) do
    local camera = facingPlusZ({ projection = projection, span = 8, fovY = 1 })
    camera:lookAt({ x = 0, y = 0, z = 0 }, alongRay)
    local retained
    world:draw(camera, "solid", function(frame)
      retained = frame
      frame:line3D(a, a, style)
      frame:line3D(alongRay, { x = 0, y = 0, z = 6 }, style)
      assert(#frame.items == 0)
      assert(not pcall(frame.line3D, frame, a, b, { width = -1 }))
      frame:line3D(a, b, style)
      assert(frame.items[1].color[2] == 0.3)
      local corners = frame.items[1].corners
      for i, v in ipairs(corners) do
        assert(v.x == (i <= 2 and a.x or b.x) and v.z == 4)
        assert(math.abs(v.y) == style.width / 2)
      end
      assert(corners[1].y == -corners[2].y and corners[3].y == -corners[4].y)
      frame.items[1] = nil
    end)
    assert(not pcall(retained.line3D, retained, a, b, style))
  end
  world:release()
  love = savedLove
end
verifyWorldStroke()
