-- Rivers on a heightmap. The heightmap fits each river's water to the
-- ground and carves its channel before it builds the field; the field keeps
-- the fitted rivers, and a river surface draws one in the shore water pass.

local unpack = unpack or table.unpack

local function finite(v)
  return type(v) == "number" and v > -math.huge and v < math.huge
end

local function clamp(v, low, high)
  return math.max(low, math.min(high, v))
end

-- One river's settings with their defaults filled in.
local function readRiver(name, spec)
  local label = "river " .. name
  assert(type(spec) == "table", label .. " expects a settings table")
  local points = spec.points
  assert(type(points) == "table" and #points >= 2, label .. " needs at least two points")
  local copied = {}
  for i = 1, #points do
    local p = points[i]
    assert(
      type(p) == "table" and finite(p.x) and finite(p.z),
      ("%s point %d needs a finite x and z"):format(label, i)
    )
    local last = copied[#copied]
    if not last or math.abs(p.x - last.x) + math.abs(p.z - last.z) > 1e-9 then
      copied[#copied + 1] = {
        x = p.x,
        z = p.z,
      }
    end
  end
  assert(#copied >= 2, label .. " needs two distinct points")
  local width = spec.width
  assert(finite(width) and width > 0, label .. " width must be finite and positive")
  local depth, bank = spec.depth, spec.bank
  if depth == nil then
    depth = width / 4
  end
  if bank == nil then
    bank = width / 2
  end
  assert(finite(depth) and depth > 0, label .. " depth must be finite and positive")
  assert(finite(bank) and bank >= 0, label .. " bank must be finite and nonnegative")
  assert(spec.outlet == nil or finite(spec.outlet), label .. " outlet must be a finite height")
  return {
    name = name,
    points = copied,
    width = width,
    depth = depth,
    bank = bank,
    outlet = spec.outlet,
  }
end

-- Cut each corner of the path twice, keeping its ends, so a path of a few
-- clicks bends smoothly.
local function smooth(points)
  for _ = 1, 2 do
    local out = { points[1] }
    for i = 1, #points - 1 do
      local a, b = points[i], points[i + 1]
      out[#out + 1] = {
        x = 0.75 * a.x + 0.25 * b.x,
        z = 0.75 * a.z + 0.25 * b.z,
      }
      out[#out + 1] = {
        x = 0.25 * a.x + 0.75 * b.x,
        z = 0.25 * a.z + 0.75 * b.z,
      }
    end
    out[#out + 1] = points[#points]
    points = out
  end
  return points
end

-- Evenly spaced stations along the path, at most `step` apart, each with
-- its distance from the source and its direction of flow.
local function stations(points, step)
  local lengths, total = {}, 0
  for i = 1, #points - 1 do
    local a, b = points[i], points[i + 1]
    lengths[i] = math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
    total = total + lengths[i]
  end
  local count = math.max(1, math.ceil(total / step))
  local out, segment, start = {}, 1, 0
  for k = 0, count do
    local distance = total * k / count
    while segment < #lengths and start + lengths[segment] < distance do
      start = start + lengths[segment]
      segment = segment + 1
    end
    local a, b = points[segment], points[segment + 1]
    local t = lengths[segment] > 0 and clamp((distance - start) / lengths[segment], 0, 1) or 0
    out[k + 1] = {
      x = a.x + (b.x - a.x) * t,
      z = a.z + (b.z - a.z) * t,
      distance = distance,
    }
  end
  for i, s in ipairs(out) do
    local before, after = out[math.max(1, i - 1)], out[math.min(#out, i + 1)]
    local dx, dz = after.x - before.x, after.z - before.z
    local length = math.sqrt(dx * dx + dz * dz)
    s.tx, s.tz = dx / length, dz / length
  end
  return out
end

-- The water's height at each station: the lowest ground across the river's
-- width and banks seen so far from the source, so the water only runs
-- downhill and never stands above a bank. A river that reaches its outlet
-- ends there.
local function fit(river, reach, ground, step)
  local list = stations(smooth(river.points), step)
  local surface, kept, mouth = math.huge, {}, false
  for i, s in ipairs(list) do
    local nx, nz = -s.tz, s.tx
    local low = math.huge
    for k = -4, 4 do
      local o = reach * k / 4
      low = math.min(low, ground(s.x + nx * o, s.z + nz * o))
    end
    -- The rounded ends hold water too.
    if i == 1 or i == #list then
      local sign = i == 1 and -1 or 1
      for k = -2, 2 do
        local angle = k * math.pi / 6
        local dx = sign * s.tx * math.cos(angle) + nx * math.sin(angle)
        local dz = sign * s.tz * math.cos(angle) + nz * math.sin(angle)
        for _, r in ipairs({ reach / 2, reach }) do
          low = math.min(low, ground(s.x + dx * r, s.z + dz * r))
        end
      end
    end
    surface = math.min(surface, low)
    s.y = surface
    kept[#kept + 1] = s
    if river.outlet and surface <= river.outlet then
      assert(i > 1, ("river %s starts at or below its outlet"):format(river.name))
      s.y, mouth = river.outlet, true
      break
    end
  end
  return kept, mouth
end

-- Fit every river to the ground of `grid`, then carve their channels into
-- `heights`. `corner(i)` gives the ground's height at corner i as the field
-- will build it; a terraced field passes its shares, which become 0 where a
-- river carves, so the channel keeps one smooth slope between corners.
-- Returns the fitted rivers by name.
local function carve(specs, grid, heights, corner, vertical, graded)
  assert(type(specs) == "table", "rivers must be a table of river settings by name")
  local names = {}
  for name in pairs(specs) do
    assert(type(name) == "string", "rivers are keyed by name")
    names[#names + 1] = name
  end
  table.sort(names)
  local ox, oz, sx, sz = grid.originX, grid.originZ, grid.spacingX, grid.spacingZ
  local cellsX, cellsZ = grid.cellsX, grid.cellsZ
  local columns = cellsX + 1
  local original = {}
  local function at(i, j)
    local index = j * columns + i + 1
    local h = original[index]
    if h == nil then
      h = corner(index)
      original[index] = h
    end
    return h
  end
  -- The ground as it would be with every corner's shares at 0, on the
  -- field's B-C diagonal.
  local function ground(x, z)
    local u, v = clamp((x - ox) / sx, 0, cellsX), clamp((z - oz) / sz, 0, cellsZ)
    local i, j = math.min(cellsX - 1, math.floor(u)), math.min(cellsZ - 1, math.floor(v))
    u, v = u - i, v - j
    local a, b, c, d = at(i, j), at(i + 1, j), at(i, j + 1), at(i + 1, j + 1)
    if u + v <= 1 then
      return a + (b - a) * u + (c - a) * v
    end
    return d + (c - d) * (1 - u) + (b - d) * (1 - v)
  end
  local step = math.min(sx, sz) / 4
  -- The bed reaches at least three quarters of a cell from the middle, so
  -- some corner of every cell the river crosses lies in it and the channel
  -- stays connected, even on a diagonal.
  local narrowest = 0.75 * math.max(sx, sz)
  local fits, carved = {}, {}
  for _, name in ipairs(names) do
    local river = readRiver(name, specs[name])
    local half = math.max(river.width / 2, narrowest)
    local reach = half + river.bank
    local points, mouth = fit(river, reach, ground, step)
    -- The nearest point of the centerline to each corner within reach.
    local nearest, level = {}, {}
    for k = 1, #points - 1 do
      local a, b = points[k], points[k + 1]
      local i0 = math.max(0, math.ceil((math.min(a.x, b.x) - reach - ox) / sx))
      local i1 = math.min(cellsX, math.floor((math.max(a.x, b.x) + reach - ox) / sx))
      local j0 = math.max(0, math.ceil((math.min(a.z, b.z) - reach - oz) / sz))
      local j1 = math.min(cellsZ, math.floor((math.max(a.z, b.z) + reach - oz) / sz))
      local ex, ez = b.x - a.x, b.z - a.z
      local length2 = ex * ex + ez * ez
      for j = j0, j1 do
        for i = i0, i1 do
          local px, pz = ox + i * sx - a.x, oz + j * sz - a.z
          local t = length2 > 0 and clamp((px * ex + pz * ez) / length2, 0, 1) or 0
          local dx, dz = px - ex * t, pz - ez * t
          local d = math.sqrt(dx * dx + dz * dz)
          local index = j * columns + i + 1
          if d < reach and (nearest[index] == nil or d < nearest[index]) then
            nearest[index] = d
            level[index] = a.y + (b.y - a.y) * t
          end
        end
      end
    end
    -- A flat bed below the water, then banks that ease back up to the
    -- ground. Carving only ever lowers it.
    for index, d in pairs(nearest) do
      local column, row = (index - 1) % columns, math.floor((index - 1) / columns)
      local h, y = at(column, row), level[index]
      local target = y - river.depth
      if d >= half then
        local e = (d - half) / river.bank
        target = y + (h - y) * e * e * (3 - 2 * e)
      end
      carved[index] = math.min(carved[index] or h, target)
    end
    local copied = {}
    for k, s in ipairs(points) do
      copied[k] = {
        x = s.x,
        y = s.y,
        z = s.z,
      }
    end
    fits[name] = {
      points = copied,
      width = 2 * half,
      depth = river.depth,
      bank = river.bank,
      mouth = mouth,
    }
  end
  for index, h in pairs(carved) do
    heights[index] = h
    if vertical then
      vertical[index], graded[index] = 0, 0
    end
  end
  return fits
end

-- A copy of a fitted river, so the field's own stays as it was carved.
local function copyFit(fit)
  local points = {}
  for k, p in ipairs(fit.points) do
    points[k] = {
      x = p.x,
      y = p.y,
      z = p.z,
    }
  end
  return {
    points = points,
    width = fit.width,
    depth = fit.depth,
    bank = fit.bank,
    mouth = fit.mouth,
  }
end

-- The ribbon of water along a fitted river, wide enough to cover its banks
-- so the ground draws the water's edge. Texture coordinates run across the
-- river and along it; the distance along it counts only the horizontal
-- run, so a steep fall stretches the waves into streaks.
local function ribbon(points, reach, mouth)
  local vertices, indices = {}, {}
  local up = {
    x = 0,
    y = 1,
    z = 0,
  }
  local along = { 0 }
  for k = 2, #points do
    local a, b = points[k - 1], points[k]
    along[k] = along[k - 1] + math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
  end
  local function add(x, y, z, u, v)
    vertices[#vertices + 1] = {
      position = {
        x = x,
        y = y,
        z = z,
      },
      normal = up,
      u = u,
      v = v,
    }
    return #vertices
  end
  local function direction(k)
    local a, b = points[math.max(1, k - 1)], points[math.min(#points, k + 1)]
    local dx, dz = b.x - a.x, b.z - a.z
    local length = math.sqrt(dx * dx + dz * dz)
    return dx / length, dz / length
  end
  for k, p in ipairs(points) do
    local tx, tz = direction(k)
    add(p.x - tz * reach, p.y, p.z + tx * reach, reach, along[k])
    add(p.x + tz * reach, p.y, p.z - tx * reach, -reach, along[k])
    if k > 1 then
      local left, right = 2 * k - 3, 2 * k - 2
      indices[#indices + 1] = left
      indices[#indices + 1] = right
      indices[#indices + 1] = left + 2
      indices[#indices + 1] = left + 2
      indices[#indices + 1] = right
      indices[#indices + 1] = right + 2
    end
  end
  -- Half discs close the source and an end that does not reach an outlet.
  local function cap(k, sign)
    local p, tx, tz = points[k], direction(k)
    tx, tz = tx * sign, tz * sign
    local center = add(p.x, p.y, p.z, 0, along[k])
    local previous
    for step = 0, 8 do
      local angle = step * math.pi / 8
      local c, s = math.cos(angle), math.sin(angle)
      -- From the left bank around the end to the right bank.
      local dx, dz = -tz * c + tx * s, tx * c + tz * s
      local index =
        add(p.x + dx * reach, p.y, p.z + dz * reach, reach * c * sign, along[k] + reach * s * sign)
      if previous then
        indices[#indices + 1] = center
        indices[#indices + 1] = previous
        indices[#indices + 1] = index
      end
      previous = index
    end
  end
  cap(1, -1)
  if not mouth then
    cap(#points, 1)
  end
  return vertices, indices
end

local function checkColor(color, name)
  assert(
    type(color) == "table" and finite(color[1]) and finite(color[2]) and finite(color[3]),
    name .. " needs RGB channels in [0, 1]"
  )
  for i = 1, 3 do
    assert(color[i] >= 0 and color[i] <= 1, name .. " needs RGB channels in [0, 1]")
  end
end

local NO_SWELL = {}
for i = 1, 5 do
  NO_SWELL[i] = { 0, 0, 0 }
end
local NO_LIFT = {}
for i = 1, 5 do
  NO_LIFT[i] = { 0, 0 }
end

-- Water that runs along a fitted river.
local function surface(fitted, settings, indexedMesh, waveTextures)
  assert(
    type(fitted) == "table" and type(fitted.points) == "table" and #fitted.points >= 2,
    "riverSurface expects a river from field:river"
  )
  local points = {}
  for k, p in ipairs(fitted.points) do
    assert(
      type(p) == "table" and finite(p.x) and finite(p.y) and finite(p.z),
      "river points need a finite x, y and z"
    )
    points[k] = {
      x = p.x,
      y = p.y,
      z = p.z,
    }
  end
  assert(finite(fitted.width) and fitted.width > 0, "river width must be finite and positive")
  assert(finite(fitted.bank) and fitted.bank >= 0, "river bank must be finite and nonnegative")
  if settings == nil then
    settings = {}
  end
  assert(type(settings) == "table", "riverSurface expects a settings table or nil")
  local speed, foam, clarity = settings.speed, settings.foam, settings.clarity
  if speed == nil then
    speed = 1.5
  end
  if foam == nil then
    foam = 0.06
  end
  if clarity == nil then
    clarity = 0.5
  end
  assert(finite(speed) and speed >= 0, "river speed must be finite and nonnegative")
  assert(finite(foam) and foam > 0, "river foam must be finite and positive")
  assert(finite(clarity) and clarity >= 0, "river clarity must be finite and nonnegative")
  local color = settings.color or { 0.06, 0.36, 0.45 }
  checkColor(color, "river color")
  local half = fitted.width / 2
  local vertices, indices = ribbon(points, half + fitted.bank, fitted.mouth == true)
  local data = love.image.newImageData(1, 1)
  data:setPixel(0, 0, color[1], color[2], color[3], 1)
  local image = love.graphics.newImage(data)
  data:release()
  local ok, mesh = pcall(indexedMesh, image, vertices, indices, true)
  if not ok then
    image:release()
    error(mesh, 0)
  end
  local pose = {
    position = {
      x = 0,
      y = 0,
      z = 0,
    },
  }
  local pattern, pull = waveTextures()
  local live, light = true, 1
  local waveScroll, crossScroll, pullX, pullZ, patch = 0, 0, 0, 0, 0
  local foamSettings, flow, drift = { foam, clarity, 1 }, { 0, 1, 0, 1 }, { 0, 0, 0, 0 }
  local center = { 0, 0, 0 }

  -- Rivers draw before other water in the shore pass.
  local river = { _river = true }
  -- The pattern's tile is 13.3 units along the river, and the patches of
  -- calmer and choppier water drift at half the speed of the crests.
  function river:update(dt)
    assert(live, "river surface was released")
    assert(finite(dt) and dt >= 0, "expected a nonnegative dt")
    local scroll = dt * speed * 0.075
    waveScroll = (waveScroll + scroll) % 1
    crossScroll = (crossScroll + 1.25 * scroll) % 1
    pullX, pullZ = (pullX + dt * 0.013) % 1, (pullZ + dt * 0.007) % 1
    patch = (patch - dt * speed * 0.0105) % 1
  end
  -- The water's height over a point within the river's width, or nil.
  function river:level(x, z)
    assert(live, "river surface was released")
    assert(finite(x) and finite(z), "expected finite river coordinates")
    local best, height = half, nil
    for k = 1, #points - 1 do
      local a, b = points[k], points[k + 1]
      local ex, ez = b.x - a.x, b.z - a.z
      local length2 = ex * ex + ez * ez
      local px, pz = x - a.x, z - a.z
      local t = length2 > 0 and clamp((px * ex + pz * ez) / length2, 0, 1) or 0
      local d = math.sqrt((px - ex * t) ^ 2 + (pz - ez * t) ^ 2)
      if d <= best then
        best, height = d, a.y + (b.y - a.y) * t
      end
    end
    return height
  end
  function river:release()
    if not live then
      return
    end
    live = false
    mesh:release()
    image:release()
  end
  function river:_draw(frame, sun)
    assert(live, "river surface was released")
    assert(sun == nil or finite(sun), "expected finite light intensity")
    light = sun or 1
    frame:mesh(mesh, pose)
    frame:_shore(self)
  end
  -- Settings for the scene's depth-reading water pass. Waves follow the
  -- ribbon's texture coordinates, as though a wind blew down the river.
  function river:_bindShore(target)
    foamSettings[3] = light
    flow[3] = waveScroll
    drift[1], drift[2], drift[4] = pullX, pullZ, patch
    target:send("flowCoordinates", true)
    target:send("shoreFoam", foamSettings)
    target:send("waveFlow", flow)
    target:send("waveDrift", drift)
    target:send("crossScroll", crossScroll)
    target:send("waveNoise", pattern)
    target:send("wavePull", pull)
    target:send("swellWave", unpack(NO_SWELL))
    target:send("swellLiftPhase", unpack(NO_LIFT))
    target:send("swellCenter", center)
  end
  return river
end

return {
  carve = carve,
  copyFit = copyFit,
  surface = surface,
}
