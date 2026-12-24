-- LÖVE readback checks for the camera lens: the pixel view, tilt-shift,
-- depth of field and outlines. Stripes are four pixels wide; a sharp row
-- keeps pure red and green, and a blurred row mixes them.
local scene = require("tuascene3d")

-- These checks place their scenes in front of a camera that looks toward +Z,
-- so +X lies to the left of each view. A new camera looks toward -Z.
local function facingPlusZ(options)
  local view = scene.camera(options)
  view:lookAt({ x = 0, y = 0, z = 0 }, { x = 0, y = 0, z = 1 })
  return view
end

local g = love.graphics

local RED = { 1, 0, 0 }
local GREEN = { 0, 1, 0 }

local function stripes(world, z, left, right, width, bottom, top)
  local index = 0
  local x = left
  while x < right - 1e-9 do
    world:addBox({
      center = { x = x + width / 2, y = (bottom + top) / 2, z = z },
      size = { x = width, y = top - bottom, z = 0.25 },
      color = index % 2 == 0 and RED or GREEN,
    })
    index = index + 1
    x = x + width
  end
end

local function render(world, camera, width, height, submit)
  local out = g.newCanvas(width, height)
  g.setCanvas(out)
  g.clear(0, 0, 1, 1)
  g.setColor(0.25, 0.5, 0.75)
  world:draw(camera, "solid", submit)
  assert(g.getCanvas() == out, "the lens restores the caller's canvas")
  assert(math.abs(g.getColor() - 0.25) < 0.01, "the lens restores the caller's color")
  assert(g.getShader() == nil, "the lens restores the caller's shader")
  g.setCanvas()
  g.setColor(1, 1, 1, 1)
  local pixels = out:newImageData()
  out:release()
  return pixels
end

-- Spread of red minus green along a row: about 2 when the row is sharp.
local function contrast(pixels, y, left, right)
  local low, high = math.huge, -math.huge
  for x = left, right do
    local r, gr = pixels:getPixel(x, y)
    low = math.min(low, r - gr)
    high = math.max(high, r - gr)
  end
  return high - low
end

local function verifyPixelView()
  local world = scene.world()
  world:addBox({ center = { x = 0, y = 0, z = 5 }, size = { x = 2, y = 2, z = 1 }, color = RED })
  local camera = facingPlusZ({ projection = "orthographic", span = 4 })
  camera:setViewport(0, 0, 120, 80)
  camera:setResolution(20)
  local pixels = render(world, camera, 120, 80)
  assert(camera.lensCanvases.scene:getWidth() == 30, "pixel view keeps the viewport aspect")
  assert(camera.lensCanvases.scene:getHeight() == 20, "pixel view uses the requested height")
  for by = 0, 19 do
    for bx = 0, 29 do
      local r, gr, b, a = pixels:getPixel(bx * 4, by * 4)
      for y = by * 4, by * 4 + 3 do
        for x = bx * 4, bx * 4 + 3 do
          local r2, g2, b2, a2 = pixels:getPixel(x, y)
          assert(
            r2 == r and g2 == gr and b2 == b and a2 == a,
            ("block %d,%d is uniform"):format(bx, by)
          )
        end
      end
    end
  end
  local r, gr, b = pixels:getPixel(60, 40)
  assert(r > 0.4 and gr < 0.01 and b < 0.01, ("box %f %f %f"):format(r, gr, b))
  r, gr, b = pixels:getPixel(4, 4)
  assert(r == 0 and gr == 0 and b == 1, "uncovered pixels keep the caller's background")
  pixels:release()
  camera:setResolution(30)
  local allocate = g.newCanvas
  g.newCanvas = function()
    error("simulated lens allocation failure")
  end
  local ok, message = pcall(world.draw, world, camera, "solid")
  g.newCanvas = allocate
  assert(not ok and message:find("simulated lens allocation failure", 1, true), message)
  camera:setResolution(20)
  render(world, camera, 120, 80):release()
  camera:setResolution(nil)
  assert(camera.lensCanvases == nil, "turning every lens setting off releases its canvases")
  world:release()
end

