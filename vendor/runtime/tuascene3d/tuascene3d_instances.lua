-- A model owns its instance stream. Retain packed rows for range comparisons,
-- growth and bounds. The shared source mesh borrows attributes only at draw time.
local Instances = {}
local basic = { { "SceneInstanceOffset", "float", 3 } }
local terrain = { basic[1], { "SceneInstancePose", "float", 4 } }
local varied = { basic[1], terrain[2], { "SceneInstanceTint", "float", 3 } }

local function available(model)
  local sun = model.owner
  assert(sun and sun.world.solids and not sun.world.drawing, "instance is unavailable")
end

local function supported(model)
  for _, part in ipairs(model.parts) do
    assert(not part.foliage and not part.material.grass and not part.mesh.palette,
      "model offsets need regular daylight mesh parts")
  end
end

local function number(x)
  return type(x) == "number" and math.abs(x) <= 3.4028234e38
end

local function index(x)
  return number(x) and x >= 0 and x % 1 == 0
end

local function pack(p, style, strict)
  assert(type(p) == "table" and number(p.x) and number(p.y) and number(p.z), "expected finite x, y, z")
  if style == terrain then
    local h = p.heights
    assert(type(h) == "table" and number(h[1]) and number(h[2]) and number(h[3]) and number(h[4]),
      "expected four finite terrain heights")
    assert(p.yaw == nil and p.scale == nil and p.tint == nil and p.seed == nil,
      "terrain offsets cannot vary pose, tint or seed")
    return { p.x, p.y, p.z, h[1], h[2], h[3], h[4] }
  end
  assert(not strict or p.heights == nil, "reserve terrain offsets before supplying heights")
  if style == basic then
    assert(not strict or (p.yaw == nil and p.scale == nil and p.tint == nil and p.seed == nil),
      "reserve varied offsets before supplying instance attributes")
    return { p.x, p.y, p.z }
  end
  local yaw, scale, seed, tint = p.yaw, p.scale, p.seed, p.tint
  if yaw == nil then yaw = 0 end
  if scale == nil then scale = 1 end
  if seed == nil then seed = 0 end
  assert(number(yaw) and number(scale) and scale >= 1.1754944e-38 and number(seed),
    "expected finite yaw and seed and positive uniform scale")
  if tint == nil then
    tint = { 1, 1, 1 }
  else
    for i = 1, 3 do
      assert(type(tint) == "table" and number(tint[i]) and tint[i] >= 0 and tint[i] <= 1,
        "expected instance RGB tint in [0, 1]")
    end
  end
  return { p.x, p.y, p.z, math.cos(yaw), math.sin(yaw), scale, seed, tint[1], tint[2], tint[3] }
end

local function different(a, b)
  if not a then return true end
  for i = 1, #b do
    if a[i] ~= b[i] then return true end
  end
  return false
end

