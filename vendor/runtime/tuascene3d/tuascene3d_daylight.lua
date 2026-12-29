-- Retained painted mesh lighting. The world owns render resources; instances borrow art.
local Daylight = {}
local unpack = table.unpack or unpack
local Sun = {}
Sun.__index = Sun
local Instance = require("tuascene3d_instances")
Instance.__index = Instance
local white = { 1, 1, 1 }
local noRim = { 0, 0, 0, 0 }
local noWind = { 0, 0, 0, 0 }
local noSpec = { 0, 0, 0 }
local redChannel = { 1, 0, 0 }
local noTiling = { 1, 0, 0 }
local noPaintArea = { 0, 0, 1, 1 }
local noMaterial = { 0, 0, 0, 0 }
local noEdge = { 0, 0 }
-- Shader values for the shadow filter; 0 turns shadow sampling off.
local FILTERS = { hard = 1, soft = 2 }

local function scalar(x)
  return type(x) == "number" and x == x and math.abs(x) < math.huge
end

local function xyz(p)
  assert(p and scalar(p.x) and scalar(p.y) and scalar(p.z), "expected finite x, y, z")
  return { p.x, p.y, p.z }
end

local function unit(x, y, z)
  local length = math.sqrt(x * x + y * y + z * z)
  assert(length > 0 and scalar(length), "expected a nonzero direction")
  return { x / length, y / length, z / length }
end

local function cross(a, b)
  return { a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1] }
end

-- The middle of a part's bounds in the world. A mesh keeps the middle of
-- its own bounds, which turns and scales with the model; a mesh without one
-- is bounded around its origin.
local function partCenter(model, part)
  local c, o = part.mesh.center, model.origin
  if model.varied or not c then
    return o
  end
  local k, q = model.scale, model.rotation
  local v = { c.x * k[1], c.y * k[2], c.z * k[3] }
  local t = cross(q, v)
  for j = 1, 3 do
    t[j] = t[j] + q[4] * v[j]
  end
  local u = cross(q, t)
  return { o[1] + v[1] + 2 * u[1], o[2] + v[2] + 2 * u[2], o[3] + v[3] + 2 * u[3] }
end

-- Per-copy yaw can swing an off-center mesh around the common origin.
-- Its extent already includes the maximum local wind displacement.
local function partRadius(model, mesh)
  local e, k = mesh.extent, model.scale
  local c = model.varied and mesh.center
  local x = (e.x + (c and math.abs(c.x) or 0)) * k[1]
  local y = (e.y + (c and math.abs(c.y) or 0)) * k[2]
  local z = (e.z + (c and math.abs(c.z) or 0)) * k[3]
  return math.sqrt(x*x + y*y + z*z) * (model.maxScale or 1) + (model.reach or 0)
end

local function castsShadow(model, part)
  return model.castShadow ~= false and not part.material.grass and part.material.castShadow ~= false
end

-- Only a model that draws into the shadow map makes the map stale.
local function casting(model)
  for _, part in ipairs(model.parts) do
    if castsShadow(model, part) then
      return true
    end
  end
  return false
end

local function shadowResolution(resolution)
  assert(scalar(resolution) and resolution >= 1 and resolution == math.floor(resolution),
    "expected positive integer shadow resolution")
  return resolution
end

function Sun:setDirection(rays)
  assert(self.world.solids and not self.world.drawing, "world is unavailable")
  local v = xyz(rays)
  local l = unit(-v[1], -v[2], -v[3])
  if self.light and self.light[1] == l[1] and self.light[2] == l[2] and self.light[3] == l[3] then
    return
  end
  self.light = l
  self.dirty = true
end

local function checkClouds(layer)
  assert(type(layer) == "table" and layer.image and layer.image.typeOf
    and layer.image:typeOf("Image"), "cloud shadows need an Image")
  local weights = layer.densityWeights
  if weights ~= nil then
    assert(type(weights) == "table" and #weights == 3
      and scalar(weights[1]) and scalar(weights[2]) and scalar(weights[3]),
      "cloud densityWeights need three finite numbers")
  end
  assert(scalar(layer.size) and layer.size >= 1e-6 and layer.size <= 1e9
    and scalar(layer.height), "cloud shadows need a positive size and finite height")
  assert((layer.x == nil or scalar(layer.x)) and (layer.z == nil or scalar(layer.z)),
    "cloud shadow offsets must be finite")
  assert(layer.strength == nil or (scalar(layer.strength) and layer.strength >= 0
    and layer.strength <= 1), "cloud strength must be in [0, 1]")
  assert(layer.softness == nil or (scalar(layer.softness) and layer.softness >= 0
    and layer.softness <= 1), "cloud softness must be in [0, 1]")
end

function Sun:setCloudShadows(layer)
  assert(self.world.solids and not self.world.drawing, "world is unavailable")
  if layer ~= nil then checkClouds(layer) end
  self.clouds = layer
end

local function bindClouds(self, shader)
  local layer = self.clouds
  local area, edge = self.cloudArea or {}, self.cloudEdge or {}
  self.cloudArea, self.cloudEdge = area, edge
  area[1], area[2] = layer.x or 0, layer.z or 0
  area[3], area[4] = layer.height, 1 / layer.size
  edge[1], edge[2] = layer.strength or 0.65, math.max(0.002, (layer.softness or 0.4) * 0.5)
  shader:send("cloudTexture", layer.image)
  shader:send("cloudArea", area)
  shader:send("cloudEdge", edge)
  shader:send("cloudWeights", layer.densityWeights or redChannel)
end

function Sun:setColor(color, intensity)
  assert(self.world.solids and not self.world.drawing, "world is unavailable")
  intensity = intensity or 1
  assert(scalar(intensity) and intensity >= 0, "invalid sun intensity")
  local result = {}
  for i = 1, 3 do
    assert(scalar(color[i]) and color[i] >= 0, "invalid sun color")
    result[i] = color[i] * intensity
  end
  self.color = result
end

-- A spot keeps its unit direction and the cosine of its cone's outer edge;
-- a plain point light gets an edge no direction falls outside. The shape
-- holds the cosine where the edge fade starts and the dither levels.
local function spotOf(light)
  if light.direction == nil then
    assert(light.angle == nil and light.softness == nil, "angle and softness need a spot direction")
    return { 0, 0, 0, -2 }, { -1 }
  end
  local d = xyz(light.direction)
  local direction = unit(d[1], d[2], d[3])
  local angle = light.angle or math.pi / 6
  local softness = light.softness or 0.25
  assert(scalar(angle) and angle > 0 and angle < math.pi, "spot angle must lie between 0 and pi")
  assert(scalar(softness) and softness >= 0 and softness <= 1, "spot softness must lie in [0, 1]")
  direction[4] = math.cos(angle)
  return direction, { math.cos(angle * (1 - softness)) }
end

