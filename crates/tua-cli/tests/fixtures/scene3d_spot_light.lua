-- LÖVE checks for daylight spot lights: a wall in the dark read back along
-- one row, lit by a point light, a hard spot, a soft spot and a dithered one.
local Scene3D = require("tuascene3d")

local g = love.graphics
local SIZE = 80
local MIDDLE = SIZE / 2

-- A white wall four units square facing the camera, which spans four units.
local function wall()
  local white = love.image.newImageData(1, 1)
  white:setPixel(0, 0, 1, 1, 1, 1)
  local image = g.newImage(white)
  white:release()
  local vertices = {}
  for i, corner in ipairs({ { -2, -2 }, { 2, -2 }, { 2, 2 }, { -2, 2 } }) do
    vertices[i] = {
      position = { x = corner[1], y = corner[2], z = 0 },
      normal = { x = 0, y = 0, z = 1 },
      u = 0.5,
      v = 0.5,
    }
  end
  local mesh = Scene3D.indexedMesh(image, vertices, { 1, 2, 3, 1, 3, 4 }, true)
  return { parts = { { mesh = mesh } } }, image
end

-- The red channel along the middle row, from 0 to 255.
local function render(light)
  local asset, image = wall()
  local world = Scene3D.world({ lighting = "daylight" })
  world.sun:setColor({ 1, 1, 1 }, 0)
  world.sun:setShadows({ enabled = false })
  world:addModel(asset, { position = { x = 0, y = 0, z = 0 } })
  if light then
    world:setPointLights({ light })
  end
  local camera = Scene3D.camera({ projection = "orthographic", span = 4 })
  camera:lookAt({ x = 0, y = 0, z = 10 }, { x = 0, y = 0, z = 0 })
  camera:setViewport(0, 0, SIZE, SIZE)
  local out = g.newCanvas(SIZE, SIZE)
  g.setCanvas(out)
  g.clear(0, 0, 0, 1)
  g.setCanvas()
  world:draw(camera, "solid", nil, out)
  local pixels = out:newImageData()
  out:release()
  world:release()
  image:release()
  local row = {}
  for x = 0, SIZE - 1 do
    row[x] = math.floor(pixels:getPixel(x, MIDDLE) * 255 + 0.5)
  end
  pixels:release()
  return row
end

local function show(row)
  local parts = {}
  for x = MIDDLE, SIZE - 1 do
    parts[#parts + 1] = row[x]
  end
  return table.concat(parts, " ")
end

-- A light two units in front of the wall's middle; a spot of this angle
-- reaches one unit across the wall, which is 20 pixels.
local function lamp(fields)
  local light = {
    position = { x = 0, y = 0, z = 2 },
    color = { 1, 1, 1 },
    intensity = 4,
    range = 10,
  }
  for key, value in pairs(fields or {}) do
    light[key] = value
  end
  return light
end

local ANGLE = math.atan(0.5)
local FORWARD = { x = 0, y = 0, z = -1 }

local function verifyLighting()
  local dark = render(nil)
  assert(dark[MIDDLE] == 0, "the wall is dark without lights: " .. show(dark))

  -- A point light falls off smoothly and still reaches past the spot's cone.
  local point = render(lamp())
  assert(point[MIDDLE] > 200 and point[MIDDLE + 25] > 0, "a point light reaches the wall: " .. show(point))
  for x = MIDDLE + 1, SIZE - 1 do
    assert(point[x] <= point[x - 1], "a point light fades outward: " .. show(point))
  end

  -- A hard spot keeps the middle and leaves nothing past its edge.
  local hard = render(lamp({ direction = FORWARD, angle = ANGLE, softness = 0 }))
  assert(hard[MIDDLE] == point[MIDDLE], "a spot lights its middle fully: " .. show(hard))
  assert(hard[MIDDLE + 17] > 0 and hard[MIDDLE + 23] == 0, "a spot stops at its cone: " .. show(hard))

  -- A soft spot fades smoothly across the outer part of its cone.
  local soft = render(lamp({ direction = FORWARD, angle = ANGLE, softness = 1 }))
  assert(soft[MIDDLE + 10] > 0 and soft[MIDDLE + 10] < hard[MIDDLE + 10], "a soft edge fades: " .. show(soft))
  for x = MIDDLE + 1, SIZE - 1 do
    assert(soft[x] <= soft[x - 1], "an undithered spot fades outward: " .. show(soft))
  end

  -- Dither breaks the same fade into a pattern of lit and dark pixels.
  local dithered = render(lamp({ direction = FORWARD, angle = ANGLE, softness = 1, dither = 2 }))
  local rises, darkInside = 0, false
  for x = MIDDLE + 1, MIDDLE + 18 do
    if dithered[x] > dithered[x - 1] then
      rises = rises + 1
    end
    darkInside = darkInside or dithered[x] == 0
  end
  assert(dithered[MIDDLE] == hard[MIDDLE], "dither leaves a full light full: " .. show(dithered))
  assert(rises >= 3 and darkInside, "dither alternates across the edge: " .. show(dithered))
  assert(dithered[MIDDLE + 23] == 0, "dither keeps the cone's edge: " .. show(dithered))
end

local function verifyErrors()
  local world = Scene3D.world({ lighting = "daylight" })
  local function rejects(fields, text)
    local ok, message = pcall(world.setPointLights, world, { lamp(fields) })
    assert(not ok and tostring(message):find(text, 1, true), tostring(message))
  end
  rejects({ angle = 0.5 }, "angle and softness need a spot direction")
  rejects({ direction = { x = 0, y = 0, z = 0 } }, "expected a nonzero direction")
  rejects({ direction = FORWARD, angle = 0 }, "spot angle must lie between 0 and pi")
  rejects({ direction = FORWARD, angle = math.pi }, "spot angle must lie between 0 and pi")
  rejects({ direction = FORWARD, softness = 1.5 }, "spot softness must lie in [0, 1]")
  rejects({ dither = 1 }, "point light dither must be an integer from 2 to 64")
  rejects({ dither = 2.5 }, "point light dither must be an integer from 2 to 64")
  rejects({ dither = 65 }, "point light dither must be an integer from 2 to 64")
  world:setPointLights({ lamp({ dither = 8 }), lamp({ direction = FORWARD }) })
  world:release()
end

function love.load()
  local ok, message = pcall(function()
    verifyErrors()
    verifyLighting()
  end)
  g.setCanvas()
  if ok then
    print("Scene3D spot light checks passed")
  else
    print(message)
  end
  love.event.quit(ok and 0 or 1)
end