local function upload(model, stream, rows, first, style)
  if #rows == 0 then return end
  stream:setVertices(rows, first, #rows)
  model.writes = (model.writes or 0) + 1
  model.bytes = (model.bytes or 0) + #rows * (style == terrain and 28 or style == varied and 40 or 12)
end

local function allocate(model, capacity, style, rows)
  local stream = love.graphics.newMesh(style, capacity, "points", "dynamic")
  local ok, message = pcall(upload, model, stream, rows, 1, style)
  if not ok then
    stream:release()
    error(message, 0)
  end
  if model.stream then model.stream:release() end
  model.stream, model.capacity, model.offsetFormat = stream, capacity, style
  model.varied, model.terrainOffsets = style == varied, style == terrain
  model.allocations = (model.allocations or 0) + 1
  for _, part in ipairs(model.parts) do part.instances = model end
end

-- Refresh only touched blocks. Moving the outermost copy inward must also
-- shrink the fitted shadow volume, even after many edits to a large batch.
local blockSize = 64
local function bounds(model, first, last)
  local blocks, scales = model.blocks, model.scales
  local lo = math.floor((first - 1) / blockSize) + 1
  local hi = math.ceil(last / blockSize)
  local radius2, scale = 0, 1
  for block = 1, math.ceil(model.count / blockSize) do
    if block >= lo and block <= hi then
      local r, k = 0, 1
      for i = (block - 1) * blockSize + 1, math.min(block * blockSize, model.count) do
        local p = model.rows[i]
        local y = p[2]
        if model.terrainOffsets then
          y = math.max(math.abs(y + p[4]), math.abs(y + p[5]), math.abs(y + p[6]), math.abs(y + p[7]))
        end
        r = math.max(r, p[1]^2 + y^2 + p[3]^2)
        if model.varied then k = math.max(k, p[6]) end
      end
      blocks[block], scales[block] = r, k
    end
    radius2 = math.max(radius2, blocks[block])
    scale = math.max(scale, scales[block])
  end
  model.reach, model.maxScale = math.sqrt(radius2), scale
  model:_offsetsChanged()
end

function Instances:_clearOffsets()
  if not self.stream then return end
  self.stream:release()
  self.stream, self.capacity, self.count, self.varied = nil, nil, nil, nil
  self.offsetFormat, self.terrainOffsets = nil, nil
  self.rows, self.blocks, self.scales = nil, nil, nil
  self.reach, self.maxScale = nil, nil
  for _, part in ipairs(self.parts) do part.instances = nil end
end

local function reserve(self, capacity, style)
  available(self)
  supported(self)
  assert(index(capacity) and capacity > 0, "expected positive integer offset capacity")
  assert(not self.stream or style == self.offsetFormat, "clear offsets before changing format")
  if self.capacity and capacity <= self.capacity then return end
  allocate(self, capacity, style, self.rows or {})
  if not self.rows then
    self.rows, self.blocks, self.scales, self.count = {}, {}, {}, 0
    bounds(self, 1, 0)
  end
end

function Instances:reserveOffsets(capacity, style)
  assert(style == nil or type(style) == "boolean", "expected boolean varied flag")
  local format = style and varied or basic
  if style == nil and self.stream then format = self.offsetFormat end
  reserve(self, capacity, format)
end

function Instances:reserveTerrainOffsets(capacity)
  available(self)
  assert(self.owner.world:supportsTerrainOffsets(), "terrain offsets need instancing and GLSL 3 support")
  for _, part in ipairs(self.parts) do
    assert(part.mesh.hasRoot, "terrain offsets require a float2 VertexRoot on every mesh")
  end
  reserve(self, capacity, terrain)
end

function Instances:setOffsets(offsets)
  available(self)
  assert(type(offsets) == "table", "expected an array of model offsets")
  if #offsets == 0 then
    if self.stream then
      self:_clearOffsets()
      self:_offsetsChanged()
    end
    return
  end
  supported(self)
  local rows = {}
  local format = self.offsetFormat or basic
  for i = 1, #offsets do rows[i] = pack(offsets[i], format) end
  if not self.stream or self.capacity < #rows then
    allocate(self, #rows, format, rows)
  else
    upload(self, self.stream, rows, 1, self.offsetFormat)
  end
  self.rows, self.blocks, self.scales, self.count = rows, {}, {}, #rows
  bounds(self, 1, #rows)
end

function Instances:writeOffsets(first, offsets)
  available(self)
  assert(self.stream and type(offsets) == "table", "reserve offsets before writing a range")
  assert(index(first) and first > 0 and first <= #self.rows + 1, "offset range would leave a hole")
  local count = #offsets
  local last = first + count - 1
  assert(last <= self.capacity, "offset range exceeds capacity")
  -- Lua can stop at any hole when measuring a sparse table. Reject keys
  -- beyond that border before committing even the first row.
  for key in next, offsets do
    assert(index(key) and key > 0 and key <= count, "expected a dense offset range")
  end
  if count == 0 then return end
  local rows, changed = {}, false
  for i = 1, count do
    rows[i] = pack(offsets[i], self.offsetFormat, true)
    if different(self.rows[first + i - 1], rows[i]) then changed = true end
  end
  if changed then
    upload(self, self.stream, rows, first, self.offsetFormat)
    for i, row in ipairs(rows) do self.rows[first + i - 1] = row end
  elseif last <= self.count then
    return
  end
  first = math.min(first, self.count + 1)
  self.count = math.max(last, self.count)
  bounds(self, first, last)
end

function Instances:setOffsetCount(count)
  available(self)
  assert(self.stream and index(count) and count <= #self.rows, "expected an initialized offset count")
  if count == self.count then return end
  local first = math.min(count, self.count) + 1
  self.count = count
  bounds(self, first, count)
end

function Instances:offsetStats()
  available(self)
  return {
    capacity = self.capacity or 0,
    count = self.count or 0,
    allocations = self.allocations or 0,
    writes = self.writes or 0,
    bytes = self.bytes or 0,
  }
end

return Instances
