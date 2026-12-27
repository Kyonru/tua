local Layout = require("tualayout")
local Surface2D = require("tuasurface2d")
local previous = love

-- Compare the inputs to the vertex shader against Layout's point projection,
-- including a reflected child, two perspective divides and outline growth.
local pose = {
  x = 25,
  y = 30,
  yaw = 0.43,
  pitch = -0.24,
  angle = 0.18,
  scaleX = -1.2,
  scaleY = 0.8,
  pivotX = 11,
  pivotY = 3,
  perspective = 600,
  parent = { x = 45, y = 20, angle = 0.5, pitch = 0.6, perspective = 300 },
}
local surface = Layout.surface(144, 200, pose)
local function dot(row, u, v)
  return row[1] * u + row[2] * v + row[3]
end

local function checkProjection(grow)
  local rows = assert(surface:projection(grow))
  for j = 0, 8 do
    for i = 0, 6 do
      local u, v = i / 6, j / 8
      local x = (u - 0.5) * (surface.bounds.width + 2 * grow)
      local y = (v - 0.5) * (surface.bounds.height + 2 * grow)
      local px, py = Layout.fromLocal(x, y, pose)
      local w = dot(rows[3], u, v)
      assert(math.abs(px - dot(rows[1], u, v) / w) < 1e-8)
      assert(math.abs(py - dot(rows[2], u, v) / w) < 1e-8)
    end
  end
  return rows
end

local original = checkProjection(0)
assert(checkProjection(4) == original)
surface:resize(60, 80)
pose.parent = nil
pose.perspective = nil
assert(checkProjection(0) == original)
pose.yaw = math.pi
checkProjection(0)
local behind = Layout.surface(100, 120, { parent = { pitch = 0.9, perspective = 10 } })
assert(not behind:projection())
assert(not pcall(surface.projection, surface, -1))
pose.parent = pose
assert(not pcall(surface.projection, surface))
pose.parent = nil

local width, height, dpi = 640, 480, 1
local draws, sends, releases = 0, 0, 0
local prior = {}
local active = prior
local mesh = {}
local shader = {}
local texture = {}

function mesh:setVertexMap(indices)
  assert(table.concat(indices, ",") == "1,2,5,1,5,4,2,3,6,2,6,5")
end

function mesh:setTexture(value)
  self.texture = value
end

function mesh:release()
  releases = releases + 1
end

function shader:send(name, x, y, w)
  assert(name == "tuaProjection" and x == original[1] and y == original[2] and w == original[3])
  sends = sends + 1
end

love = {
  graphics = {
    newMesh = function(vertices, mode, usage)
      assert(mode == "triangles" and usage == "static")
      assert(#vertices == 6 and vertices[2][1] == 0.5 and vertices[5][4] == 1)
      return mesh
    end,
    getShader = function()
      return active
    end,
    setShader = function(value)
      active = value
    end,
    draw = function(value)
      assert(value == mesh and mesh.texture == texture and active == shader)
      draws = draws + 1
    end,
    getDimensions = function()
      return width, height
    end,
    getDPIScale = function()
      return dpi
    end,
  },
}

assert(not pcall(Surface2D.grid, 0, 1))
assert(not pcall(Surface2D.grid, 2, 0.5))
local grid = Surface2D.grid(2, 1)
assert(grid:draw(surface, texture, shader))
assert(grid:draw(surface, texture, shader, 4))
assert(not grid:draw(behind, texture, shader))
assert(active == prior and not mesh.texture and sends == 2 and draws == 2)
grid:release()
grid:release()
assert(releases == 1 and not pcall(grid.draw, grid, surface, texture, shader))

local function release(canvas)
  assert(not canvas.released)
  canvas.released = true
end

local function paint(key)
  assert(key ~= "bad")
  return { release = release }
end

assert(not pcall(Surface2D.cache, 0, paint))
local cache = Surface2D.cache(2, paint)
local first = cache:get("first")
local nextOne = cache:get("second")
assert(not pcall(cache.get, cache, "bad"))
assert(cache:get("second") == nextOne)
assert(cache:get("first") == first)
local third = cache:get("third")
assert(nextOne.released and not first.released)
height = 500
local resized = cache:get("first")
assert(first.released and third.released and resized ~= first)
dpi = 2
local scaled = cache:get("first")
assert(resized.released and scaled ~= resized)
cache:clear()
cache:clear()
assert(scaled.released)
love = previous
