-- A shared static grid. The pixel shader and graphics state belong to the game.
local Surface2D = {}
local Grid = {}
Grid.__index = Grid

Surface2D.vertexShader = [[
uniform vec3 tuaProjection[3];

vec4 position(mat4 transform_projection, vec4 vertex_position) {
  vec3 p = vec3(vertex_position.xy, 1.0);
  vec2 xy = vec2(dot(tuaProjection[0], p), dot(tuaProjection[1], p));
  return transform_projection * vec4(xy / dot(tuaProjection[2], p), 0.0, 1.0);
}
]]

local function positiveInteger(n, name)
  assert(type(n) == "number" and n > 0 and n % 1 == 0, name .. " must be a positive integer")
end

function Surface2D.grid(columns, rows)
  positiveInteger(columns, "columns")
  positiveInteger(rows, "rows")
  local vertices, indices = {}, {}
  for row = 0, rows do
    for column = 0, columns do
      local u, v = column / columns, row / rows
      vertices[#vertices + 1] = { u, v, u, v, 1, 1, 1, 1 }
      if row > 0 and column > 0 then
        local d = #vertices
        local a = d - columns - 2
        local i = #indices
        indices[i + 1], indices[i + 2], indices[i + 3] = a, a + 1, d
        indices[i + 4], indices[i + 5], indices[i + 6] = a, d, d - 1
      end
    end
  end
  local mesh = love.graphics.newMesh(vertices, "triangles", "static")
  mesh:setVertexMap(indices)
  return setmetatable({ mesh = mesh }, Grid)
end

function Grid:draw(surface, texture, shader, grow)
  local mesh = assert(self.mesh, "surface grid has been released")
  local rows = surface:projection(grow)
  if not rows then
    return false
  end
  local g = love.graphics
  local previous = g.getShader()
  shader:send("tuaProjection", rows[1], rows[2], rows[3])
  mesh:setTexture(texture)
  g.setShader(shader)
  g.draw(mesh)
  g.setShader(previous)
  mesh:setTexture()
  return true
end

function Grid:release()
  if self.mesh then
    self.mesh:release()
    self.mesh = nil
  end
end

-- Callers borrow canvases until eviction or clear. Only misses at capacity
-- scan the keys, so a warm draw needs no new tables or list operations.
local Cache = {}
Cache.__index = Cache

function Surface2D.cache(capacity, paint)
  positiveInteger(capacity, "capacity")
  assert(type(paint) == "function", "expected a canvas factory")
  return setmetatable({
    capacity = capacity,
    paint = paint,
    entries = {},
    count = 0,
    tick = 0,
  }, Cache)
end

function Cache:clear()
  for key, entry in pairs(self.entries) do
    entry.canvas:release()
    self.entries[key] = nil
  end
  self.count = 0
  self.tick = 0
end

function Cache:get(key)
  assert(type(key) == "string", "expected a canvas key")
  local g = love.graphics
  local width, height = g.getDimensions()
  local scale = g.getDPIScale()
  if width ~= self.width or height ~= self.height or scale ~= self.scale then
    self:clear()
    self.width, self.height, self.scale = width, height, scale
  end
  local entry = self.entries[key]
  if not entry then
    -- Finish painting before evicting a good entry.
    local canvas = assert(self.paint(key), "expected a canvas")
    if self.count == self.capacity then
      local oldest, age = nil, math.huge
      for name, item in pairs(self.entries) do
        if item.tick < age then
          oldest, age = name, item.tick
        end
      end
      self.entries[oldest].canvas:release()
      self.entries[oldest] = nil
    else
      self.count = self.count + 1
    end
    entry = { canvas = canvas }
    self.entries[key] = entry
  end
  self.tick = self.tick + 1
  entry.tick = self.tick
  return entry.canvas
end

return Surface2D