local function verifySkyBlur()
  local sky = g.newShader([[
    vec4 position(mat4 projection, vec4 vertex) {
      vec4 clip = projection * vertex;
      clip.z = clip.w;
      return clip;
    }
  ]])
  local function submit(frame)
    frame:background(function()
      g.setShader(sky)
      for x = 0, 119, 2 do
        g.setColor(x % 4 == 0 and RED or GREEN)
        g.rectangle("fill", x, 0, 2, 80)
      end
    end)
  end
  local world = scene.world()
  for _, projection in ipairs({ "orthographic", "perspective" }) do
    local camera = scene.camera({ projection = projection, span = 4, fovY = 1 })
    camera:setViewport(0, 0, 120, 80)
    local sharp = render(world, camera, 120, 80, submit)
    assert(contrast(sharp, 40, 10, 109) > 1.5, "the sky starts sharp")
    sharp:release()
    camera:setDepthOfField({ focus = 10, range = 0, falloff = 1, blur = 0.05, near = false })
    local blurred = render(world, camera, 120, 80, submit)
    assert(contrast(blurred, 40, 10, 109) < 0.5, projection .. " sky is far behind focus")
    blurred:release()
    camera:setDepthOfField(nil)
  end
  world:release()
  sky:release()
end

local function verifyTiltShift(width, height, msaa)
  local world = scene.world({ msaa = msaa })
  local span = 4
  local unitsPerPixel = span / height
  local halfWidth = width / 2 * unitsPerPixel
  stripes(world, 5, -halfWidth, halfWidth, 4 * unitsPerPixel, -span, span)
  local camera = facingPlusZ({ projection = "orthographic", span = span })
  camera:setViewport(0, 0, width, height)
  local plain = render(world, camera, width, height)
  assert(contrast(plain, 2, 8, width - 8) > 1.2, "an unblurred top row is sharp")
  plain:release()
  camera:setTiltShift({ center = 0.5, width = 0.2, falloff = 0.2, blur = 0.05 })
  local pixels = render(world, camera, width, height)
  local middle = contrast(pixels, height / 2, 8, width - 8)
  local top = contrast(pixels, 2, 8, width - 8)
  local bottom = contrast(pixels, height - 3, 8, width - 8)
  assert(middle > 1.2, ("the band stays sharp: %f"):format(middle))
  assert(top < 0.6 and bottom < 0.6, ("the edges blur: %f %f"):format(top, bottom))
  pixels:release()
  camera:setTiltShift({ center = 0.1, width = 0.1, falloff = 0.2, blur = 0.05 })
  pixels = render(world, camera, width, height)
  assert(
    contrast(pixels, math.floor(height * 0.1), 8, width - 8) > 1.2,
    "the band follows its center"
  )
  assert(contrast(pixels, height / 2, 8, width - 8) < 0.6, "away from the moved band is blurred")
  pixels:release()
  camera:setTiltShift(nil)
  world:release()
end

-- A blur radius under two pixels must still leave the band sharp: only
-- pixels in front of the focus may spread over their neighbors.
local function verifySmallTilt()
  local world = scene.world()
  local span = 4
  local unitsPerPixel = span / 80
  stripes(world, 5, -3, 3, 2 * unitsPerPixel, -span, span)
  local camera = facingPlusZ({ projection = "orthographic", span = span })
  camera:setViewport(0, 0, 120, 80)
  camera:setTiltShift({ center = 0.5, width = 0.2, falloff = 0.2, blur = 0.018 })
  local pixels = render(world, camera, 120, 80)
  local middle = contrast(pixels, 40, 8, 112)
  assert(middle > 1.2, ("a small blur keeps the band sharp: %f"):format(middle))
  pixels:release()
  world:release()
end

-- This view looks toward +Z, so +X lies to its left.
local function depthView(width, height)
  local camera = facingPlusZ({ projection = "perspective", fovY = math.pi / 2 })
  camera:setViewport(0, 0, width, height)
  camera:lookAt({ x = 0, y = 0, z = 0 }, { x = 0, y = 0, z = 1 })
  return camera
end

