-- Row-major world-space vertex samples. All surface queries share the B-C diagonal.
local function finite(v)
  return type(v) == "number" and v > -math.huge and v < math.huge
end

local fields = setmetatable({}, { __mode = "k" })
-- Each heightmap's fitted rivers by name.
local rivers = setmetatable({}, { __mode = "k" })

local function create(spec, samples)
  local generated = type(samples) == "function"
  assert(
    type(spec) == "table" and (generated or type(samples) == "table"),
    "heightfield expects a grid and a sample array or function"
  )
  local cellsX, cellsZ = spec.cellsX, spec.cellsZ
  assert(finite(cellsX) and cellsX > 0 and cellsX % 1 == 0, "cellsX must be a positive integer")
  assert(finite(cellsZ) and cellsZ > 0 and cellsZ % 1 == 0, "cellsZ must be a positive integer")
  local ox, oz = spec.originX, spec.originZ
  local sx, sz = spec.spacingX, spec.spacingZ
  assert(finite(ox) and finite(oz), "heightfield origin must be finite")
  assert(
    finite(sx) and finite(sz) and sx > 0 and sz > 0,
    "heightfield spacing must be finite and positive"
  )
  assert(finite(ox + cellsX * sx) and finite(oz + cellsZ * sz), "heightfield bounds must be finite")
  local count = (cellsX + 1) * (cellsZ + 1)
  if not generated then
    assert(#samples == count, "heightfield sample count mismatch")
  end
  local heights = {}
  for i = 1, count do
    local value
    if generated then
      local column = (i - 1) % (cellsX + 1)
      local row = math.floor((i - 1) / (cellsX + 1))
      value = samples(ox + column * sx, oz + row * sz)
    else
      value = samples[i]
    end
    if not finite(value) then
      error("expected a finite height at sample " .. i)
    end
    heights[i] = value
  end

  local function corners(i, j)
    local index = j * (cellsX + 1) + i + 1
    return heights[index],
      heights[index + 1],
      heights[index + cellsX + 1],
      heights[index + cellsX + 2]
  end

  local function cellIndex(grid, count)
    return math.max(0, math.min(count - 1, math.floor(grid)))
  end

  local function facePlane(a, b, c, d, upper)
    if upper then
      return b + c - d, d - c, d - b
    end
    return a, b - a, c - a
  end

  local function surface(x, z)
    local u, v = (x - ox) / sx, (z - oz) / sz
    local i, j = cellIndex(u, cellsX), cellIndex(v, cellsZ)
    u, v = u - i, v - j
    local a, b, c, d = corners(i, j)
    local base, gx, gz = facePlane(a, b, c, d, u + v > 1)
    return base + gx * u + gz * v, gx / sx, gz / sz
  end

  -- Extrema of each clipped triangle occur at a rectangle corner or where
  -- the cell diagonal crosses the rectangle boundary.
  local function footprintRange(x0, z0, x1, z1)
    local left, right = (x0 - ox) / sx, (x1 - ox) / sx
    local near, far = (z0 - oz) / sz, (z1 - oz) / sz
    if left < 0 or near < 0 or right > cellsX or far > cellsZ or left >= right or near >= far then
      return nil, nil
    end
    local low, high = math.huge, -math.huge
    for j = math.floor(near), math.ceil(far) - 1 do
      for i = math.floor(left), math.ceil(right) - 1 do
        local u0, u1 = math.max(0, left - i), math.min(1, right - i)
        local v0, v1 = math.max(0, near - j), math.min(1, far - j)
        local a, b, c, d = corners(i, j)
        local function sample(u, v)
          local base, gx, gz = facePlane(a, b, c, d, u + v > 1)
          local h = base + gx * u + gz * v
          low, high = math.min(low, h), math.max(high, h)
        end
        sample(u0, v0)
        sample(u0, v1)
        sample(u1, v0)
        sample(u1, v1)
        local first, last = math.max(u0, 1 - v1), math.min(u1, 1 - v0)
        if first <= last then
          sample(first, 1 - first)
          sample(last, 1 - last)
        end
      end
    end
    return low, high
  end

  local function crossing(pos, dir, cell)
    if dir == 0 then
      return math.huge
    end
    local edge = dir > 0 and cell + 1 or cell
    return (edge - pos) / dir
  end

  local function axisInterval(pos, dir, extent)
    if dir == 0 then
      if pos < 0 or pos > extent then
        return math.huge, -math.huge
      end
      return -math.huge, math.huge
    end
    local first, last = -pos / dir, (extent - pos) / dir
    return math.min(first, last), math.max(first, last)
  end

  -- Walk the crossed grid cells and intersect their two triangular faces.
  local function rayDepth(x, y, z, dx, dy, dz)
    local u, v = (x - ox) / sx, (z - oz) / sz
    local du, dv = dx / sx, dz / sz
    local enterX, exitX = axisInterval(x - ox, dx, cellsX * sx)
    local enterZ, exitZ = axisInterval(z - oz, dz, cellsZ * sz)
    local entry, limit = math.max(0, enterX, enterZ), math.min(exitX, exitZ)
    if entry > limit then
      return math.huge
    end
    if y + dy * entry <= surface(x + dx * entry, z + dz * entry) then
      return entry
    end
    local i = cellIndex(u + du * entry, cellsX)
    local j = cellIndex(v + dv * entry, cellsZ)
    while i >= 0 and i < cellsX and j >= 0 and j < cellsZ do
      local tx, tz = crossing(u, du, i), crossing(v, dv, j)
      local leave = math.min(tx, tz)
      local a, b, c, d = corners(i, j)
      local nearest = math.huge
      for face = 1, 2 do
        local base, gx, gz = facePlane(a, b, c, d, face == 2)
        local rate = dy - (gx * du + gz * dv)
        if rate < 0 then
          local t = (base + gx * (u - i) + gz * (v - j) - y) / rate
          local diagonal = u - i + v - j + (du + dv) * t
          if
            t >= entry
            and t <= leave
            and t <= limit
            and ((face == 1 and diagonal <= 1.000001) or (face == 2 and diagonal >= 0.999999))
          then
            nearest = math.min(nearest, math.max(0, t))
          end
        end
      end
      if nearest < math.huge or leave >= limit then
        return nearest
      end
      if tx <= tz then
        i = i + (du > 0 and 1 or -1)
      end
      if tz <= tx then
        j = j + (dv > 0 and 1 or -1)
      end
      entry = leave
    end
    return math.huge
  end

  local field = {}
  function field:grid()
    return {
      originX = ox,
      originZ = oz,
      spacingX = sx,
      spacingZ = sz,
      cellsX = cellsX,
      cellsZ = cellsZ,
    }
  end
  function field:surface(x, z)
    assert(finite(x) and finite(z), "expected finite surface coordinates")
    return surface(x, z)
  end
  -- Unlike surface(), never extrapolate the outermost plane. The positive
  -- boundary is the last row/column of samples, owned by the final cell.
  function field:heightAt(x, z)
    assert(finite(x) and finite(z), "expected finite surface coordinates")
    if x < ox or z < oz or x > ox + cellsX * sx or z > oz + cellsZ * sz then return nil end
    return (surface(x, z))
  end
  function field:footprintRange(x0, z0, x1, z1)
    assert(
      finite(x0) and finite(z0) and finite(x1) and finite(z1),
      "expected finite footprint bounds"
    )
    return footprintRange(x0, z0, x1, z1)
  end
  function field:corners(i, j)
    assert(
      finite(i)
        and i >= 0
        and i < cellsX
        and i % 1 == 0
        and finite(j)
        and j >= 0
        and j < cellsZ
        and j % 1 == 0,
      "cell outside heightfield"
    )
    return corners(i, j)
  end
  function field:river(name)
    local fitted = rivers[field]
    assert(
      fitted and type(name) == "string" and fitted[name],
      ("no river named %s on this heightfield"):format(tostring(name))
    )
    return require("tuascene3d_river").copyFit(fitted[name])
  end
  function field:rayDepth(x, y, z, dx, dy, dz)
    assert(
      finite(x) and finite(y) and finite(z) and finite(dx) and finite(dy) and finite(dz),
      "expected a finite origin and direction"
    )
    return rayDepth(x, y, z, dx, dy, dz)
  end
  fields[field] =
    { cellsX = cellsX, cellsZ = cellsZ, ox = ox, oz = oz, sx = sx, sz = sz, heights = heights }
  return field
end

local function geometry(field)
  local grid = assert(fields[field], "addTerrain expects a Scene3D heightfield")
  local points, faces, edges = {}, {}, {}
  local low, high = math.huge, -math.huge
  local stride = grid.cellsX + 1
  for j = 0, grid.cellsZ do
    for i = 0, grid.cellsX do
      local a = j * stride + i + 1
      low, high = math.min(low, grid.heights[a]), math.max(high, grid.heights[a])
      points[a] = { x = grid.ox + i * grid.sx, y = grid.heights[a], z = grid.oz + j * grid.sz }
      if i < grid.cellsX then
        edges[#edges + 1] = { a, a + 1 }
      end
      if j < grid.cellsZ then
        edges[#edges + 1] = { a, a + stride }
      end
      if i < grid.cellsX and j < grid.cellsZ then
        local b, c, d = a + 1, a + stride, a + stride + 1
        edges[#edges + 1] = { b, c }
        faces[#faces + 1] = { a, c, b, 1 }
        faces[#faces + 1] = { b, c, d, 1 }
      end
    end
  end
  local bounds = {}
  for _, x in ipairs({ grid.ox, grid.ox + grid.cellsX * grid.sx }) do
    for _, y in ipairs({ low, high }) do
      for _, z in ipairs({ grid.oz, grid.oz + grid.cellsZ * grid.sz }) do
        bounds[#bounds + 1] = { x = x, y = y, z = z }
      end
    end
  end
  return points, faces, edges, bounds
end

local function hit(field, origin, direction, limit)
  local t = field:rayDepth(origin.x, origin.y, origin.z, direction.x, direction.y, direction.z)
  if t > limit then
    return nil
  end
  local x, y, z = origin.x + t * direction.x, origin.y + t * direction.y, origin.z + t * direction.z
  local h, gx, gz = field:surface(x, z)
  local grid = fields[field]
  if y < h then
    if x <= grid.ox then
      return t, { x = -1, y = 0, z = 0 }, false
    end
    if x >= grid.ox + grid.cellsX * grid.sx then
      return t, { x = 1, y = 0, z = 0 }, false
    end
    if z <= grid.oz then
      return t, { x = 0, y = 0, z = -1 }, false
    end
    if z >= grid.oz + grid.cellsZ * grid.sz then
      return t, { x = 0, y = 0, z = 1 }, false
    end
    if t == 0 then
      return 0, { x = 0, y = 0, z = 0 }, true
    end
  end
  local length = math.sqrt(1 + gx * gx + gz * gz)
  return t, { x = -gx / length, y = 1 / length, z = -gz / length }, false
end

local sweepTerrain = require("tuascene3d_terrain_sweep")
local function sweep(item, feet, delta, radius)
  return sweepTerrain(fields[item.field], item, feet, delta, radius)
end

-- Shelves every `step` world units above `base`. Each rise takes the middle
-- `1 - hardness` of its step: hardness 0 keeps the slope as painted, and 1
-- makes flat shelves that rise between two neighboring samples.
local function terraced(y, step, hardness, base)
  if y <= base then
    return y
  end
  local t = (y - base) / step
  local shelf = math.floor(t)
  local within = t - shelf
  local width = 1 - hardness
  local rise
  if width <= 0 then
    rise = within < 0.5 and 0 or 1
  else
    rise = math.max(0, math.min(1, (within - 0.5) / width + 0.5))
  end
  return base + (shelf + rise) * step
end

local function isRecord(v)
  local kind = type(v)
  return kind == "table" or kind == "userdata"
end

-- A grayscale image's red channel as values from 0 to 1, row by row. The
-- source is a path, LÖVE image data or a decoded PGM; `what` names it in
-- errors.
local function grayscale(source, what)
  local owned = false
  if type(source) == "string" then
    assert(love and love.image, what .. " needs love.image to read " .. source)
    source = love.image.newImageData(source)
    owned = true
  end
  local width, height, read
  if isRecord(source) and type(source.getPixel) == "function" then
    width, height = source:getDimensions()
    read = function(column, row)
      local red = source:getPixel(column, row)
      return red
    end
  elseif isRecord(source) and type(source.get) == "function" then
    local top = source.maxValue
    assert(finite(top) and top > 0, what .. " expects a PGM with a positive maxValue")
    width, height = source.width, source.height
    read = function(column, row)
      return source:get(column, row) / top
    end
  else
    error(what .. " expects an image path, image data or a decoded PGM")
  end
  assert(
    finite(width)
      and finite(height)
      and width % 1 == 0
      and height % 1 == 0
      and width >= 2
      and height >= 2,
    what .. " needs an image at least 2 pixels wide and tall"
  )
  local values = {}
  for row = 0, height - 1 do
    for column = 0, width - 1 do
      values[row * width + column + 1] = read(column, row)
    end
  end
  if owned then
    source:release()
  end
  return values, width, height
end

-- Terraces follow contour lines. Every grid corner has a hardness, and
-- each hardness blends three shapes of the ground: the painted slope (0),
-- ramps of the terrace's own hardness, and flat shelves joined by vertical
-- walls (1). A point stands at
--
--   painted + vertical * (shelf - painted) + graded * (ramped - painted)
--
-- where `vertical` and `graded` are the shares of the last two shapes. Each
-- shelf meets the next halfway between their heights, so a vertical wall
-- stands on that halfway line, `vertical * step` tall.

-- The terraced fields' painted grids and shares, for drawing them.
local terraces = setmetatable({}, { __mode = "k" })

local function shelfIndex(h, shape)
  return math.floor((h - shape.base) / shape.step + 0.5)
end

-- The nearest shelf. Ground at or below `base` keeps its painted slope.
local function shelfHeight(h, shape)
  if h <= shape.base then
    return h
  end
  return shape.base + shelfIndex(h, shape) * shape.step
end

-- A point's height on shelf `shelf`, from its painted height and shares.
-- The caller picks the shelf, so a point on a halfway line can belong to
-- the shelf on either side of a wall.
local function mixedHeight(h, vertical, graded, shelf, shape)
  local y = h
  if vertical > 0 and h > shape.base then
    y = y + vertical * (shelf - h)
  end
  if graded > 0 then
    y = y + graded * (terraced(h, shape.step, shape.hardness, shape.base) - h)
  end
  return y
end

-- The vertical and graded shares of a corner of hardness `k`, for terraces
-- whose ramps have hardness `ramps`.
local function shares(k, ramps)
  if ramps >= 1 or ramps <= 0 then
    return k, 0
  end
  if k <= ramps then
    return 0, k / ramps
  end
  local vertical = (k - ramps) / (1 - ramps)
  return vertical, 1 - vertical
end

-- A grayscale height image as a heightfield. The source is a path, LÖVE image
-- data or a decoded PGM. Each pixel is a grid corner: columns run along +X and
-- rows along +Z from the top-left corner, and the red channel maps black to
-- `low` and white to `high`.
local function fromImage(source, settings)
  assert(type(settings) == "table", "heightmap expects settings with low and high")
  local low, high = settings.low, settings.high
  assert(
    finite(low) and finite(high) and high > low,
    "heightmap needs finite low and high, with high above low"
  )
  local spacing = settings.spacing
  if spacing == nil then
    spacing = 1
  end
  assert(finite(spacing) and spacing > 0, "heightmap spacing must be finite and positive")
  local terrace, shape, detail = settings.terrace, nil, 1
  if terrace ~= nil then
    assert(type(terrace) == "table", "terrace must be a table with step and hardness")
    shape = { step = terrace.step, hardness = terrace.hardness, base = terrace.base }
    if shape.base == nil then
      shape.base = low
    end
    assert(finite(shape.step) and shape.step > 0, "terrace step must be finite and positive")
    assert(
      finite(shape.hardness) and shape.hardness >= 0 and shape.hardness <= 1,
      "terrace hardness must be from 0 to 1"
    )
    assert(finite(shape.base), "terrace base must be finite")
    detail = terrace.detail
    if detail == nil then
      detail = 4
    end
    assert(
      finite(detail) and detail >= 1 and detail <= 16 and detail % 1 == 0,
      "terrace detail must be a whole number from 1 to 16"
    )
  end
  local values, width, height = grayscale(source, "heightmap")
  local originX, originZ = settings.originX, settings.originZ
  if originX == nil then
    originX = -(width - 1) * spacing / 2
  end
  if originZ == nil then
    originZ = -(height - 1) * spacing / 2
  end
  local painted, range = {}, high - low
  for i = 1, #values do
    painted[i] = low + values[i] * range
  end
  local grid = {
    originX = originX,
    originZ = originZ,
    cellsX = width - 1,
    cellsZ = height - 1,
    spacingX = spacing,
    spacingZ = spacing,
  }
  local function keep(field, fitted)
    rivers[field] = fitted
    return field
  end
  if not shape then
    local fitted
    if settings.rivers ~= nil then
      fitted = require("tuascene3d_river").carve(settings.rivers, grid, painted, function(i)
        return painted[i]
      end)
    end
    return keep(create(grid, painted), fitted)
  end

  local hardness
  if terrace.hardnessMap ~= nil then
    local mapWidth, mapHeight
    hardness, mapWidth, mapHeight = grayscale(terrace.hardnessMap, "terrace hardnessMap")
    assert(
      mapWidth == width and mapHeight == height,
      ("terrace hardnessMap must be %d x %d pixels, the size of the height image, not %d x %d"):format(
        width,
        height,
        mapWidth,
        mapHeight
      )
    )
  end
  local vertical, graded = {}, {}
  for i = 1, #painted do
    vertical[i], graded[i] = shares(hardness and hardness[i] or shape.hardness, shape.hardness)
  end
  -- Rivers carve the terraced ground, and their channels keep one slope
  -- between corners instead of the terraces' shelves and walls.
  local fitted
  if settings.rivers ~= nil then
    fitted = require("tuascene3d_river").carve(settings.rivers, grid, painted, function(i)
      local h = painted[i]
      return mixedHeight(h, vertical[i], graded[i], shelfHeight(h, shape), shape)
    end, vertical, graded)
  end
  local shaped = false
  for i = 1, #painted do
    shaped = shaped or vertical[i] > 0 or graded[i] > 0
  end
  if not shaped then
    return keep(create(grid, painted), fitted)
  end

  -- The collider samples the terraced ground `detail` times per pixel, so
  -- walls stand within a fraction of a pixel of where they are drawn.
  local fine = {
    originX = originX,
    originZ = originZ,
    cellsX = grid.cellsX * detail,
    cellsZ = grid.cellsZ * detail,
    spacingX = spacing / detail,
    spacingZ = spacing / detail,
  }
  local samples = {}
  for row = 0, fine.cellsZ do
    local j = math.min(grid.cellsZ - 1, math.floor(row / detail))
    local fz = row / detail - j
    for column = 0, fine.cellsX do
      local i = math.min(grid.cellsX - 1, math.floor(column / detail))
      local fx = column / detail - i
      -- The same B-C diagonal as every other query.
      local a = j * width + i + 1
      local b, c, d = a + 1, a + width, a + width + 1
      local wa, wb, wc, wd = 1 - fx - fz, fx, fz, 0
      if fx + fz > 1 then
        wa, wb, wc, wd = 0, 1 - fz, 1 - fx, fx + fz - 1
      end
      local h = wa * painted[a] + wb * painted[b] + wc * painted[c] + wd * painted[d]
      local v = wa * vertical[a] + wb * vertical[b] + wc * vertical[c] + wd * vertical[d]
      local g = wa * graded[a] + wb * graded[b] + wc * graded[c] + wd * graded[d]
      samples[row * (fine.cellsX + 1) + column + 1] =
        mixedHeight(h, v, g, shelfHeight(h, shape), shape)
    end
  end
  local field = keep(create(fine, samples), fitted)
  terraces[field] = {
    grid = grid,
    heights = painted,
    vertical = vertical,
    graded = graded,
    shape = shape,
  }
  return field
end

-- Ground styling. Each facet takes one flat color: the cliff color of the
-- height band under its center when it is steeper than cliffAngle, else a
-- painted pixel, else a patch's color, else the band's speckle or base
-- color. Wobble moves the height that chooses the band. A band's textures
-- shade those colors, pixel by pixel, where the ground is drawn lit.

-- A repeatable value in [0, 1) for each facet. Squaring modulo a prime
-- below 2^26 stays exact in doubles, so every platform picks the same
-- facets, and the squares break up the rows a linear hash would leave.
local PRIME = 67108859
local function speckle(i, j, half)
  local h = (i * 7919 + j * 104729 + half * 15485863 + 1) % PRIME
  for _ = 1, 3 do
    h = (h * h + 12345) % PRIME
  end
  return h / PRIME
end

-- Smooth noise in [0, 1]: a repeatable value at each corner of a lattice
-- `size` units apart, blended between corners. Each layer is its own
-- pattern. Facets roll on layers from 0 up, so noise uses negative ones:
-- one for wobble, three for the sample below, and 64 for each band's
-- patches. Material edges use one far below those.
local WOBBLE_LAYER, SAMPLE_LAYER, PATCH_LAYER = -1, -2, -5
local EDGE_LAYER = -100000

-- The noise that moves material edges, a value in [0, 1) for each texel of
-- a 32 x 32 tile that repeats over the ground.
local EDGE_SIZE = 32
local function edgeNoise(i, j)
  return speckle(i, j, EDGE_LAYER)
end

-- A layer's corner values, each hashed once. Many facets share a corner.
-- With `columns` or `rows`, the corners repeat after that many along X or
-- Z.
local function lattice(layer, columns, rows)
  local cache = {}
  return function(i, j)
    if columns then
      i = i % columns
    end
    if rows then
      j = j % rows
    end
    local row = cache[i]
    if not row then
      row = {}
      cache[i] = row
    end
    local value = row[j]
    if not value then
      value = speckle(i, j, layer)
      row[j] = value
    end
    return value
  end
end

-- Blend a lattice's corners at a point in lattice units.
local function smooth(gx, gz, corner)
  local i, j = math.floor(gx), math.floor(gz)
  local fx, fz = gx - i, gz - j
  local sx, sz = fx * fx * (3 - 2 * fx), fz * fz * (3 - 2 * fz)
  local a, b = corner(i, j), corner(i + 1, j)
  local c, d = corner(i, j + 1), corner(i + 1, j + 1)
  local near = a + (b - a) * sx
  local far = c + (d - c) * sx
  return near + (far - near) * sz
end

-- Smooth noise for one layer, about `size` world units from one lattice
-- corner to the next. Along an axis the ground wraps, the corners stretch
-- so a whole number of them fits the wrap, and the noise repeats with it.
local function noise(layer, size, wrap)
  local sizeX, sizeZ, columns, rows = size, size, nil, nil
  if wrap and wrap.x then
    columns = math.max(1, math.floor(wrap.x / size + 0.5))
    sizeX = wrap.x / columns
  end
  if wrap and wrap.z then
    rows = math.max(1, math.floor(wrap.z / size + 0.5))
    sizeZ = wrap.z / rows
  end
  local corner = lattice(layer, columns, rows)
  return function(x, z)
    return smooth(x / sizeX, z / sizeZ, corner)
  end
end

-- Smooth noise bunches around one half, so a share of it is measured
-- against a sorted sample of the noise itself, one point in each of 64 x 64
-- lattice cells. `noiseBelow(share)` is the value under which that share of
-- the sample lies.
local SAMPLE = 64
local sample
local function noiseBelow(share)
  if share <= 0 then
    return -1
  elseif share >= 1 then
    return 2
  end
  if not sample then
    sample = {}
    local corner = lattice(SAMPLE_LAYER)
    for j = 0, SAMPLE - 1 do
      for i = 0, SAMPLE - 1 do
        local x = i + speckle(i, j, SAMPLE_LAYER - 1)
        local z = j + speckle(i, j, SAMPLE_LAYER - 2)
        sample[#sample + 1] = smooth(x, z, corner)
      end
    end
    table.sort(sample)
  end
  return sample[math.floor(share * SAMPLE * SAMPLE) + 1]
end

local function checkColor(color, name)
  assert(type(color) == "table", name .. " needs RGB channels in [0, 1]")
  for i = 1, 3 do
    local channel = color[i]
    assert(
      finite(channel) and channel >= 0 and channel <= 1,
      name .. " needs RGB channels in [0, 1]"
    )
  end
  return { color[1], color[2], color[3] }
end

local function checkTexture(texture, name)
  assert(
    texture == nil
      or type(texture) == "string"
      or isRecord(texture) and type(texture.getPixel) == "function",
    name .. " expects an image path or image data"
  )
  return texture
end

local function checkSpeckle(speckle, name)
  if speckle == nil then
    return nil, nil
  end
  assert(type(speckle) == "table", name .. ".speckle needs a color and a share")
  local share = speckle.share
  assert(finite(share) and share >= 0 and share <= 1, name .. ".speckle.share must be from 0 to 1")
  return checkColor(speckle.color, name .. ".speckle.color"), share
end

local function checkBands(bands)
  assert(type(bands) == "table" and #bands > 0, "groundMesh needs at least one band in style.bands")
  local checked, below = {}, -math.huge
  for index, band in ipairs(bands) do
    local name = "groundMesh bands[" .. index .. "]"
    assert(type(band) == "table", name .. " must be a table with a color")
    local top = band.top
    if top == nil then
      assert(index == #bands, name .. " needs a top; only the last band may leave it out")
      top = math.huge
    else
      assert(finite(top), name .. ".top must be finite")
      assert(top > below, name .. ".top must be above the band before it")
    end
    below = top
    local entry = { top = top, color = checkColor(band.color, name .. ".color") }
    if band.cliff ~= nil then
      entry.cliff = checkColor(band.cliff, name .. ".cliff")
    end
    entry.texture = checkTexture(band.texture, name .. ".texture")
    entry.cliffTexture = checkTexture(band.cliffTexture, name .. ".cliffTexture")
    entry.speckle, entry.share = checkSpeckle(band.speckle, name)
    local patches = band.patches
    if patches ~= nil then
      assert(type(patches) == "table", name .. ".patches must be a list of patches")
      entry.patches = {}
      for at, patch in ipairs(patches) do
        local what = name .. ".patches[" .. at .. "]"
        assert(type(patch) == "table", what .. " needs a color, a share and a size")
        local share, size = patch.share, patch.size
        assert(finite(share) and share >= 0 and share <= 1, what .. ".share must be from 0 to 1")
        assert(finite(size) and size > 0, what .. ".size must be a positive number")
        local speckle, speckleShare = checkSpeckle(patch.speckle, what)
        entry.patches[at] = {
          color = checkColor(patch.color, what .. ".color"),
          speckle = speckle,
          share = speckleShare,
          texture = checkTexture(patch.texture, what .. ".texture"),
          below = noiseBelow(share),
          size = size,
          layer = PATCH_LAYER - 64 * (index - 1) - (at - 1),
        }
      end
    end
    checked[index] = entry
  end
  return checked
end

local function lerpCorner(p, q, t, h)
  return {
    x = p.x + (q.x - p.x) * t,
    z = p.z + (q.z - p.z) * t,
    h = h,
    v = p.v + (q.v - p.v) * t,
    g = p.g + (q.g - p.g) * t,
  }
end

-- The part of a convex polygon where sign * (h - limit) >= 0. Each corner
-- has a position, a painted height `h` and shares `v` and `g`.
local function clip(polygon, limit, sign)
  local out = {}
  local count = #polygon
  for index = 1, count do
    local p, q = polygon[index], polygon[index % count + 1]
    local dp, dq = sign * (p.h - limit), sign * (q.h - limit)
    if dp >= 0 then
      out[#out + 1] = p
    end
    if (dp >= 0) ~= (dq >= 0) then
      out[#out + 1] = lerpCorner(p, q, dp / (dp - dq), limit)
    end
  end
  return out
end

-- Cut each painted triangle of a terraced field at the halfway lines
-- between shelves and where ramps start and stop, so every piece is flat or
-- evenly sloped. `facet(roll, a, b, c)` receives each piece's triangles,
-- with the piece's speckle roll from `roll(i, j, half)`. `wall(top, k,
-- normal, a, b, c, d)` receives each wall on a halfway line, as tall as its
-- vertical share: `top` is the shelf above it and `k` that shelf's number.
local function contour(terrace, facet, wall, cells, roll)
  local grid, shape = terrace.grid, terrace.shape
  local heights, vertical, graded = terrace.heights, terrace.vertical, terrace.graded
  local step, base = shape.step, shape.base
  local offsets = { -0.5 }
  if shape.hardness > 0 and shape.hardness < 1 then
    local ramp = (1 - shape.hardness) / 2
    offsets = { -0.5 - ramp, -0.5, -0.5 + ramp }
  end

  local function polygon(corners, shelf, roll)
    if #corners < 3 then
      return
    end
    local points = {}
    for index, corner in ipairs(corners) do
      points[index] =
        { corner.x, mixedHeight(corner.h, corner.v, corner.g, shelf, shape), corner.z }
    end
    for index = 2, #points - 1 do
      facet(roll, points[1], points[index], points[index + 1])
    end
  end

  local function triangle(i, j, half, a, b, c)
    local low, high = math.min(a.h, b.h, c.h), math.max(a.h, b.h, c.h)
    local corners = { a, b, c }
    local cuts = {}
    if low < base and base < high then
      cuts[#cuts + 1] = base
    end
    if high > base then
      for k = math.max(0, shelfIndex(math.max(low, base), shape)), shelfIndex(high, shape) + 1 do
        for _, offset in ipairs(offsets) do
          local line = base + (k + offset) * step
          if line > base and low < line and line < high then
            cuts[#cuts + 1] = line
          end
        end
      end
    end
    table.sort(cuts)
    local bottom = -math.huge
    for index = 1, #cuts + 1 do
      local top = cuts[index] or math.huge
      if top > bottom then
        local piece = corners
        if bottom > -math.huge then
          piece = clip(piece, bottom, 1)
        end
        if top < math.huge then
          piece = clip(piece, top, -1)
        end
        local middle = (math.max(bottom, low) + math.min(top, high)) / 2
        local number = math.max(0, shelfIndex(middle, shape) + 1)
        polygon(piece, shelfHeight(middle, shape), roll(i, j, half + 2 * number))
        bottom = top
      end
    end

    if high <= base or math.max(a.v, b.v, c.v) <= 0.01 then
      return
    end
    -- Walls face downhill, along the painted slope.
    local ux, uh, uz = b.x - a.x, b.h - a.h, b.z - a.z
    local vx, vh, vz = c.x - a.x, c.h - a.h, c.z - a.z
    local nx, ny, nz = uh * vz - uz * vh, uz * vx - ux * vz, ux * vh - uh * vx
    if ny < 0 then
      nx, nz = -nx, -nz
    end
    local flat = math.sqrt(nx * nx + nz * nz)
    if flat < 1e-12 then
      return
    end
    local normal = { nx / flat, 0, nz / flat }
    -- A corner on a halfway line counts as above it, so a line through
    -- corners puts its wall on exactly one of the triangles that meet there.
    for k = math.max(1, shelfIndex(math.max(low, base), shape) + 1), shelfIndex(high, shape) do
      local line = base + (k - 0.5) * step
      if low < line and line <= high then
        local ends = {}
        for index = 1, 3 do
          local p, q = corners[index], corners[index % 3 + 1]
          if (p.h < line) ~= (q.h < line) then
            ends[#ends + 1] = lerpCorner(p, q, (line - p.h) / (q.h - p.h), line)
          end
        end
        local p, q = ends[1], ends[2]
        if
          #ends == 2
          and math.max(p.v, q.v) > 0.01
          and math.abs(p.x - q.x) + math.abs(p.z - q.z) > 1e-9
        then
          local upper, lower = base + k * step, base + (k - 1) * step
          local pFoot = { p.x, mixedHeight(line, p.v, p.g, lower, shape), p.z }
          local qFoot = { q.x, mixedHeight(line, q.v, q.g, lower, shape), q.z }
          local qTop = { q.x, mixedHeight(line, q.v, q.g, upper, shape), q.z }
          local pTop = { p.x, mixedHeight(line, p.v, p.g, upper, shape), p.z }
          wall(upper, k, normal, pFoot, qFoot, qTop, pTop)
        end
      end
    end
  end

  local columns = grid.cellsX + 1
  local function corner(index, x, z)
    return { x = x, z = z, h = heights[index], v = vertical[index], g = graded[index] }
  end
  for j = cells.firstRow, cells.lastRow do
    for i = cells.firstColumn, cells.lastColumn do
      local x0, z0 = grid.originX + i * grid.spacingX, grid.originZ + j * grid.spacingZ
      local x1, z1 = x0 + grid.spacingX, z0 + grid.spacingZ
      local first = j * columns + i + 1
      local c00, c10 = corner(first, x0, z0), corner(first + 1, x1, z0)
      local c01, c11 = corner(first + columns, x0, z1), corner(first + columns + 1, x1, z1)
      -- The same B-C diagonal as the collider.
      triangle(i, j, 0, c00, c10, c01)
      triangle(i, j, 1, c10, c11, c01)
    end
  end
end

local function shade(color, amount)
  return { color[1] * amount, color[2] * amount, color[3] * amount }
end

-- Image data from a path, which the caller then owns, or as given.
local function readImage(image, name)
  if type(image) == "string" then
    assert(love and love.image, "groundMesh needs love.image to read " .. image)
    return love.image.newImageData(image), true
  end
  return image, false
end

-- A facet's material code: its texture's tile, counted from 1 with 0 for
-- none, plus PAINTABLE where pixel paint may draw over it. The palette
-- keeps the code in each texel's alpha as 255 minus the code, so alpha
-- stays above one half and no alpha test ever drops the ground.
local PAINTABLE = 64
local MAX_TILES = PAINTABLE - 1

-- A material map's pixel in world units: the smaller of its width and
-- depth, across which the map's cover changes by about one.
local function mapPixel(map, spanX, spanZ)
  local width, height = map:getDimensions()
  return math.min(spanX / width, spanZ / height)
end

-- The painted grid's cells whose centers lie in a region on X/Z, so chunks
-- that share edges share no cells. Without a region, every cell.
local function regionCells(area, region)
  local cells = {
    firstColumn = 0,
    lastColumn = area.cellsX - 1,
    firstRow = 0,
    lastRow = area.cellsZ - 1,
  }
  if region == nil then
    return cells
  end
  assert(
    type(region) == "table"
      and finite(region.minX)
      and finite(region.minZ)
      and finite(region.maxX)
      and finite(region.maxZ),
    "groundMesh region needs a finite minX, minZ, maxX and maxZ"
  )
  local function first(low, origin, spacing)
    return math.ceil((low - origin) / spacing - 0.5)
  end
  cells.firstColumn = math.max(0, first(region.minX, area.originX, area.spacingX))
  cells.lastColumn = math.min(cells.lastColumn, first(region.maxX, area.originX, area.spacingX) - 1)
  cells.firstRow = math.max(0, first(region.minZ, area.originZ, area.spacingZ))
  cells.lastRow = math.min(cells.lastRow, first(region.maxZ, area.originZ, area.spacingZ) - 1)
  assert(
    cells.firstColumn <= cells.lastColumn and cells.firstRow <= cells.lastRow,
    "groundMesh region covers no cells of the field"
  )
  return cells
end

local function ground(field, style, region)
  local grid = assert(fields[field], "groundMesh expects a Scene3D heightfield")
  assert(type(style) == "table", "groundMesh expects a style with bands")
  local bands = checkBands(style.bands)
  local cliffAngle = style.cliffAngle
  if cliffAngle == nil then
    cliffAngle = math.pi / 4
  end
  assert(
    finite(cliffAngle) and cliffAngle > 0 and cliffAngle <= math.pi / 2,
    "groundMesh cliffAngle must be in radians, above 0 and at most pi/2"
  )
  local steep = math.cos(cliffAngle)
  local edges = style.paintEdges
  if edges == nil then
    edges = "pixel"
  end
  assert(edges == "pixel" or edges == "facet", 'groundMesh paintEdges must be "pixel" or "facet"')
  local texels = style.texelsPerUnit
  if texels == nil then
    texels = 8
  end
  assert(finite(texels) and texels > 0, "groundMesh texelsPerUnit must be a positive number")
  local wobble = style.wobble
  if wobble ~= nil then
    assert(type(wobble) == "table", "groundMesh wobble needs a height and a size")
    assert(
      finite(wobble.height) and wobble.height >= 0,
      "groundMesh wobble.height must be a number of at least 0"
    )
    assert(
      finite(wobble.size) and wobble.size > 0,
      "groundMesh wobble.size must be a positive number"
    )
  end
  local wrap = style.wrap
  if wrap ~= nil then
    assert(type(wrap) == "table", "groundMesh wrap needs an x or a z")
    assert(
      wrap.x == nil or finite(wrap.x) and wrap.x > 0,
      "groundMesh wrap.x must be a positive number"
    )
    assert(
      wrap.z == nil or finite(wrap.z) and wrap.z > 0,
      "groundMesh wrap.z must be a positive number"
    )
    assert(wrap.x ~= nil or wrap.z ~= nil, "groundMesh wrap needs an x or a z")
  end
  local paint = style.paint
  assert(
    paint == nil
      or type(paint) == "string"
      or isRecord(paint) and type(paint.getPixel) == "function",
    "groundMesh paint expects an image path or image data"
  )
  local materials, materialMap = nil, style.materialMap
  if style.materials ~= nil or materialMap ~= nil then
    local list = style.materials
    assert(
      type(list) == "table" and #list >= 1 and #list <= 3,
      "groundMesh materials must list one to three materials, with a materialMap"
    )
    assert(
      type(materialMap) == "string"
        or isRecord(materialMap) and type(materialMap.getPixel) == "function",
      "groundMesh materialMap expects an image path or image data"
    )
    materials = {}
    for index, material in ipairs(list) do
      local name = "groundMesh materials[" .. index .. "]"
      assert(type(material) == "table", name .. " needs a color")
      materials[index] = {
        color = checkColor(material.color, name .. ".color"),
        rim = material.rim ~= nil and checkColor(material.rim, name .. ".rim") or nil,
        texture = checkTexture(material.texture, name .. ".texture"),
      }
    end
  end
  local owned = {}
  local function own(image, mine)
    if mine then
      owned[#owned + 1] = image
    end
    return image
  end
  local function fail(message)
    for _, image in ipairs(owned) do
      image:release()
    end
    error(message, 0)
  end
  local paintWidth, paintHeight
  if paint ~= nil then
    paint = own(readImage(paint))
    paintWidth, paintHeight = paint:getDimensions()
  end
  local byPixel = paint ~= nil and edges == "pixel"
  if materialMap ~= nil then
    materialMap = own(readImage(materialMap))
  end
  -- Pixel paint and materials draw over every facet that is not a cliff.
  local paintable = byPixel or materials ~= nil

  -- Each texture becomes one tile of a strip, however many bands name it.
  -- The tiles share the first one's size, so their texels line up.
  local tiles, tileOf, tileWidth, tileHeight = {}, {}, nil, nil
  local function tile(texture, name)
    if texture == nil then
      return 0
    end
    local index = tileOf[texture]
    if index then
      return index
    end
    local data = own(readImage(texture))
    local width, height = data:getDimensions()
    if not tileWidth then
      tileWidth, tileHeight = width, height
    elseif width ~= tileWidth or height ~= tileHeight then
      fail(
        ("%s is %d x %d pixels; every ground texture must be %d x %d, the size of the first"):format(
          name,
          width,
          height,
          tileWidth,
          tileHeight
        )
      )
    end
    if #tiles == MAX_TILES then
      fail("groundMesh draws at most " .. MAX_TILES .. " textures")
    end
    index = #tiles + 1
    tiles[index], tileOf[texture] = data, index
    return index
  end
  for index, band in ipairs(bands) do
    local name = "groundMesh bands[" .. index .. "]"
    band.tile = tile(band.texture, name .. ".texture")
    band.cliffTile = tile(band.cliffTexture, name .. ".cliffTexture")
    for at, patch in ipairs(band.patches or {}) do
      patch.tile = band.tile
      if patch.texture ~= nil then
        patch.tile = tile(patch.texture, name .. ".patches[" .. at .. "].texture")
      end
    end
  end
  for index, material in ipairs(materials or {}) do
    material.tile = tile(material.texture, "groundMesh materials[" .. index .. "].texture")
  end

  -- The paint stretches over the painted grid, which a terraced field keeps
  -- beside its finer collider.
  local terrace = terraces[field]
  local area = terrace and terrace.grid
    or {
      originX = grid.ox,
      originZ = grid.oz,
      cellsX = grid.cellsX,
      cellsZ = grid.cellsZ,
      spacingX = grid.sx,
      spacingZ = grid.sz,
    }
  local ox, oz = area.originX, area.originZ
  local spanX, spanZ = area.cellsX * area.spacingX, area.cellsZ * area.spacingZ
  local regionOk, cells = pcall(regionCells, area, region)
  if not regionOk then
    fail(cells)
  end

  -- On a map that wraps, the noise and the speckle repeat with it: the
  -- speckle rolls by each cell's place within the wrap.
  local wrapColumns, wrapRows
  if wrap then
    local function cellsIn(length, spacing, axis)
      if length == nil then
        return nil
      end
      local count = length / spacing
      if math.abs(count - math.floor(count + 0.5)) > 1e-9 then
        fail("groundMesh wrap." .. axis .. " must be a whole number of the field's cells")
      end
      return math.floor(count + 0.5)
    end
    wrapColumns = cellsIn(wrap.x, area.spacingX, "x")
    wrapRows = cellsIn(wrap.z, area.spacingZ, "z")
  end
  local function roll(i, j, half)
    if wrapColumns then
      i = i % wrapColumns
    end
    if wrapRows then
      j = j % wrapRows
    end
    return speckle(i, j, half)
  end
  for _, band in ipairs(bands) do
    for _, patch in ipairs(band.patches or {}) do
      patch.noise = noise(patch.layer, patch.size, wrap)
    end
  end

  local colors, keys = {}, {}
  local function swatch(color, code)
    local r = math.floor(color[1] * 255 + 0.5)
    local g = math.floor(color[2] * 255 + 0.5)
    local b = math.floor(color[3] * 255 + 0.5)
    local key = ((r * 256 + g) * 256 + b) * 128 + code
    local index = keys[key]
    if not index then
      index = #colors + 1
      keys[key] = index
      colors[index] = { r / 255, g / 255, b / 255, code }
    end
    return index
  end

  -- The band of a height at a place, with the wobble there added to it.
  local wobbleAt = wobble and noise(WOBBLE_LAYER, wobble.size, wrap)
  local function bandAt(y, x, z)
    if wobbleAt then
      y = y + (wobbleAt(x, z) * 2 - 1) * wobble.height
    end
    for _, candidate in ipairs(bands) do
      if y < candidate.top then
        return candidate
      end
    end
    return bands[#bands]
  end

  local function patchAt(band, x, z)
    for _, patch in ipairs(band.patches or {}) do
      if patch.noise(x, z) < patch.below then
        return patch
      end
    end
    return nil
  end

  local facets = {}
  local low = { math.huge, math.huge, math.huge }
  local high = { -math.huge, -math.huge, -math.huge }
  local function push(color, code, nx, ny, nz, a, b, c)
    facets[#facets + 1] =
      { swatch(color, code), nx, ny, nz, a[1], a[2], a[3], b[1], b[2], b[3], c[1], c[2], c[3] }
    for _, p in ipairs({ a, b, c }) do
      for axis = 1, 3 do
        low[axis] = math.min(low[axis], p[axis])
        high[axis] = math.max(high[axis], p[axis])
      end
    end
  end

  -- A facet takes its band's cliff color and texture when steep, else the
  -- paint under its center (unless the paint draws by pixel), else the
  -- speckle or color and texture of the first patch that covers its center,
  -- or of its band. Materials and pixel paint may draw over every facet
  -- that is not a cliff.
  local function facet(roll, a, b, c)
    local ux, uy, uz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
    local vx, vy, vz = c[1] - a[1], c[2] - a[2], c[3] - a[3]
    local nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
    local length = math.sqrt(nx * nx + ny * ny + nz * nz)
    if length < 1e-12 then
      return
    end
    if ny < 0 then
      nx, ny, nz = -nx, -ny, -nz
    end
    nx, ny, nz = nx / length, ny / length, nz / length
    local mx, my, mz = (a[1] + b[1] + c[1]) / 3, (a[2] + b[2] + c[2]) / 3, (a[3] + b[3] + c[3]) / 3
    local band = bandAt(my, mx, mz)
    if band.cliff and ny < steep then
      push(band.cliff, band.cliffTile, nx, ny, nz, a, b, c)
      return
    end
    if paint and not byPixel then
      local u, v = (mx - ox) / spanX, (mz - oz) / spanZ
      local column = math.max(0, math.min(paintWidth - 1, math.floor(u * paintWidth)))
      local row = math.max(0, math.min(paintHeight - 1, math.floor(v * paintHeight)))
      local r, g, bl, alpha = paint:getPixel(column, row)
      if alpha >= 0.5 then
        push({ r, g, bl }, 0, nx, ny, nz, a, b, c)
        return
      end
    end
    local material = patchAt(band, mx, mz) or band
    local color = material.color
    if material.speckle and roll < material.share then
      color = material.speckle
    end
    push(color, material.tile + (paintable and PAINTABLE or 0), nx, ny, nz, a, b, c)
  end

  -- A wall takes the cliff color of the band of the shelf above it, or a
  -- darker band color, alternately darker from shelf to shelf like layers
  -- of rock.
  local function wall(top, k, normal, a, b, c, d)
    local band = bandAt(top - 1e-6, (a[1] + c[1]) / 2, (a[3] + c[3]) / 2)
    local rock = band.cliff or shade(band.color, 0.8)
    if k % 2 == 1 then
      rock = shade(rock, 0.88)
    end
    local code = band.cliffTile > 0 and band.cliffTile or band.tile
    push(rock, code, normal[1], normal[2], normal[3], a, b, c)
    push(rock, code, normal[1], normal[2], normal[3], a, c, d)
  end

  if terrace then
    contour(terrace, facet, wall, cells, roll)
  else
    local sx, sz = grid.sx, grid.sz
    local heights, stride = grid.heights, grid.cellsX + 1
    for j = cells.firstRow, cells.lastRow do
      for i = cells.firstColumn, cells.lastColumn do
        local a = j * stride + i + 1
        local x0, z0 = grid.ox + i * sx, grid.oz + j * sz
        local x1, z1 = x0 + sx, z0 + sz
        local c00, c10 = { x0, heights[a], z0 }, { x1, heights[a + 1], z0 }
        local c01, c11 = { x0, heights[a + stride], z1 }, { x1, heights[a + stride + 1], z1 }
        -- The same B-C diagonal as the collision surface.
        facet(roll(i, j, 0), c00, c10, c01)
        facet(roll(i, j, 1), c10, c11, c01)
      end
    end
  end

  -- Paint by facet is in the colors now; only pixel paint is drawn.
  if paint and not byPixel then
    for index, image in ipairs(owned) do
      if image == paint then
        table.remove(owned, index)
        paint:release()
        break
      end
    end
    paint = nil
  end

  -- One texel per color, in rows of up to 256.
  local width = math.min(#colors, 256)
  local height = math.ceil(#colors / width)
  local rows = {}
  for _, f in ipairs(facets) do
    local texel = f[1] - 1
    local u = (texel % width + 0.5) / width
    local v = (math.floor(texel / width) + 0.5) / height
    for corner = 0, 2 do
      local k = 5 + corner * 3
      rows[#rows + 1] = { f[k], f[k + 1], f[k + 2], u, v, f[2], f[3], f[4] }
    end
  end
  if #facets == 0 then
    fail("groundMesh region has no facets to draw")
  end
  return {
    rows = rows,
    colors = colors,
    width = width,
    height = height,
    center = {
      x = (low[1] + high[1]) / 2,
      y = (low[2] + high[2]) / 2,
      z = (low[3] + high[3]) / 2,
    },
    extent = {
      x = (high[1] - low[1]) / 2,
      y = (high[2] - low[2]) / 2,
      z = (high[3] - low[3]) / 2,
    },
    tiles = #tiles > 0 and tiles or nil,
    tileWidth = tileWidth,
    tileHeight = tileHeight,
    texelsPerUnit = texels,
    paint = paint,
    paintArea = (paint or materials) and { ox, oz, spanX, spanZ },
    materials = materials,
    materialMap = materialMap,
    -- A little over one texel of rim, in the map's cover, so filtering
    -- never leaves a gap in it. Edge noise changes over two map pixels.
    rimWidth = materialMap and 1.25 / (mapPixel(materialMap, spanX, spanZ) * texels),
    edgeScale = materialMap and 1 / (EDGE_SIZE * 2 * mapPixel(materialMap, spanX, spanZ)),
    owned = owned,
  }
end

return {
  create = create,
  edgeNoise = edgeNoise,
  edgeSize = EDGE_SIZE,
  fromImage = fromImage,
  geometry = geometry,
  ground = ground,
  hit = hit,
  sweep = sweep,
}