function Sun:setPointLights(lights)
  assert(self.world.solids and not self.world.drawing, "world is unavailable")
  assert(type(lights) == "table" and #lights <= 4, "expected up to four point lights")
  local positions, colors, spots, shapes = {}, {}, {}, {}
  for i, light in ipairs(lights) do
    local p = xyz(light.position)
    local intensity = light.intensity or 1
    assert(scalar(light.range) and light.range > 0, "point light range must be positive")
    assert(scalar(intensity) and intensity >= 0, "invalid point light intensity")
    local color = {}
    for k = 1, 3 do
      assert(scalar(light.color[k]) and light.color[k] >= 0, "invalid point light color")
      color[k] = light.color[k] * intensity
    end
    local dither = light.dither or 0
    assert(
      dither == 0 or (scalar(dither) and dither == math.floor(dither) and dither >= 2 and dither <= 64),
      "point light dither must be an integer from 2 to 64"
    )
    p[4] = light.range
    local spot, shape = spotOf(light)
    shape[2] = dither
    positions[i], colors[i], spots[i], shapes[i] = p, color, spot, shape
  end
  self.pointPositions, self.pointColors = positions, colors
  self.pointSpots, self.pointShapes = spots, shapes
end

local presets = {
  off = { enabled = false, resolution = 512, filter = "hard" },
  handheld = { enabled = true, resolution = 512, filter = "hard" },
  balanced = { enabled = true, resolution = 1024, filter = "soft" },
  high = { enabled = true, resolution = 2048, filter = "soft" },
}

function Sun:setShadowPreset(name)
  local settings = assert(presets[name], "unknown shadow preset")
  self:setShadows(settings)
end

function Sun:setShadows(settings)
  assert(self.world.solids and not self.world.drawing, "world is unavailable")
  assert(type(settings) == "table", "expected shadow settings")
  local enabled, resolution, filter = settings.enabled, settings.resolution, settings.filter
  assert(enabled == nil or type(enabled) == "boolean", "shadow enabled must be a boolean")
  assert(filter == nil or FILTERS[filter], 'shadow filter must be "soft" or "hard"')
  if resolution ~= nil then
    shadowResolution(resolution)
  end
  if enabled ~= nil and enabled ~= self.shadowsEnabled then
    self.shadowsEnabled = enabled
    self.dirty = true
  end
  if resolution ~= nil and resolution ~= self.resolution then
    self.resolution = resolution
    self.dirty = true
  end
  -- The filter is a draw-time uniform, so it leaves the map valid.
  self.shadowFilter = filter or self.shadowFilter
end

function Sun:getShadows()
  return { enabled = self.shadowsEnabled, resolution = self.resolution, filter = self.shadowFilter }
end

function Sun:filterValue()
  return self.shadowsEnabled and FILTERS[self.shadowFilter] or 0
end

function Daylight.attach(world, resolution, fogSource, bindFog)
  local sun = setmetatable({ world = world, models = {}, color = white, shadowUpdates = 0 }, Sun)
  sun.fogSource, sun.bindFog = fogSource, bindFog
  sun.resolution = shadowResolution(resolution or 1024)
  sun.shadowsEnabled, sun.shadowFilter = true, "soft"
  sun.right, sun.up, sun.low, sun.span = { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 0 }, { 1, 1, 1 }
  sun:setDirection({ x = -0.35, y = -0.85, z = 0.4 })
  world.sun = sun
end

local function quaternion(pose)
  assert(
    scalar(pose.yaw or 0) and scalar(pose.pitch or 0) and scalar(pose.roll or 0),
    "expected finite model angles"
  )
  local y, p, r = (pose.yaw or 0) / 2, (pose.pitch or 0) / 2, (pose.roll or 0) / 2
  local sy, cy, sp, cp, sr, cr =
    math.sin(y), math.cos(y), math.sin(p), math.cos(p), math.sin(r), math.cos(r)
  return {
    cy * sp * cr + sy * cp * sr,
    sy * cp * cr - cy * sp * sr,
    cy * cp * sr - sy * sp * cr,
    cy * cp * cr + sy * sp * sr,
  }
end

-- Bake one traveling phase on the CPU so every material sees the same
-- wave, independent of mesh origin, instance order and the render clock.
local function windNumber(value, default)
  if value == nil then return default end
  assert(scalar(value), "expected finite wind setting")
  return value
end

local tau = 2 * math.pi
local function sampleWind(part)
  local w = part.wind
  assert(type(w) == "table" and scalar(w.time) and scalar(w.x) and scalar(w.z),
    "wind needs finite time, x and z")
  local spacing = windNumber(w.wavelength, 24)
  local speed = windNumber(w.speed, 4)
  local phase = windNumber(w.phase, 0)
  local gusts = windNumber(w.gusts, 1)
  local contrast = windNumber(w.contrast, 0.2)
  assert(spacing > 0 and gusts >= 0 and gusts <= 1 and contrast >= 0 and contrast <= 1,
    "wind needs positive wavelength and gusts and contrast in [0, 1]")
  local k = tau / spacing
  phase = (phase + w.time * speed * k) % tau
  assert(scalar(phase) and k >= 1e-30 and k <= 1e30, "wind phase out of range")
  local x, z = w.x, w.z
  local m = math.max(math.abs(x), math.abs(z))
  if m > 0 then
    x, z = x / m, z / m
    local length = math.sqrt(x*x + z*z)
    x, z = x / length, z / length
  else
    gusts = 0
  end
  local wave, look = part.wave, part.look
  local changed = wave[1] ~= x or wave[2] ~= z or wave[3] ~= phase or wave[4] ~= k or look[1] ~= gusts
  wave[1], wave[2], wave[3], wave[4] = x, z, phase, k
  look[1], look[2] = gusts, contrast
  return changed
end

local function checkBendMap(map)
  assert(type(map) == "table" and scalar(map.x) and scalar(map.z) and scalar(map.size)
    and map.size >= 1e-6 and map.size <= 1e9 and (map.active == nil or type(map.active) == "boolean"),
    "bendMap needs finite x and z, a positive size and optional active flag")
  assert(map.image and map.image.typeOf and map.image:typeOf("Image"), "bendMap needs an Image")
end

local function checkColorMap(map, root)
  assert(type(map) == "table" and scalar(map.x) and scalar(map.z) and scalar(map.size)
    and map.size >= 1e-6 and map.size <= 1e9, "color map needs finite x and z and a positive size")
  assert(map.strength == nil or (scalar(map.strength) and map.strength >= 0 and map.strength <= 1),
    "color map strength must be in [0, 1]")
  if root then
    assert(scalar(map.height) and map.height >= 1e-6 and map.height <= 1e9,
      "rootBlend needs a positive height")
  else
    assert(map.gain == nil or (scalar(map.gain) and map.gain >= 0 and map.gain <= 8),
      "tintMap gain must be in [0, 8]")
  end
  assert(map.image and map.image.typeOf and map.image:typeOf("Image"), "color map needs an Image")
end

local function retainMap(maps, map)
  maps = maps or {}
  maps[map] = (maps[map] or 0) + 1
  return maps
end

local function dropMap(maps, map)
  local refs = maps[map] - 1
  maps[map] = refs > 0 and refs or nil
  if next(maps) then return maps end
end

function Sun:add(asset, pose, overrides)
  assert(self.world.solids and not self.world.drawing, "world is unavailable")
  local parts = asset.parts or asset.meshes
  assert(parts and #parts > 0, "expected a model with mesh parts")
  local model = setmetatable({ owner = self, parts = {} }, Instance)
  for i, part in ipairs(parts) do
    local mesh = part.mesh or part
    assert(mesh.buffer and mesh.extent, "expected a live Scene3D mesh")
    local material = overrides and overrides[i] or part.material or {}
    assert(not mesh.sway or not (material.foliage or material.grass), "mesh sway needs a regular daylight material")
    local cull = material.cull
    assert(cull == nil or cull == "none" or cull == "front" or cull == "back", "invalid material cull mode")
    assert(not material.foliage or not cull or cull == "none", "camera-facing foliage must be two-sided")
    local foliage
    if material.foliage then
      foliage = {}
      -- Frame validates the foliage metatable, so copy once per instance.
      for key, value in pairs(material.foliage) do
        foliage[key] = value
      end
      setmetatable(foliage, getmetatable(material.foliage))
    end
    local item = { mesh = mesh, material = material, foliage = foliage, cull = cull or "none" }
    if material.normalMap ~= nil or material.occlusionMap ~= nil or material.normalStrength ~= nil then
      assert(not foliage and not material.grass and not mesh.ground, "surface maps need a regular daylight mesh with UVs")
      local normal, occlusion = material.normalMap, material.occlusionMap
      assert(normal == nil or (type(normal) == "userdata" and normal:typeOf("Image")), "normalMap needs an Image")
      assert(occlusion == nil or (type(occlusion) == "userdata" and occlusion:typeOf("Image")), "occlusionMap needs an Image")
      local strength = material.normalStrength
      assert(strength == nil or (normal and scalar(strength) and strength >= 0),
        "normalStrength needs a normalMap and a finite nonnegative value")
      item.normalMap, item.occlusionMap = normal, occlusion
      item.surface = normal and (occlusion and "both" or "normal") or "occlusion"
    end
    if material.wind ~= nil then
      assert(not foliage and not material.grass, "world wind needs a regular daylight material")
      item.wind, item.wave, item.look = material.wind, {}, {}
      sampleWind(item)
    end
    if material.tintMap ~= nil then
      assert(not foliage and not material.grass, "tintMap needs a regular daylight material")
      checkColorMap(material.tintMap)
      item.tintMap = material.tintMap
    end
    if material.rootBlend ~= nil then
      assert(not foliage and not material.grass, "rootBlend needs a regular daylight material")
      checkColorMap(material.rootBlend, true)
      item.rootBlend = material.rootBlend
    end
    if material.bendBySway ~= nil then
      assert(type(material.bendBySway) == "boolean" and (not material.bendBySway or material.bendMap),
        "bendBySway needs a boolean and a bendMap when enabled")
      item.bendBySway = material.bendBySway
    end
    if material.bendMap ~= nil then
      assert(not foliage and not material.grass and material.castShadow == false,
        "bendMap needs a regular daylight material with castShadow = false")
      checkBendMap(material.bendMap)
      item.bendMap = material.bendMap
    end
    model.parts[i] = item
  end
  model:setTransform(pose)
  for _, part in ipairs(model.parts) do
    if part.mesh.detailTexture then self.detailCount = (self.detailCount or 0) + 1 end
    if part.wind then self.windCount = (self.windCount or 0) + 1 end
    if part.tintMap then self.tintMaps = retainMap(self.tintMaps, part.tintMap) end
    if part.rootBlend then self.rootMaps = retainMap(self.rootMaps, part.rootBlend) end
    if part.bendMap then
      self.bendParts = self.bendParts or {}
      self.bendParts[part] = part.bendMap
    end
    if part.mesh.sway or part.wind then
      self.swayParts = self.swayParts or {}
      self.swayParts[part] = model
    end
  end
  self.models[#self.models + 1] = model
  return model
end

function Instance:setTransform(pose)
  local sun = self.owner
  assert(sun and sun.world.solids and not sun.world.drawing, "instance is unavailable")
  local p = xyz(pose.position)
  local scale = xyz(pose.scale or { x = 1, y = 1, z = 1 })
  assert(math.min(scale[1], scale[2], scale[3]) > 0, "expected positive model scale")
  local previous = self.pose
  local yaw, pitch, roll = pose.yaw or 0, pose.pitch or 0, pose.roll or 0
  if previous and previous.yaw == yaw and previous.pitch == pitch and previous.roll == roll
    and self.origin[1] == p[1] and self.origin[2] == p[2] and self.origin[3] == p[3]
    and self.scale[1] == scale[1] and self.scale[2] == scale[2] and self.scale[3] == scale[3] then
    return
  end
  self.rotation = quaternion(pose)
  self.origin = p
  self.scale = scale
  self.pose = {
    position = { x = p[1], y = p[2], z = p[3] },
    scale = { x = scale[1], y = scale[2], z = scale[3] },
    yaw = yaw,
    pitch = pitch,
    roll = roll,
  }
  if casting(self) then
    sun.dirty = true
  end
end

function Instance:setPosition(position)
  local sun = self.owner
  assert(sun and sun.world.solids and not sun.world.drawing, "instance is unavailable")
  local p = xyz(position)
  if p[1] == self.origin[1] and p[2] == self.origin[2] and p[3] == self.origin[3] then
    return
  end
  self.origin = p
  self.pose.position = { x = p[1], y = p[2], z = p[3] }
  if casting(self) then
    sun.dirty = true
  end
end

function Instance:setCastShadow(enabled)
  local sun = self.owner
  assert(sun and sun.world.solids and not sun.world.drawing, "instance is unavailable")
  assert(type(enabled) == "boolean", "expected a boolean")
  if (self.castShadow ~= false) == enabled then
    return
  end
  local before = casting(self)
  self.castShadow = enabled
  if before or casting(self) then
    sun.dirty = true
  end
end

function Instance:_offsetsChanged()
  if casting(self) then self.owner.dirty = true end
end

function Sun:remove(model)
  assert(model.owner == self and not self.world.drawing, "foreign or removed instance")
  for i, item in ipairs(self.models) do
    if item == model then
      model:_clearOffsets()
      table.remove(self.models, i)
      for _, part in ipairs(model.parts) do
        if part.mesh.detailTexture then self.detailCount = self.detailCount - 1 end
        if part.wind then self.windCount = self.windCount - 1 end
        if part.tintMap then self.tintMaps = dropMap(self.tintMaps, part.tintMap) end
        if part.rootBlend then self.rootMaps = dropMap(self.rootMaps, part.rootBlend) end
        if part.bendMap then
          self.bendParts[part] = nil
          if not next(self.bendParts) then self.bendParts = nil end
        end
        if self.swayParts then self.swayParts[part] = nil end
      end
      if self.swayParts and not next(self.swayParts) then self.swayParts = nil end
      model.owner = nil
      if casting(model) then
        self.dirty = true
      end
      return
    end
  end
end

function Sun:foliage(frame, seconds)
  for _, model in ipairs(self.models) do
    for _, part in ipairs(model.parts) do
      if part.foliage then
        part.foliage.light = self.light
        part.foliage.sunColor = self.color
        frame:foliage(part.mesh, model.pose, part.foliage, seconds)
      end
    end
  end
end

local function fit(sun)
  local l = sun.light
  local right = math.abs(l[2]) < 0.99 and unit(l[3], 0, -l[1]) or unit(0, -l[3], l[2])
  local up = cross(right, l)
  local basis = { right, up, l }
  local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
  for _, handle in ipairs(sun.world.visible) do
    local solid = sun.world.solids[handle.index]
    for _, p in ipairs(solid.bounds or solid.corners) do
      for i, a in ipairs(basis) do
        local center = p.x * a[1] + p.y * a[2] + p.z * a[3]
        lo[i] = math.min(lo[i], center - 0.1)
        hi[i] = math.max(hi[i], center + 0.1)
      end
    end
  end
  for _, model in ipairs(sun.models) do
    -- Project rigid bounds in model space. Camera-facing foliage keeps a rotation-independent radius.
    local q = model.rotation
    local inverse = { -q[1], -q[2], -q[3] }
    local localAxes = {}
    for i, axis in ipairs(basis) do
      local t = cross(inverse, axis)
      local u = cross(inverse, t)
      localAxes[i] = {}
      for j = 1, 3 do
        localAxes[i][j] = math.abs(axis[j] + 2 * (q[4] * t[j] + u[j]))
      end
    end
    for _, part in ipairs(model.parts) do
      if model.count ~= 0 and castsShadow(model, part) then
        local e, k = part.mesh.extent, model.scale
        local radius = partRadius(model, part.mesh) + 0.1
        local p = partCenter(model, part)
        for i, a in ipairs(basis) do
          local center = p[1] * a[1] + p[2] * a[2] + p[3] * a[3]
          local axis = localAxes[i]
          local half = (part.foliage or model.varied or (part.wind and part.mesh.sway)) and radius
            or axis[1] * e.x * k[1] + axis[2] * e.y * k[2] + axis[3] * e.z * k[3] + 0.1 + (model.reach or 0)
          lo[i] = math.min(lo[i], center - half)
          hi[i] = math.max(hi[i], center + half)
        end
      end
    end
  end
  if lo[1] == math.huge then
    return right, up, { 0, 0, 0 }, { 1, 1, 1 }
  end
  return right, up, lo, { hi[1] - lo[1], hi[2] - lo[2], hi[3] - lo[3] }
end

local function transform(shader, model)
  shader:send("origin", model.origin)
  shader:send("rotation", model.rotation)
  shader:send("scale", model.scale)
end

local shared = [[
extern highp vec3 shadowRight, shadowUp, sun, shadowLow, shadowSpan;
highp vec3 sunSpace(highp vec3 point) {
    highp vec3 p = vec3(dot(point,shadowRight), dot(point,shadowUp), dot(point,sun));
    p = (p-shadowLow)/shadowSpan;
    return vec3(p.x, p.y, 1.-p.z);
}
]]

-- Use the same local deformation in the visible and shadow passes. Amplitudes
-- are maxima, so the asset can supply a single conservative extent.
local sway = [[
#ifdef VERTEX
attribute vec3 SceneInstanceOffset;
extern bool useInstanceOffsets, useInstanceStyle;
#ifdef SCENE_TERRAIN
extern bool useTerrainOffsets;
attribute highp vec2 VertexRoot;
#endif
attribute vec4 SceneInstancePose;
vec3 instanceRotation(vec3 p) {
    if (!useInstanceStyle) return p;
    vec2 cs = SceneInstancePose.xy;
    return vec3(cs.x*p.x + cs.y*p.z, p.y, cs.x*p.z - cs.y*p.x);
}
vec3 instancePosition(vec3 p) {
#ifdef SCENE_TERRAIN
    if (useTerrainOffsets) {
        // Match the heightfield B-C diagonal. Every vertex of a tuft has
        // the same anchor, independent of the current wind pose.
        highp vec2 uv = clamp(VertexRoot, 0., 1.);
        highp float d = max(uv.x + uv.y - 1., 0.);
        p.y += dot(SceneInstancePose, vec4(max(1.-uv.x-uv.y, 0.), uv.x-d, uv.y-d, d));
    }
#endif
    return useInstanceStyle ? instanceRotation(p) * SceneInstancePose.z : p;
}
vec3 instanceOffset() { return useInstanceOffsets ? SceneInstanceOffset : vec3(0.); }
attribute vec4 VertexSway;
attribute float VertexFlutter;
extern bool swayEnabled;
extern highp vec4 swayControls;
float swayWave(vec3 p, vec3 originWS, float push, float gusts) {
    float t = swayControls.x;
    float offset = dot(originWS.xz, vec2(.53, .37));
    if (useInstanceStyle) offset += SceneInstancePose.w;
    float branch = VertexSway.w + offset;
    float wave = .78 * sin(t * 1.65 + VertexSway.z + offset)
               + .22 * sin(t * 4.37 + branch);
    if (swayControls.z > 0.0) {
        wave = mix(wave, sin(t * 3.13 - branch * 1.71), .28 * swayControls.z);
    }
    // Each layer trades part of the previous wave for another bounded signal.
    if (gusts > 0.0) {
        if (push < 0.) {
            vec2 wind = VertexSway.xy / max(length(VertexSway.xy), .000001);
            float front = .5 + .5 * sin(t * 1.09 - dot(p.xz + originWS.xz, wind) * .48);
            push = front * front * front;
        }
        wave = mix(wave, .38 * wave + .62 * push, gusts);
    }
    if (swayControls.w > 0.0) {
        float leaf = sin(t * 13.7 + branch * 4.0 + wave);
        wave = mix(wave, leaf, .075 * swayControls.w * clamp(VertexFlutter, 0.0, 1.0));
    }
    return wave;
}
vec3 swayPosition(vec3 p, vec3 originWS) {
    if (swayEnabled) p.xz += VertexSway.xy * swayWave(p, originWS, -1., swayControls.y);
    return p;
}
#ifdef SCENE_WIND
extern highp vec4 windWave;
extern vec2 windLook;
// Sample the resting world position once. Use the same crest for light
// and movement, before camera curvature and independently of the sun.
vec3 worldWind(vec3 point, vec3 originWS, vec3 scale, out float light) {
    vec2 axis = windWave.xy;
    highp vec2 q = point.xz * windWave.w;
    float across = dot(q, vec2(-axis.y, axis.x));
    float phase = windWave.z - dot(q, axis) + .65 * sin(across * .73);
    float front = .5 + .5 * sin(phase);
    float push = front * front * front;
    light = (push - .3125) * windLook.y * windLook.x;
    if (swayEnabled) {
        float wave = swayWave(point, originWS, push, windLook.x);
        float size = min(scale.x, min(scale.y, scale.z));
        if (useInstanceStyle) size *= SceneInstancePose.z;
        point.xz += axis * (length(VertexSway.xy) * size * wave);
    }
    return point;
}
#endif
#endif
]]

local depth = sway .. [[
extern highp vec3 origin, scale;
extern highp vec4 rotation;
extern highp float resolution, cardMode, cardSize, cardOffset, cutoff;
extern bool flipV, masked;
extern Image mask;
varying highp float distanceToSun;
#ifdef VERTEX
attribute vec3 VertexNormal;
vec3 rotated(vec3 p) { return p+2.*cross(rotation.xyz,cross(rotation.xyz,p)+rotation.w*p); }
vec4 position(mat4 projection, vec4 vertex) {
    bool blowing = windWave.w > 0. && swayEnabled;
    vec3 p = (blowing ? vertex.xyz : swayPosition(vertex.xyz, origin + instanceOffset())) * scale;
    vec3 n = normalize(VertexNormal);
    if (cardMode > 1.5) {
        vec3 v = (p + n*cardOffset)*cardSize;
        p = shadowRight*v.x-shadowUp*v.y+sun*v.z;
    } else {
        p = rotated(p);
        if (cardMode > .5) {
            vec2 d = 2.*VertexTexCoord.xy-1.;
            if (!flipV) d.y = -d.y;
            d /= max(length(d),.0001);
            p += cardSize*(shadowRight*d.x*scale.x-shadowUp*d.y*scale.y)+rotated(n*scale)*cardOffset;
        }
    }
    vec3 point = origin + instanceOffset() + instancePosition(p);
    float unused;
    if (blowing) point = worldWind(point, origin + instanceOffset(), scale, unused);
    vec3 coord = sunSpace(point);
    distanceToSun = coord.z;
    vec4 clip = projection * vec4(coord.xy * resolution, 0., 1.);
    clip.z = coord.z*2.-1.;
    return clip;
}
#endif
#ifdef PIXEL
vec4 effect(vec4 color, Image base, vec2 uv, vec2 screen) {
    if (masked && Texel(mask, vec2(uv.x,flipV ? 1.-uv.y : uv.y)).a < cutoff) discard;
    highp float value = clamp(distanceToSun, 0., .99999)*255.;
    return vec4(floor(value)/255., fract(value), 0., 1.);
}
#endif
]]

local reception = [[
// 0 skips shadows, 1 compares the nearest texel and 2 blends four.
extern float shadowFilter;
float geometryLight(highp vec3 pointWS, highp vec3 normal) {
    if (shadowFilter < .5) return 1.;
    highp float texel = max(shadowSpan.x,shadowSpan.y)/resolution;
    highp vec3 coord = sunSpace(pointWS + sun*.008 + normal*texel*.7);
    if (any(lessThan(coord,vec3(0.))) || any(greaterThan(coord.xy,vec2(1.)))) return 1.;
    // Extrapolate the receiving surface to the sampled texel center.
    highp float facing = dot(normal, sun);
    highp float denom = (facing < 0. ? -1. : 1.) * max(abs(facing), .2);
    highp vec2 slope = vec2(dot(normal, shadowRight), dot(normal, shadowUp))
        * shadowSpan.xy / (denom * shadowSpan.z);
    highp vec2 pixel = coord.xy * resolution - .5;
    highp vec2 first = (floor(pixel) + .5) / resolution;
    highp vec2 fraction = fract(pixel);
    if (shadowFilter < 1.5) {
        highp vec2 uv = first + step(.5, fraction) / resolution;
        highp vec2 depth = Texel(shadowMap, uv).rg;
        highp float receiver = min(.99999, coord.z + dot(uv - coord.xy, slope));
        return step(receiver, depth.x + depth.y / 255.);
    }
    highp float lit = 0.;
    for (int y = 0; y < 2; y++) {
        for (int x = 0; x < 2; x++) {
            highp vec2 corner = vec2(float(x), float(y));
            highp vec2 weights = mix(1. - fraction, fraction, corner);
            highp vec2 uv = first + corner / resolution;
            highp vec2 depth = Texel(shadowMap, uv).rg;
            highp float receiver = min(.99999, coord.z + dot(uv - coord.xy, slope));
            lit += weights.x * weights.y * step(receiver, depth.x + depth.y / 255.);
        }
    }
    return lit;
}
#ifdef SCENE_CLOUDS
extern Image cloudTexture;
extern highp vec4 cloudArea;
extern vec2 cloudEdge;
extern vec3 cloudWeights;
#endif
float sunlight(highp vec3 pointWS, highp vec3 normal) {
    float light = geometryLight(pointWS, normal);
#ifdef SCENE_CLOUDS
    // Intersect the light ray with the moving plane above the world.
    if (sun.y > .001 && pointWS.y < cloudArea.z && cloudEdge.x > 0.) {
        highp vec2 hit = pointWS.xz + sun.xz * ((cloudArea.z - pointWS.y) / sun.y);
        vec3 fields = Texel(cloudTexture, (hit - cloudArea.xy) * cloudArea.w).rgb;
        float density = dot(fields, cloudWeights);
        light *= 1. - cloudEdge.x * smoothstep(.5 - cloudEdge.y, .5 + cloudEdge.y, density);
    }
#endif
    return light;
}
]]
local lit = sway .. [[
#ifdef SCENE_DETAIL
varying highp vec3 detailUV;
#ifdef VERTEX
attribute vec3 VertexDetail;
#endif
#ifdef PIXEL
extern Image detailImage;
extern bool detailEnabled;
#endif
#endif
extern highp vec3 eye, rightAxis, upAxis, forwardAxis, curve;
extern highp vec3 origin, scale;
extern highp vec4 rotation;
extern highp vec2 center, pixelScale;
extern highp float perspective, orthoFar, nearPlane, time;
// GLES gives the two stages different default precision. Match shared declarations.
extern highp vec2 wind;
extern bool grass;
varying highp vec3 normalWS, pointWS;
varying highp vec3 instanceTint;
#ifdef SCENE_ROOT_BLEND
varying highp vec4 rootPaint;
#endif
#ifdef VERTEX
attribute vec3 SceneInstanceTint;
attribute vec3 VertexNormal;
#ifdef SCENE_ROOT_BLEND
extern Image rootTexture;
extern highp vec4 rootArea;
extern float rootStrength;
#endif
#ifdef SCENE_TINT
extern Image tintTexture;
extern highp vec4 tintArea;
extern float tintGain;
#endif
#ifdef SCENE_BEND
extern Image bendTexture;
extern highp vec4 bendArea;
#endif
vec3 rotateVector(vec3 v) {
    return v + 2.0 * cross(rotation.xyz, cross(rotation.xyz, v) + rotation.w * v);
}
vec4 position(mat4 projection, vec4 vertex) {
#ifdef SCENE_DETAIL
    detailUV = VertexDetail;
#endif
    instanceTint = useInstanceStyle ? SceneInstanceTint : vec3(1.);
    vec3 base = origin + instanceOffset();
#ifdef SCENE_ROOT_BLEND
    rootPaint = vec4(0.);
    if (rootArea.z > 0.) {
        vec3 rest = base + instancePosition(rotateVector(vertex.xyz * scale));
        vec2 delta = (rest.xz - rootArea.xy) * rootArea.z;
        if (max(abs(delta.x), abs(delta.y)) <= .5) {
            // Interpolate signed weight before clamping so even a single
            // triangle finishes the fade at the requested local height.
            float weight = rootStrength * (1. - max(vertex.y, 0.) * rootArea.w);
            rootPaint = vec4(Texel(rootTexture, delta + .5).rgb, weight);
        }
    }
#endif
#ifdef SCENE_TINT
    if (tintArea.w > 0.) {
        vec3 rest = base + instancePosition(rotateVector(vertex.xyz * scale));
        vec2 delta = (rest.xz - tintArea.xy) * tintArea.z;
        if (max(abs(delta.x), abs(delta.y)) <= .5) {
            vec4 pigment = Texel(tintTexture, delta + .5);
            instanceTint *= mix(vec3(1.), pigment.rgb * tintGain, pigment.a * tintArea.w);
        }
    }
#endif
#ifdef SCENE_WIND
    if (windWave.w > 0.) {
        float light;
        vec3 rest = base + instancePosition(rotateVector(vertex.xyz * scale));
        pointWS = worldWind(rest, base, scale, light);
        instanceTint *= vec3(1.) + vec3(1.25, .93, .45) * light;
    } else
#endif
    {
        vec3 p = rotateVector(swayPosition(vertex.xyz, base) * scale);
        pointWS = base + instancePosition(p);
    }
#ifdef SCENE_BEND
    // Sample at rest, before wind. The displacement is already weighted
    // by pressure so opposite directions can interpolate through zero.
    // The origin of a batch need not coincide with any one plant's roots.
    bool bySway = bendArea.w > 0.;
    float flex = bySway ? (swayEnabled ? length(VertexSway.xy) : 0.) : vertex.y;
    if (bendArea.z > 0. && flex > 0.) {
        vec3 rest = base + instancePosition(rotateVector(vertex.xyz * scale));
        vec2 delta = abs(rest.xz - bendArea.xy) * bendArea.z;
        float edge = max(delta.x,delta.y);
        if (edge < .5) {
            vec3 mark = Texel(bendTexture, fract(rest.xz * bendArea.z)).rgb;
            float fade = 1. - smoothstep(.44,.5,edge);
            vec2 push = (mark.rg * 255. - 128.) / 127.;
            push *= min(1.,mark.b / max(.0001,length(push)));
            float pressure = mark.b * fade;
            float lever = flex * min(scale.x,min(scale.y,scale.z));
            if (useInstanceStyle) lever *= SceneInstancePose.z;
            pointWS = mix(pointWS,rest,pressure);
            pointWS.xz += push * ((bySway ? 2. : .86) * lever * fade);
            if (!bySway) pointWS.y -= .78 * lever * pressure;
            instanceTint *= 1. - .26 * pressure;
        }
    }
#endif
    normalWS = instanceRotation(rotateVector(VertexNormal / scale));
    if (grass) {
        float height = clamp(VertexTexCoord.y, 0.0, 1.0);
        float phase = dot(pointWS.xz, vec2(.7, .55)) + time * wind.y * 6.;
        pointWS.x += .5 * wind.x * sin(phase) * height * height;
    }
    // The world's curve lowers where the point is drawn; its lighting and
    // shadow stay on the flat world.
    highp vec2 away = pointWS.xz - curve.xy;
    vec3 delta = pointWS - vec3(0., curve.z * dot(away, away), 0.) - eye;
    float depth = dot(delta, forwardAxis);
    float w = mix(1.,depth,perspective);
    vec2 screen = center * w + pixelScale * vec2(dot(delta,rightAxis), -dot(delta,upAxis));
    vec4 clip = projection * vec4(screen, 0., w);
    clip.z = mix(2.*depth/orthoFar-1.,depth-2.*nearPlane,perspective);
    return clip;
}
#endif
#ifdef PIXEL
extern Image ramp, shadowMap;
extern float resolution;
]] .. reception .. [[
#ifdef POINT_COUNT
extern highp vec4 pointPositions[POINT_COUNT];
extern vec3 pointColors[POINT_COUNT];
// A spot's direction and outer edge cosine, then where its edge fade starts
// and how many dither levels its falloff steps through.
extern vec4 pointSpots[POINT_COUNT];
extern vec2 pointShapes[POINT_COUNT];
// An ordered 4x4 threshold for a pixel, each centered in its sixteenth of
// the range, so a full light stays full and an absent one stays dark.
float bayer2(vec2 a) {
    a = floor(a);
    return fract(dot(a, vec2(.5, a.y * .75)));
}
float bayer4(vec2 a) {
    return bayer2(.5 * a) * .25 + bayer2(a) + .03125;
}
vec3 localLight(vec3 n) {
    vec3 result = vec3(0.);
    for (int i = 0; i < POINT_COUNT; i++) {
        highp vec3 d = pointPositions[i].xyz - pointWS;
        highp float d2 = max(dot(d, d), .0001);
        vec3 l = d * inversesqrt(d2);
        float fade = max(0., 1. - d2 / (pointPositions[i].w * pointPositions[i].w));
        vec4 spot = pointSpots[i];
        float cone = clamp((dot(-l, spot.xyz) - spot.w) / max(pointShapes[i].x - spot.w, .0001), 0., 1.);
        // Dither steps a spot's cone edge, so its pool stays solid, or a
        // point light's fade toward its range.
        float isSpot = step(-1.5, spot.w);
        float shape = mix(fade * fade, cone * cone * (3. - 2. * cone), isSpot);
        float levels = pointShapes[i].y;
        if (levels > 0.) {
            shape = min(1., floor(shape * levels + bayer4(love_PixelCoord.xy)) / levels);
        }
        float reach = shape * mix(1., fade * fade, isSpot) / max(1., d2);
        result += pointColors[i] * max(dot(n, l), 0.) * reach;
    }
    return result;
}
#endif
#ifdef SCENE_FOG
#define fogOffset (pointWS - eye)
#define fogDepth dot(fogOffset, forwardAxis)
// CAMERA_FOG
#else
#define shadeFog(rgb, screen) (rgb)
#endif
extern vec3 sunColor, rimColor, specColor, spec;
extern vec4 rim;
extern float bias, cutoff;
// A ground mesh's palette keeps each facet's material code in its alpha, as
// 255 minus the code: the facet's texture tile, counted from 1 with 0 for
// none, plus 64 where materials and pixel paint may draw.
extern bool groundEnabled, groundPainted, groundMaterials;
extern Image groundTiles, groundPaint, groundMaterialMap, groundNoise;
// Tile count, then tiles per world unit across and down a tile.
extern highp vec3 groundTiling;
// The painted area's corner on X/Z in the mesh's own units, then one over
// its size. The material map covers the same area.
extern highp vec4 groundPaintArea;
// Each material's color and tile, then its rim color and the rim's width in
// the map's cover, 0 for none.
extern vec4 groundMaterialColors[3];
extern vec4 groundMaterialRims[3];
extern highp float groundTexels;
// The edge noise's scale, in its image per world unit, and how far it moves
// the cut.
extern highp vec2 groundEdge;
highp vec3 unrotated(highp vec3 v) {
    return v + 2.0 * cross(-rotation.xyz, cross(-rotation.xyz, v) + rotation.w * v);
}
vec3 tileColor(float tile, highp vec2 plane) {
    highp vec2 cell = fract(plane * groundTiling.yz);
    return Texel(groundTiles, vec2((tile - 1. + cell.x) / groundTiling.x, cell.y)).rgb;
}
// The material map's cover is read once for each texel of the textures, so
// material edges are crisp at the textures' scale. Smooth noise moves the
// cut from one half, so edges wander, and the material that covers a texel
// most takes it.
vec3 materialColor(vec3 rgb, highp vec2 ground, highp vec2 plane) {
    highp vec2 center = (floor(ground * groundTexels) + .5) / groundTexels;
    vec3 cover = Texel(groundMaterialMap, (center - groundPaintArea.xy) * groundPaintArea.zw).rgb;
    float total = cover.r + cover.g + cover.b;
    float cut = .5 + (Texel(groundNoise, center * groundEdge.x).r - .5) * groundEdge.y;
    if (total <= cut) return rgb;
    vec4 material = groundMaterialColors[0];
    vec4 rim = groundMaterialRims[0];
    if (cover.g > cover.r && cover.g >= cover.b) {
        material = groundMaterialColors[1];
        rim = groundMaterialRims[1];
    } else if (cover.b > cover.r && cover.b > cover.g) {
        material = groundMaterialColors[2];
        rim = groundMaterialRims[2];
    }
    vec3 color = total < cut + rim.a ? rim.rgb : material.rgb;
    if (material.a > .5) color *= tileColor(material.a, plane);
    return color;
}
vec3 groundColor(vec4 texel, vec3 normal) {
    float code = 255. - floor(texel.a * 255. + .5);
    float tile = mod(code, 64.);
    // The mesh's own coordinates, so the pattern moves with the model.
    highp vec3 local = unrotated(pointWS - origin) / scale;
    // Gentle ground takes its texture from above, and steep ground from the
    // side it faces most, so a texture never stretches far.
    vec3 facing = abs(unrotated(normal));
    highp vec2 plane = facing.y >= max(facing.x, facing.z) ? local.xz
        : vec2(facing.x >= facing.z ? local.z : local.x, -local.y);
    vec3 rgb = texel.rgb;
    if (tile > .5) rgb *= tileColor(tile, plane);
    if (code >= 64.) {
        if (groundMaterials) rgb = materialColor(rgb, local.xz, plane);
        if (groundPainted) {
            vec4 paint = Texel(groundPaint, (local.xz - groundPaintArea.xy) * groundPaintArea.zw);
            if (paint.a >= .5) rgb = paint.rgb;
        }
    }
    return rgb;
}
float pixelWidth(float value) {
#if !defined(GL_ES) || __VERSION__ >= 300 || defined(GL_OES_standard_derivatives)
    return .5 * fwidth(value);
#else
    return 0.;
#endif
}
#ifdef SCENE_NORMAL_MAP
extern Image surfaceNormal;
extern float normalStrength;
// Differentiate before any discard. Build an orthonormal frame from the
// deformed triangle, preserving mirrored UVs and non-uniform scale.
vec3 surfaceDirection(vec3 n, vec2 uv) {
#if !defined(GL_ES) || __VERSION__ >= 300 || defined(GL_OES_standard_derivatives)
    highp vec3 dx = dFdx(pointWS), dy = dFdy(pointWS);
    highp vec2 u = dFdx(uv), v = dFdy(uv);
    highp float determinantUV = u.x*v.y-u.y*v.x;
    highp vec3 t = (dx*v.y-dy*u.y)*sign(determinantUV);
    highp vec3 alongV = (dy*u.x-dx*v.x)*sign(determinantUV);
    t -= n*dot(t,n);
    highp vec3 b = cross(n,t);
    highp float orientation = sign(dot(b,alongV));
    vec3 sampleN = Texel(surfaceNormal, uv).rgb*2.-1.;
    // The two center codes of an 8-bit channel straddle zero.
    if (orientation == 0. || normalStrength == 0. || all(lessThan(abs(sampleN.xy),vec2(.004)))) return n;
    vec3 slope = normalize(t)*sampleN.x-normalize(b)*(orientation*sampleN.y);
    return normalize(n*max(.001,sampleN.z)+slope*normalStrength);
#else
    return n;
#endif
}
#endif
#ifdef SCENE_OCCLUSION_MAP
extern Image surfaceOcclusion;
#endif
vec4 effect(vec4 color, Image base, vec2 uv, vec2 screen) {
    vec3 geometric = normalize(normalWS);
    vec3 n = geometric;
#ifdef SCENE_NORMAL_MAP
    n = surfaceDirection(geometric, uv);
#endif
#ifdef SCENE_OCCLUSION_MAP
    float occlusion = Texel(surfaceOcclusion, uv).r;
#endif
    float lit = dot(n, sun);
    vec4 albedo = Texel(base, grass ? vec2(uv.x,1.-uv.y) : uv);
#ifdef SCENE_DETAIL
    if (detailEnabled) {
        vec4 layer = Texel(detailImage, detailUV.xy);
        albedo.rgb = mix(albedo.rgb, layer.rgb, layer.a * clamp(detailUV.z, 0., 1.));
    }
#endif
    if (groundEnabled) albedo = vec4(groundColor(albedo, n), 1.);
    else if (albedo.a < cutoff) discard;
#ifdef SCENE_ROOT_BLEND
    albedo.rgb = mix(albedo.rgb, rootPaint.rgb, max(rootPaint.a, 0.));
#endif
    float visibility = sunlight(pointWS,geometric);
    if (grass) {
        vec3 blade = Texel(ramp, vec2(uv.y, .5)).rgb;
        vec3 rgb = blade * (.72 + .28 * max(lit,0.)) * sunColor * mix(vec3(.55,.63,.72),vec3(1.),visibility);
        return vec4(shadeFog(rgb, screen), 1.);
    }
    // A face turned from the sun shadows itself. Sampling the map there
    // only finds the face's own depth and draws stripes, so fade to full
    // shadow across the terminator instead.
    visibility *= smoothstep(0., .1, lit);
    vec3 view = normalize(eye-pointWS);
    vec3 paint = Texel(ramp,vec2(clamp(.5+.5*lit-bias,0.,1.),.5)).rgb;
    float edge = 1.-rim.y-lit*rim.z;
    float rimDistance = 1. - dot(n, view) - edge;
    float width = max(max(.0001, .5 * rim.w), pixelWidth(rimDistance));
    paint = mix(paint, rimColor, rim.x * smoothstep(-width, width, rimDistance));
    vec3 halfway = normalize(sun+view);
    float shine = pow(clamp(.5+.5*dot(n,halfway),0.,1.),max(.001,100.*(1.-spec.y)*(1.-spec.y)));
    width = max(max(.0001, .1 * spec.z), pixelWidth(shine));
    float highlight = visibility*spec.x*smoothstep(.5-width,.5+width,shine);
    vec3 fill = vec3(.55,.63,.72);
    vec3 light = mix(fill,vec3(1.),visibility);
#ifdef SCENE_OCCLUSION_MAP
    // Attenuate only the ambient component of the diffuse ramp.
    vec3 diffuse = paint*(light-fill*(1.-occlusion));
    vec3 illumination = mix(diffuse,specColor*light,highlight)*sunColor;
#else
    vec3 illumination = mix(paint,specColor,highlight) * sunColor * light;
#endif
#ifdef POINT_COUNT
    illumination += localLight(n);
#endif
    return vec4(shadeFog(color.rgb * albedo.rgb * instanceTint * illumination, screen), 1.);
}
#endif
]]

function Sun:receiverSource()
  return shared
    .. "extern Image shadowMap;\nextern float resolution;\nextern vec3 daylightColor;\n"
    .. reception
end

function Sun:bindReceiver(shader)
  if self.clouds then bindClouds(self, shader) end
  shader:send("shadowMap", self.map or self.defaultRamp)
  shader:send("shadowFilter", self:filterValue())
  shader:send("resolution", self.resolution)
  shader:send("daylightColor", self.color)
  shader:send("shadowRight", self.right)
  shader:send("shadowUp", self.up)
  shader:send("shadowLow", self.low)
  shader:send("shadowSpan", self.span)
  shader:send("sun", self.light)
end

local function prepareGeometry(self, primitiveMesh)
  local g = love.graphics
  if not self.shader then
    self.vertexPrefix = self.world:supportsTerrainOffsets() and "#define SCENE_TERRAIN\n" or ""
    self.shader = g.newShader(self.vertexPrefix .. shared .. lit)
    self.caster = g.newShader("#define SCENE_WIND\n" .. self.vertexPrefix .. shared .. depth)
    local pixels = love.image.newImageData(2, 1)
    pixels:setPixel(0, 0, 0.28, 0.32, 0.4, 1)
    pixels:setPixel(1, 0, 1, 1, 1, 1)
    self.defaultRamp = g.newImage(pixels)
    self.defaultRamp:setFilter("linear", "linear")
    pixels:release()
  end
  -- Free the map while shadows are off, and rebuild it at a new size.
  local map = self.map
  if map and (not self.shadowsEnabled or self.mapSize ~= self.resolution) then
    map:release()
    self.map = nil
  end
  if self.shadowsEnabled and not self.map then
    self.map = g.newCanvas(self.resolution, self.resolution, { format = "rgba8", dpiscale = 1 })
    self.map:setFilter("nearest", "nearest")
    self.mapSize = self.resolution
  end
  local right, up, lo, span = fit(self)
  self.right, self.up, self.low, self.span = right, up, lo, span
  for _, shader in ipairs({ self.shader, self.caster }) do
    shader:send("shadowRight", right)
    shader:send("shadowUp", up)
    shader:send("shadowLow", lo)
    shader:send("shadowSpan", span)
    shader:send("sun", self.light)
    shader:send("resolution", self.resolution)
  end
  self.primitiveMesh = primitiveMesh
  self.dirty = false
end

local function drawPart(g, shader, part, shadow)
  g.setMeshCullMode(part.cull)
  if part.wind and (not shadow or part.swayControls) then
    shader:send("windWave", part.wave)
    shader:send("windLook", part.look)
  end
  if part.swayControls then
    shader:send("swayEnabled", true)
    shader:send("swayControls", part.swayControls)
  end
  local model, buffer = part.instances, part.mesh.buffer
  if model then
    buffer:attachAttribute("SceneInstanceOffset", model.stream, "perinstance")
    if model.varied or model.terrainOffsets then
      buffer:attachAttribute("SceneInstancePose", model.stream, "perinstance")
    end
    if model.terrainOffsets then
      shader:send("useTerrainOffsets", true)
    elseif model.varied then
      if not shadow then
        buffer:attachAttribute("SceneInstanceTint", model.stream, "perinstance")
      end
      shader:send("useInstanceStyle", true)
    end
    shader:send("useInstanceOffsets", true)
    local ok, message = pcall(g.drawInstanced, buffer, model.count)
    shader:send("useInstanceOffsets", false)
    buffer:detachAttribute("SceneInstanceOffset")
    if model.varied or model.terrainOffsets then buffer:detachAttribute("SceneInstancePose") end
    if model.terrainOffsets then
      shader:send("useTerrainOffsets", false)
    elseif model.varied then
      shader:send("useInstanceStyle", false)
      if not shadow then buffer:detachAttribute("SceneInstanceTint") end
    end
    if not ok then error(message, 0) end
  else
    g.draw(buffer)
  end
  if part.swayControls then shader:send("swayEnabled", false) end
  if part.wind and (not shadow or part.swayControls) then shader:send("windWave", noWind) end
end

function Sun:prepare(primitiveMesh)
  if self.clouds then checkClouds(self.clouds) end
  local refresh = false
  if self.swayParts then
    for part, model in pairs(self.swayParts) do
      local changed = part.wind and sampleWind(part)
      if part.mesh.sway then
        local time, gusts, branches, flutter = part.mesh:swayValues()
        local values = part.swayControls
        if not values then
          values = {}
          part.swayControls = values
        end
        if values[1] ~= time or values[2] ~= gusts or values[3] ~= branches or values[4] ~= flutter then
          values[1], values[2], values[3], values[4] = time, gusts, branches, flutter
          changed = true
        end
        if changed and self.shadowsEnabled and model.count ~= 0 and castsShadow(model, part) then
          refresh = true
        end
      end
    end
  end
  if self.dirty or self.primitiveMesh ~= primitiveMesh then
    prepareGeometry(self, primitiveMesh)
  elseif not refresh then
    return
  end
  local g = love.graphics
  if not self.shadowsEnabled then
    self.shader:send("shadowMap", self.defaultRamp)
    return
  end
  g.push("all")
  g.setCanvas({ self.map, depth = true })
  g.origin()
  g.clear(1, 1, 1, 1, 0, 1)
  g.setColor(1, 1, 1, 1)
  g.setDepthMode("less", true)
  g.setBlendMode("replace")
  g.setFrontFaceWinding("ccw")
  g.setMeshCullMode("none")
  g.setShader(self.caster)
  self.caster:send("cardMode", 0)
  self.caster:send("masked", false)
  self.caster:send("mask", self.defaultRamp)
  if primitiveMesh then
    self.caster:send("origin", { 0, 0, 0 })
    self.caster:send("rotation", { 0, 0, 0, 1 })
    self.caster:send("scale", { 1, 1, 1 })
    g.draw(primitiveMesh)
  end
  for _, model in ipairs(self.models) do
    transform(self.caster, model)
    for _, part in ipairs(model.parts) do
      if model.count ~= 0 and castsShadow(model, part) then
        local leaf = part.foliage
        local mask = leaf and leaf.shape
        -- A ground mesh's palette alpha holds material codes, not holes.
        if not mask and not part.mesh.palette then
          mask = part.mesh.buffer:getTexture()
        end
        self.caster:send("masked", mask ~= nil)
        self.caster:send("mask", mask or self.defaultRamp)
        self.caster:send("cutoff", leaf and leaf.cutoff or part.material.alphaCutoff or 0.5)
        self.caster:send("flipV", leaf and leaf.flipV or false)
        self.caster:send("cardMode", leaf and leaf.facing or 0)
        self.caster:send("cardSize", leaf and leaf.size or 1)
        self.caster:send("cardOffset", leaf and leaf.offset or 0)
        drawPart(g, self.caster, part, true)
      end
    end
  end
  g.pop()
  self.shader:send("shadowMap", self.map)
  self.shadowUpdates = self.shadowUpdates + 1
end

-- Select maps per visible part. In particular a mapped floor must not
-- add derivatives or samplers to the rest of a densely planted world.
local function litShader(self, camera, target, far, count, detail, wind, bend, tint, roots, surface)
  local g, shader = love.graphics, self.shader
  if count > 0 or camera.fog or detail or wind or bend or tint or roots or self.clouds or surface then
    local key = camera.fog and "fog" .. count or count
    if detail then key = "detail" .. key end
    if wind then key = "wind" .. key end
    if bend then key = "bend" .. key end
    if tint then key = "tint" .. key end
    if roots then key = "roots" .. key end
    if self.clouds then key = "clouds" .. key end
    if surface then key = surface .. key end
    self.pointShaders = self.pointShaders or {}
    shader = self.pointShaders[key]
    if not shader then
      local prefix = count > 0 and "#define POINT_COUNT " .. count .. "\n" or ""
      if detail then prefix = prefix .. "#define SCENE_DETAIL\n" end
      if wind then prefix = prefix .. "#define SCENE_WIND\n" end
      if bend then prefix = prefix .. "#define SCENE_BEND\n" end
      if tint then prefix = prefix .. "#define SCENE_TINT\n" end
      if roots then prefix = prefix .. "#define SCENE_ROOT_BLEND\n" end
      if self.clouds then prefix = prefix .. "#define SCENE_CLOUDS\n" end
      if surface then
        if surface ~= "occlusion" then prefix = prefix .. "#define SCENE_NORMAL_MAP\n" end
        if surface ~= "normal" then prefix = prefix .. "#define SCENE_OCCLUSION_MAP\n" end
      end
      local source = lit
      if camera.fog then
        prefix = prefix .. "#define SCENE_FOG\n"
        source = source:gsub("// CAMERA_FOG", function() return self.fogSource end)
      end
      shader = g.newShader(prefix .. self.vertexPrefix .. shared .. source)
      self.pointShaders[key] = shader
    end
    if count > 0 then
      shader:send("pointPositions", unpack(self.pointPositions))
      shader:send("pointColors", unpack(self.pointColors))
      shader:send("pointSpots", unpack(self.pointSpots))
      shader:send("pointShapes", unpack(self.pointShapes))
    end
    if self.clouds then bindClouds(self, shader) end
    if camera.fog then self.bindFog(shader, camera.fog) end
    shader:send("shadowMap", self.map or self.defaultRamp)
    shader:send("resolution", self.resolution)
    shader:send("shadowRight", self.right)
    shader:send("shadowUp", self.up)
    shader:send("shadowLow", self.low)
    shader:send("shadowSpan", self.span)
    shader:send("sun", self.light)
  end
  shader:send("eye", xyz(camera.eye))
  shader:send("rightAxis", xyz(camera.right))
  shader:send("upAxis", xyz(camera.up))
  shader:send("forwardAxis", xyz(camera.forward))
  local w, h = target:getDimensions()
  shader:send("center", {
    w * (0.5 + camera.offsetX / camera.width),
    h * (0.5 + camera.offsetY / camera.height),
  })
  shader:send("pixelScale", {
    camera.height * w / (2 * camera.halfHeight * camera.width),
    h / (2 * camera.halfHeight),
  })
  shader:send("nearPlane", camera.near)
  shader:send("perspective", camera.perspective and 1 or 0)
  shader:send("curve", camera:_curveUniform())
  shader:send("orthoFar", far)
  shader:send("sunColor", self.color)
  shader:send("shadowFilter", self:filterValue())
  shader:send("time", love.timer.getTime())
  return shader
end

local function clearTextures(self, shader, detail, bend, tint, roots, surface)
  if self.clouds then shader:send("cloudTexture", self.defaultRamp) end
  if roots then shader:send("rootTexture", self.defaultRamp) end
  if tint then shader:send("tintTexture", self.defaultRamp) end
  if bend then shader:send("bendTexture", self.defaultRamp) end
  if detail then shader:send("detailImage", self.defaultRamp) end
  if surface and surface ~= "normal" then shader:send("surfaceOcclusion", self.defaultRamp) end
  if surface and surface ~= "occlusion" and shader:hasUniform("surfaceNormal") then
    shader:send("surfaceNormal", self.defaultRamp)
  end
end

function Sun:draw(camera, target, far)
  if #self.models == 0 then
    return
  end
  local g = love.graphics
  local count = self.pointPositions and #self.pointPositions or 0
  local detail = (self.detailCount or 0) > 0
  local wind = (self.windCount or 0) > 0
  local bend = false
  if self.bendParts then
    for _, map in pairs(self.bendParts) do
      checkBendMap(map)
      if map.active ~= false then bend = true end
    end
  end
  local tint = self.tintMaps
  if tint then
    for map in pairs(tint) do checkColorMap(map) end
  end
  local roots = self.rootMaps
  if roots then
    for map in pairs(roots) do checkColorMap(map, true) end
  end
  g.push("all")
  g.setColor(1, 1, 1, 1)
  g.setFrontFaceWinding("ccw")
  -- Share camera and light uniforms across nonadjacent parts of the
  -- same variant. Do not allocate a cache for the ordinary draw path.
  local shader, surface, plain, variants
  local boundBend, boundSway, boundTint, boundRoots
  for _, model in ipairs(self.models) do
    local transformed = false
    for _, part in ipairs(model.parts) do
      local radius = partRadius(model, part.mesh)
      if part.material.grass then radius = radius + .5 * math.abs(part.material.windStrength or 0) end
      local middle = model.pose.position
      if part.mesh.center then
        local p = partCenter(model, part)
        middle = { x = p[1], y = p[2], z = p[3] }
      end
      if model.count ~= 0 and not part.foliage and camera:sphereVisible(middle, radius) then
        if not shader or surface ~= part.surface then
          surface = part.surface
          if surface then
            variants = self.surfaceShaders or {}
            self.surfaceShaders = variants
            shader = variants[surface]
          else
            shader = plain
          end
          if not shader then
            shader = litShader(self, camera, target, far, count, detail, wind, bend, tint, roots, surface)
            if surface then variants[surface] = shader else plain = shader end
          end
          g.setShader(shader)
          transformed = false
          boundBend, boundSway, boundTint, boundRoots = nil, nil, nil, nil
          if roots then shader:send("rootArea", noWind) end
          if tint then shader:send("tintArea", noWind) end
          if bend then shader:send("bendArea", noWind) end
        end
        if not transformed then
          transform(shader, model)
          transformed = true
        end
        local m = part.material
        if part.normalMap and shader:hasUniform("surfaceNormal") then
          shader:send("surfaceNormal", part.normalMap)
          shader:send("normalStrength", m.normalStrength or 1)
        end
        if part.occlusionMap then shader:send("surfaceOcclusion", part.occlusionMap) end
        shader:send("grass", m.grass == true)
        shader:send("wind", { m.windStrength or 0, m.windSpeed or 1 })
        shader:send("cutoff", m.alphaCutoff or 0.5)
        shader:send("bias", m.bias or 0)
        shader:send("ramp", m.ramp or self.defaultRamp)
        shader:send("rim", m.rim or noRim)
        shader:send("rimColor", m.rimColor or white)
        shader:send("spec", m.specular or noSpec)
        shader:send("specColor", m.specularColor or white)
        local ground = part.mesh.ground
        shader:send("groundEnabled", ground ~= nil)
        if ground then
          shader:send("groundTiles", ground.tiles or self.defaultRamp)
          shader:send("groundTiling", ground.tiling or noTiling)
          shader:send("groundPainted", ground.paint ~= nil)
          shader:send("groundPaint", ground.paint or self.defaultRamp)
          shader:send("groundPaintArea", ground.paintArea or noPaintArea)
          shader:send("groundMaterials", ground.materialMap ~= nil)
          shader:send("groundMaterialMap", ground.materialMap or self.defaultRamp)
          shader:send("groundNoise", ground.noise or self.defaultRamp)
          local colors, rims = ground.materialColors, ground.materialRims
          if colors then
            shader:send("groundMaterialColors", colors[1], colors[2], colors[3])
            shader:send("groundMaterialRims", rims[1], rims[2], rims[3])
          else
            shader:send("groundMaterialColors", noMaterial, noMaterial, noMaterial)
            shader:send("groundMaterialRims", noMaterial, noMaterial, noMaterial)
          end
          shader:send("groundTexels", ground.texelsPerUnit)
          shader:send("groundEdge", ground.edge or noEdge)
        end
        if part.mesh.detailTexture then
          shader:send("detailImage", part.mesh.detailTexture)
          shader:send("detailEnabled", true)
        end
        if roots and part.rootBlend ~= boundRoots then
          local map = part.rootBlend
          if map and map.strength ~= 0 then
            local area = self.rootArea or {}
            self.rootArea = area
            area[1], area[2], area[3], area[4] = map.x, map.z, 1 / map.size, 1 / map.height
            shader:send("rootArea", area)
            shader:send("rootStrength", map.strength or 1)
            shader:send("rootTexture", map.image)
          else
            shader:send("rootArea", noWind)
          end
          boundRoots = map
        end
        if tint and part.tintMap ~= boundTint then
          local map = part.tintMap
          if map and map.strength ~= 0 then
            local area = self.tintArea or {}
            self.tintArea = area
            area[1], area[2], area[3], area[4] = map.x, map.z, 1 / map.size, map.strength or 1
            shader:send("tintArea", area)
            shader:send("tintGain", map.gain or 1)
            shader:send("tintTexture", map.image)
          else
            shader:send("tintArea", noWind)
          end
          boundTint = map
        end
        if bend then
          local map = part.bendMap
          if map and map.active == false then map = nil end
          if map ~= boundBend or (map and part.bendBySway ~= boundSway) then
            if map then
              local area = self.bendArea or {}
              self.bendArea = area
              area[1], area[2], area[3] = map.x, map.z, 1 / map.size
              area[4] = part.bendBySway and 1 or 0
              shader:send("bendTexture", map.image)
              shader:send("bendArea", area)
            else
              shader:send("bendArea", noWind)
            end
            boundBend, boundSway = map, part.bendBySway
          end
        end
        drawPart(g, shader, part)
        if part.mesh.detailTexture then shader:send("detailEnabled", false) end
      end
    end
  end
  if plain then clearTextures(self, plain, detail, bend, tint, roots) end
  if variants then
    for mode, program in pairs(variants) do
      clearTextures(self, program, detail, bend, tint, roots, mode)
      variants[mode] = nil
    end
  end
  g.pop()
end

function Sun:far(camera, far)
  for _, model in ipairs(self.models) do
    local eye, f = camera.eye, camera.forward
    for _, part in ipairs(model.parts) do
      local p = partCenter(model, part)
      local z = (p[1] - eye.x) * f.x + (p[2] - eye.y) * f.y + (p[3] - eye.z) * f.z
      if model.count ~= 0 then far = math.max(far, z + partRadius(model, part.mesh) + 1) end
    end
  end
  return far
end

function Sun:release()
  for _, model in ipairs(self.models) do
    model:_clearOffsets()
    model.owner = nil
  end
  self.models = {}
  self.swayParts, self.clouds = nil, nil
  self.tintMaps, self.rootMaps, self.bendParts = nil, nil, nil
  for _, shader in pairs(self.pointShaders or {}) do
    shader:release()
  end
  for _, key in ipairs({ "shader", "caster", "map", "defaultRamp" }) do
    if self[key] then
      self[key]:release()
    end
  end
end

return Daylight