local function verifyDepthOfField()
  local width, height = 120, 80
  local world = scene.world()
  -- Near stripes fill the left half at depth 4 and far stripes the right
  -- half at depth 16. Both are four pixels wide on screen. The top rows
  -- stay uncovered.
  stripes(world, 4, 0, 6, 0.4, -4, 3)
  stripes(world, 16, -24, 0, 1.6, -16, 12)
  local camera = depthView(width, height)
  camera:setDepthOfField({ focus = 4, range = 1, falloff = 2, blur = 0.05 })
  local pixels = render(world, camera, width, height)
  local row = 50
  assert(contrast(pixels, row, 4, 50) > 1.2, "the focused near half is sharp")
  assert(contrast(pixels, row, 70, 116) < 0.6, "the far half is blurred")
  local r, gr, b = pixels:getPixel(30, 1)
  assert(
    b > 0.95 and r < 0.05 and gr < 0.05,
    ("the uncovered sky stays clear %f %f %f"):format(r, gr, b)
  )
  pixels:release()
  camera:setDepthOfField({ focus = 16, range = 1, falloff = 2, blur = 0.05 })
  pixels = render(world, camera, width, height)
  assert(contrast(pixels, row, 70, 116) > 1.2, "refocusing sharpens the far half")
  assert(contrast(pixels, row, 4, 50) < 0.6, "and blurs the near half")
  pixels:release()
  camera:setDepthOfField({ focus = 16, range = 1, falloff = 2, blur = 0.05, near = false })
  pixels = render(world, camera, width, height)
  assert(contrast(pixels, row, 4, 50) > 1.2, "near = false keeps the foreground sharp")
  pixels:release()
  world:release()
end

local function verifyForegroundSpread()
  local width, height = 120, 80
  local world = scene.world()
  world:addBox({
    center = { x = 0, y = 0, z = 17 },
    size = { x = 60, y = 40, z = 1 },
    color = GREEN,
  })
  world:addBox({ center = { x = 0, y = 0, z = 4 }, size = { x = 1, y = 1, z = 0.1 }, color = RED })
  local camera = depthView(width, height)
  local edge = camera:project({ x = -0.5, y = 0, z = 3.95 }).x
  local outside = math.floor(edge) + 2
  camera:setDepthOfField({ focus = 16.5, range = 1, falloff = 1, blur = 0.05 })
  local pixels = render(world, camera, width, height)
  local spread = pixels:getPixel(outside, 40)
  assert(spread > 0.05, ("a blurred foreground spreads over the sharp wall: %f"):format(spread))
  pixels:release()
  camera:setDepthOfField({ focus = 16.5, range = 1, falloff = 1, blur = 0.05, near = false })
  pixels = render(world, camera, width, height)
  local kept = pixels:getPixel(outside, 40)
  assert(kept < 0.02, ("a sharp foreground stays inside its outline: %f"):format(kept))
  pixels:release()
  world:release()
end

local function verifyCombined()
  local world = scene.world({ msaa = 4 })
  stripes(world, 4, 0, 6, 0.4, -4, 4)
  stripes(world, 16, -24, 0, 1.6, -16, 16)
  local camera = depthView(240, 160)
  camera:setResolution(80)
  camera:setTiltShift({ center = 0.5, width = 0.3, falloff = 0.2, blur = 0.05 })
  camera:setDepthOfField({ focus = 4, range = 1, falloff = 2, blur = 0.05 })
  local pixels = render(world, camera, 240, 160)
  assert(camera.lensCanvases.scene:getMSAA() == 0, "depth of field renders without multisampling")
  assert(contrast(pixels, 80, 8, 100) > 1.2, "the focused band is sharp in the pixel view")
  assert(contrast(pixels, 80, 140, 232) < 0.6, "the far half is blurred in the pixel view")
  assert(contrast(pixels, 6, 8, 100) < 0.6, "tilt-shift blurs the top of the focused half")
  for x = 140, 230, 2 do
    local r, gr = pixels:getPixel(x, 80)
    local r2, g2 = pixels:getPixel(x + 1, 81)
    assert(r == r2 and gr == g2, "the pixel view keeps blurred pixels square")
  end
  pixels:release()
  camera:setDepthOfField(nil)
  pixels = render(world, camera, 240, 160)
  assert(
    camera.lensCanvases.scene:getMSAA() > 0,
    "without depth of field the world keeps multisampling"
  )
  pixels:release()
  world:release()
