-- LÖVE checks for extruded sprites: merged geometry, bounds for each
-- anchor, the outline ring, ownership and errors, then a daylight render
-- read back to see the sprite's color and the border around its edges.
local Scene3D = require("tuascene3d")

local g = love.graphics

local function sprite(width, height, paint)
  local data = love.image.newImageData(width, height)
  data:mapPixel(function(x, y)
    return paint(x, y)
  end)
  return data
end

local function solid(r, gr, b)
  return function()
    return r, gr, b, 1
  end
end

local function triangles(asset, part)
  return #asset.parts[part or 1].mesh.buffer:getVertexMap() / 3
end

local function near(a, b)
  return math.abs(a - b) < 1e-9
end

local function box(asset, lo, hi)
  local bounds = asset:bounds()
  return near(bounds.min.x, lo[1])
    and near(bounds.min.y, lo[2])
    and near(bounds.min.z, lo[3])
    and near(bounds.max.x, hi[1])
    and near(bounds.max.y, hi[2])
    and near(bounds.max.z, hi[3])
end

local function verifyGeometry()
  local square = sprite(2, 2, solid(1, 0, 0))
  local block = Scene3D.extrudedSprite(square, { height = 1, depth = 0.5 })
  assert(#block.parts == 1, "a sprite without a border has one part")
  assert(triangles(block) == 12, "a filled square merges into six faces")
  assert(box(block, { -0.5, 0, -0.25 }, { 0.5, 1, 0.25 }), "feet stand the solid on the origin")
  block:release()
  block:release()
  assert(not pcall(block.bounds, block), "a released sprite has no bounds")

  local centered = Scene3D.extrudedSprite(square, { height = 1, depth = 0.5, anchor = "center" })
  assert(box(centered, { -0.5, -0.5, -0.25 }, { 0.5, 0.5, 0.25 }), "center puts the image center on the origin")
  centered:release()

  -- A ring keeps its hole: four front runs, four outer and four inner sides.
  local ring = sprite(3, 3, function(x, y)
    return 1, 1, 1, (x == 1 and y == 1) and 0 or 1
  end)
  local hollow = Scene3D.extrudedSprite(ring, { height = 3, depth = 1 })
  assert(triangles(hollow) == 32, "a ring keeps its hole: " .. triangles(hollow))
  hollow:release()

  -- Transparent rows below the sprite drop away for feet, not for center.
  local top = sprite(4, 4, function(_, y)
    return 1, 1, 1, y == 0 and 1 or 0
  end)
  local raised = Scene3D.extrudedSprite(top, { height = 1, depth = 0.2 })
  assert(box(raised, { -0.5, 0, -0.1 }, { 0.5, 0.25, 0.1 }), "feet drop the empty rows")
  raised:release()
  raised = Scene3D.extrudedSprite(top, { height = 1, depth = 0.2, anchor = "center" })
  assert(box(raised, { -0.5, 0.25, -0.1 }, { 0.5, 0.5, 0.1 }), "center keeps the image's place")
  raised:release()

  -- Cells coarsen the longer side and keep the aspect.
  local wide = sprite(8, 4, solid(0, 1, 0))
  local coarse = Scene3D.extrudedSprite(wide, { height = 1, depth = 0.2, cells = 4 })
  assert(triangles(coarse) == 12, "a coarse filled image still merges")
  assert(box(coarse, { -1, 0, -0.1 }, { 1, 1, 0.1 }), "width follows the image aspect")
  coarse:release()

  -- Half-covered cells follow the cutoff.
  local faint = sprite(2, 1, function(x)
    return 1, 1, 1, x == 0 and 1 or 0.3
  end)
  local one = Scene3D.extrudedSprite(faint, { height = 1, depth = 0.2 })
  assert(box(one, { -1, 0, -0.1 }, { 0, 1, 0.1 }), "a faint pixel stays empty at the default cutoff")
  one:release()
  local both = Scene3D.extrudedSprite(faint, { height = 1, depth = 0.2, alphaCutoff = 0.25 })
  assert(box(both, { -1, 0, -0.1 }, { 1, 1, 0.1 }), "a lower cutoff keeps it")
  both:release()

  -- A one-cell outline is rounded: it leaves out the diagonals, so a dot
  -- grows a plus of four arms around the sprite's block.
  local dot = sprite(1, 1, solid(1, 1, 1))
  local inked = Scene3D.extrudedSprite(dot, {
    height = 1,
    depth = 0.4,
    outline = {},
    border = { cells = 2 },
  })
  assert(box(inked, { -1.5, 0, -0.2 }, { 1.5, 3, 0.2 }), "the outline widens the solid")
  assert(triangles(inked) == 52, "a one-cell outline leaves out the diagonals: " .. triangles(inked))
  assert(#inked.parts == 2, "a border is a second part")
  local border = inked.parts[2].material
  assert(border.cull == "front" and border.castShadow == false, "the border is drawn inside out")
  inked:release()

  local canvas = g.newCanvas(2, 2)
  g.setCanvas(canvas)
  g.clear(1, 0, 0, 1)
  g.setCanvas()
  local drawn = Scene3D.extrudedSprite(canvas, { height = 1, depth = 0.1 })
  assert(triangles(drawn) == 12, "a canvas extrudes like ImageData")
  drawn:release()
  canvas:release()
end

local function fails(source, options, message)
  local ok, err = pcall(Scene3D.extrudedSprite, source, options)
  assert(not ok and tostring(err):find(message, 1, true), "expected '" .. message .. "', got " .. tostring(err))
end

local function verifyErrors()
  local square = sprite(2, 2, solid(1, 1, 1))
  fails(square, { height = 0, depth = 1 }, "height must be positive")
  fails(square, { height = 1, depth = -1 }, "depth must be positive")
  fails(square, { height = 1, depth = 1, cells = 1.5 }, "cells must be a positive integer")
  fails(square, { height = 1, depth = 1, alphaCutoff = 0 }, "alphaCutoff")
  fails(square, { height = 1, depth = 1, anchor = "top" }, "anchor must be")
  fails(square, { height = 1, depth = 1, sides = { 1, 0 } }, "sides needs three")
  fails(square, { height = 1, depth = 1, outline = { cells = 0 } }, "outline cells")
  fails(g.newImage(square), { height = 1, depth = 1 }, "expects ImageData or a Canvas")
  fails(sprite(2, 2, function()
    return 1, 1, 1, 0
  end), { height = 1, depth = 1 }, "no cells")
  fails(love.image.newImageData(600, 600), { height = 1, depth = 1 }, "pass cells")
end

-- Render one sprite facing the camera on a green background: R for the
-- sprite's red, K for dark border ink and G for the background.
local function classify(r, gr, b)
  if gr > 0.8 and r < 0.2 and b < 0.2 then
    return "G"
  elseif r > 0.3 and r > gr * 2 and r > b * 2 then
    return "R"
  elseif r < 0.15 and gr < 0.15 and b < 0.15 then
    return "K"
  end
  return "?"
end

local function render(asset)
  local world = Scene3D.world({ lighting = "daylight" })
  world.sun:setDirection({ x = 0, y = -0.3, z = -1 })
  world:addModel(asset, { position = { x = 0, y = 0, z = 0 } })
  local camera = Scene3D.camera({ projection = "orthographic", span = 4 })
  camera:lookAt({ x = 0, y = 0, z = 10 }, { x = 0, y = 0, z = 0 })
  camera:setViewport(0, 0, 80, 80)
  local out = g.newCanvas(80, 80)
  g.setCanvas(out)
  g.clear(0, 1, 0, 1)
  g.setCanvas()
  world:draw(camera, "solid", nil, out)
  local pixels = out:newImageData()
  out:release()
  world:release()
  local row = {}
  for x = 0, 79 do
    row[#row + 1] = classify(pixels:getPixel(x, 40))
  end
  pixels:release()
  return table.concat(row)
end

local function verifyRender()
  -- The sprite spans 20 pixels in the middle; the border adds 5 a side.
  local square = sprite(4, 4, solid(1, 0, 0))
  local plain = Scene3D.extrudedSprite(square, { height = 1, depth = 0.25, anchor = "center" })
  local row = render(plain)
  assert(row:find("^G+R+G+$") and row:sub(41, 41) == "R", "the face takes the sprite's color: " .. row)
  plain:release()

  local culled = Scene3D.extrudedSprite(square, {
    height = 1,
    depth = 0.25,
    anchor = "center",
    material = { cull = "back" },
  })
  row = render(culled)
  assert(row:sub(41, 41) == "R", "the solid winds outward, so culling its back keeps the face: " .. row)
  culled:release()

  local bordered = Scene3D.extrudedSprite(square, {
    height = 1,
    depth = 0.25,
    anchor = "center",
    border = {},
  })
  row = render(bordered)
  assert(row:find("^G+K+R+K+G+$"), "the border shows only around the edges: " .. row)
  local left, right = row:find("K+R")
  assert(right - left >= 4, "the border is a cell wide: " .. row)
  bordered:release()
end

function love.load()
  local ok, message = pcall(function()
    verifyGeometry()
    verifyErrors()
    verifyRender()
  end)
  g.setCanvas()
  if ok then
    print("Scene3D extruded sprite checks passed")
  else
    print(message)
  end
  love.event.quit(ok and 0 or 1)
end