end

-- A box in front of a low wall at depth 16.5, over a floor seen at a low
-- angle, with sky above the wall. The box's front is at depth 7.5 and spans
-- columns 49 to 70 and rows 30 to 50; the wall's top edge is near row 37.
local function outlineWorld(msaa)
  local world = scene.world({ msaa = msaa })
  world:addBox({ center = { x = 0, y = 0, z = 8 }, size = { x = 4, y = 4, z = 1 }, color = RED })
  world:addBox({
    center = { x = 0, y = -1, z = 17 },
    size = { x = 60, y = 4, z = 1 },
    color = GREEN,
  })
  world:addBox({
    center = { x = 0, y = -3, z = 10 },
    size = { x = 60, y = 0.5, z = 16 },
    color = { 0.6, 0.6, 0.6 },
  })
  return world
end

-- One letter for each pixel: k for a line, r for the box, g for the wall,
-- f for the floor, s for the sky and ? for anything else.
local function classify(r, gr, b)
  if math.max(r, gr, b) < 0.05 then
    return "k"
  elseif r > 0.2 and gr < 0.05 and b < 0.05 then
    return "r"
  elseif gr > 0.2 and r < 0.05 and b < 0.05 then
    return "g"
  elseif b > 0.95 and r < 0.05 and gr < 0.05 then
    return "s"
  elseif r > 0.1 and math.abs(r - gr) < 0.02 and math.abs(r - b) < 0.02 then
    return "f"
  end
  return "?"
end

local function row(pixels, y)
  local letters = {}
  for x = 0, pixels:getWidth() - 1 do
    letters[#letters + 1] = classify(pixels:getPixel(x, y))
  end
  return table.concat(letters)
end

local function column(pixels, x, last)
  local letters = {}
  for y = 0, last do
    letters[#letters + 1] = classify(pixels:getPixel(x, y))
  end
  return table.concat(letters)
end

local function verifyOutline()
  local black = { 0, 0, 0, 1 }
  local world = outlineWorld(4)
  local camera = depthView(120, 80)
  camera:setOutline({ color = black })
  local pixels = render(world, camera, 120, 80)
  assert(camera.lensCanvases.scene:getMSAA() == 0, "outlines render without multisampling")
  local middle = row(pixels, 40)
  assert(middle:find("^g+kr+kg+$"), "lines take the near side of the box: " .. middle)
  local high = row(pixels, 33)
  assert(high:find("^s+kr+ks+$"), "the box against the sky takes lines: " .. high)
  assert(column(pixels, 10, 45):find("^s+kg+f*$"), "the wall's top edge takes a line")
  pixels:release()

  -- The floor's depth changes faster than a twentieth from row to row, but
  -- evenly, so even this small threshold draws no line across it. The
  -- floor starts at row 47; the box covers columns 49 to 70 down to row 50.
  camera:setOutline({ color = black, threshold = 0.02 })
  pixels = render(world, camera, 120, 80)
  for y = 47, 79 do
    local floor = row(pixels, y)
    assert(
      floor:sub(1, 45):find("^f+$") and floor:sub(76):find("^f+$"),
      ("the floor takes no lines at row %d: %s"):format(y, floor)
    )
  end
  pixels:release()

  -- Lines begin at startDepth and end at endDepth.
  camera:setOutline({ color = black, startDepth = 10 })
  pixels = render(world, camera, 120, 80)
  assert(row(pixels, 40):find("^g+r+g+$"), "the box lies before startDepth")
  assert(column(pixels, 10, 45):find("^s+kg+f*$"), "the wall lies after it")
  pixels:release()
  camera:setOutline({ color = black, endDepth = 12 })
  pixels = render(world, camera, 120, 80)
  assert(row(pixels, 40):find("^g+kr+kg+$"), "the box lies before endDepth")
  assert(column(pixels, 10, 45):find("^s+g+f*$"), "the wall lies after it")
  pixels:release()

  -- A fade from depth 6 over 4 units gives the box's front, at 7.5, three
  -- eighths of the line.
  camera:setOutline({ color = black, startDepth = 6, fade = 4 })
  pixels = render(world, camera, 120, 80)
  local first = row(pixels, 40):find("[^g]")
  local edge, inside = pixels:getPixel(first - 1, 40), pixels:getPixel(first + 4, 40)
  assert(math.abs(edge / inside - 0.625) < 0.05, ("a faded line: %f"):format(edge / inside))
  pixels:release()

  -- In the pixel view a line is one scene pixel, two screen pixels wide.
  camera:setOutline({ color = black })
  camera:setResolution(40)
  pixels = render(world, camera, 120, 80)
  local blocky = row(pixels, 40)
  assert(blocky:find("^g+kkr+kkg+$"), "lines are whole scene pixels: " .. blocky)
  pixels:release()
  camera:setResolution(nil)

  -- An orthographic view finds the same edges.
  local flat = facingPlusZ({ projection = "orthographic", span = 8 })
  flat:setViewport(0, 0, 120, 80)
  flat:setOutline({ color = black })
  pixels = render(world, flat, 120, 80)
  local ortho = row(pixels, 40)
  assert(ortho:find("^g+kr+kg+$"), "orthographic lines take the near side: " .. ortho)
  pixels:release()

  camera:setOutline(nil)
  assert(camera.lensCanvases == nil, "turning the outline off releases the lens canvases")
  world:release()
end

local function verifySettings()
  local camera = facingPlusZ({ projection = "perspective", fovY = 1 })
  for _, case in ipairs({
    { "setResolution", 3, "8 to 4096" },
    { "setResolution", 270.5, "whole number" },
    { "setTiltShift", { blur = 0.2 }, "tilt-shift blur" },
    { "setTiltShift", { center = 2 }, "tilt-shift center" },
    { "setTiltShift", { falloff = 0 }, "tilt-shift falloff" },
    { "setDepthOfField", {}, "focus distance" },
    { "setDepthOfField", { focus = 4, range = -1 }, "range" },
    { "setDepthOfField", { focus = 4, near = 1 }, "near" },
    { "setOutline", 4, "settings table" },
    { "setOutline", { color = { 1, 0, 0 } }, "outline RGBA" },
    { "setOutline", { threshold = 0 }, "outline threshold" },
    { "setOutline", { startDepth = 5, endDepth = 5 }, "outline endDepth" },
    { "setOutline", { fade = -1 }, "outline fade" },
  }) do
    local ok, message = pcall(camera[case[1]], camera, case[2])
    assert(
      not ok and message:find(case[3], 1, true),
      ("%s rejects %s"):format(case[1], tostring(message))
    )
  end
  local settings = { focus = 6 }
  camera:setDepthOfField(settings)
  settings.focus = 40
  assert(camera.depthOfField.focus == 6, "depth of field snapshots its settings")
  assert(
    camera.depthOfField.falloff == 6 and camera.depthOfField.near == true,
    "depth of field defaults"
  )
  local color = { 0.2, 0.2, 0.3, 0.8 }
  camera:setOutline({ color = color })
  color[4] = 0
  local outline = camera.outline
  assert(outline.color[4] == 0.8, "the outline snapshots its color")
  assert(
    outline.band[1] == 0.1 and outline.band[2] == 0 and outline.band[3] >= 1e9,
    "outline defaults: threshold 0.1, from the camera with no end"
  )
  camera:setOutline({})
  assert(camera.outline.color[1] == 0 and camera.outline.color[4] == 0.5, "default outline color")
  camera:setOutline(nil)
end

function love.load()
  local ok, message = pcall(function()
    verifySettings()
    verifyPixelView()
    verifySkyBlur()
    verifyTiltShift(120, 80, 0)
    verifyTiltShift(120, 80, 4)
    verifyTiltShift(400, 240, 0)
    verifySmallTilt()
    verifyDepthOfField()
    verifyForegroundSpread()
    verifyCombined()
    verifyOutline()
  end)
  g.setCanvas()
  if ok then
    print("Scene3D lens readbacks passed")
  else
    print(message)
  end
  love.event.quit(ok and 0 or 1)
end
