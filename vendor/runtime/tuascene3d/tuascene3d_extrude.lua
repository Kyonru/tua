-- Extrude a sprite's opaque cells into a solid model. Each cell of a grid
-- over the image becomes a block, and the blocks' faces merge into
-- rectangles, so a sprite costs triangles along its outline rather than per
-- pixel. The
-- front and back sample a small atlas of the cells' colors, and the sides
-- either stretch the edge cells' colors or take one color.
--
-- An optional outline is a ring of blocks around the sprite, slightly
-- thinner so the sprite stands proud of it, like the ink around a graffiti
-- letter with its sides as the letter's 3D block. An optional border is
-- the solid grown on every side and wound inside out: drawn with its front
-- faces culled, it shows only around the solid's edges, as a line.
local scene = require("tuascene3d")

local Sprite = {}
Sprite.__index = Sprite

-- The most cells one grid may hold, the outline's and border's included.
local LIMIT = 262144
-- How far the sprite's faces stand in front of the outline's, as a share
-- of the depth.
local PROUD = 0.05
-- How far inside a run's texels its UVs stay, in texels, so a sample at the
-- very edge never reaches a neighbor.
local INSET = 0.001

local function finite(n)
  return type(n) == "number" and n == n and n > -math.huge and n < math.huge
end

local function positiveInteger(n)
  return finite(n) and n >= 1 and n == math.floor(n)
end

local function rgb(value, name)
  assert(
    type(value) == "table" and finite(value[1]) and finite(value[2]) and finite(value[3]),
    name .. " needs three finite RGB channels"
  )
  local function channel(x)
    return math.max(0, math.min(1, x))
  end
  return { channel(value[1]), channel(value[2]), channel(value[3]) }
end

local function count(value, name)
  if value == nil then
    return 1
  end
  assert(positiveInteger(value), name .. " must be a positive integer")
  return value
end

-- A grid of cells with `pad` empty cells on every side, stored by row.
local function grid(rows, cols, pad)
  local width = cols + pad * 2
  return { rows = rows, cols = cols, pad = pad, width = width, height = rows + pad * 2 }
end

local function slot(g, row, col)
  return (row + g.pad - 1) * g.width + col + g.pad
end

local function inside(g, row, col)
  return row >= 1 - g.pad and row <= g.rows + g.pad and col >= 1 - g.pad and col <= g.cols + g.pad
end

-- Grow the filled cells by `reach` on every side, rounding the corners like
-- a sprayed or inked line: a one-cell ring leaves out the diagonals.
local function grow(g, filled, reach)
  local limit = reach * reach + reach / 2
  local grown = {}
  for row = 1 - g.pad, g.rows + g.pad do
    for col = 1 - g.pad, g.cols + g.pad do
      local any = false
      for dy = -reach, reach do
        for dx = -reach, reach do
          if
            not any
            and dx * dx + dy * dy <= limit
            and inside(g, row + dy, col + dx)
            and filled[slot(g, row + dy, col + dx)]
          then
            any = true
          end
        end
      end
      grown[slot(g, row, col)] = any or nil
    end
  end
  return grown
end

-- Average each cell's pixels: its coverage decides whether it is solid, and
-- its color is weighted by alpha so transparent fringes add no dark halo.
local function sample(data, g, cutoff)
  local w, h = data:getDimensions()
  local filled, colors = {}, {}
  for row = 1, g.rows do
    local y0 = math.floor((row - 1) * h / g.rows)
    local y1 = math.max(y0 + 1, math.floor(row * h / g.rows))
    for col = 1, g.cols do
      local x0 = math.floor((col - 1) * w / g.cols)
      local x1 = math.max(x0 + 1, math.floor(col * w / g.cols))
      local r, gr, b, a, n = 0, 0, 0, 0, 0
      for y = y0, y1 - 1 do
        for x = x0, x1 - 1 do
          local pr, pg, pb, pa = data:getPixel(x, y)
          r, gr, b, a, n = r + pr * pa, gr + pg * pa, b + pb * pa, a + pa, n + 1
        end
      end
      local index = slot(g, row, col)
      if a > 0 then
        colors[index] = { r / a, gr / a, b / a }
      end
      if a / n >= cutoff then
        filled[index] = true
      end
    end
  end
  return filled, colors
end

local function cross(a, b, c)
  local ux, uy, uz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
  local vx, vy, vz = c[1] - a[1], c[2] - a[2], c[3] - a[3]
  return uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
end

-- Collects one mesh's vertices and triangles. Every quad winds
-- counterclockwise seen from outside, so `cull = "back"` is safe on the
-- solid and the inside-out border can cull its front faces.
local function builder(inward)
  return { vertices = {}, indices = {}, inward = inward }
end

-- `corners` hold x, y, z, u, v; `outward` is the face's outward normal.
local function quad(mesh, corners, outward)
  local nx, ny, nz = cross(corners[1], corners[2], corners[3])
  if nx * outward[1] + ny * outward[2] + nz * outward[3] < 0 then
    corners = { corners[1], corners[4], corners[3], corners[2] }
  end
  local sign = mesh.inward and -1 or 1
  local normal = { x = outward[1] * sign, y = outward[2] * sign, z = outward[3] * sign }
  local first = #mesh.vertices
  for i = 1, 4 do
    local c = corners[i]
    mesh.vertices[first + i] = {
      position = { x = c[1], y = c[2], z = c[3] },
      normal = normal,
      u = c[4],
      v = c[5],
    }
  end
  local indices = mesh.indices
  local n = #indices
  indices[n + 1], indices[n + 2], indices[n + 3] = first + 1, first + 2, first + 3
  indices[n + 4], indices[n + 5], indices[n + 6] = first + 1, first + 3, first + 4
end

-- Add one layer of blocks: the cells where `filled` holds, between `back`
-- and `front` on Z. `paint` gives the UVs of a face: its kind ("face",
-- "row" for a top or bottom, "column" for a side) and the cells it spans.
local function layer(mesh, g, place, filled, front, back, paint, faces)
  local function at(row, col)
    return inside(g, row, col) and filled[slot(g, row, col)] == true
  end
  local function shows(row, col)
    return at(row, col) and (faces == nil or faces[slot(g, row, col)] == true)
  end
  local first, last = 1 - g.pad, g.rows + g.pad
  local left, right = 1 - g.pad, g.cols + g.pad
  -- The runs of one row where `open` holds, as start and end columns.
  local function runs(open)
    local list = {}
    local col = left
    while col <= right do
      if open(col) then
        local start = col
        while col + 1 <= right and open(col + 1) do
          col = col + 1
        end
        list[#list + 1] = { start, col }
      end
      col = col + 1
    end
    return list
  end
  -- The front and back faces: a row's runs continue the rectangles above
  -- them that span the same columns, so a block of rows is one quad.
  local function face(rect)
    local top, bottom, start, finish = rect[1], rect[2], rect[3], rect[4]
    local x0, x1 = place.x(start), place.x(finish + 1)
    local y0, y1 = place.y(bottom + 1), place.y(top)
    local u0, u1, v0, v1 = paint("face", top, start, bottom, finish)
    for _, z in ipairs({ front, back }) do
      quad(mesh, {
        { x0, y0, z, u0, v1 },
        { x1, y0, z, u1, v1 },
        { x1, y1, z, u1, v0 },
        { x0, y1, z, u0, v0 },
      }, { 0, 0, z == front and 1 or -1 })
    end
  end
  -- Open rectangles by their span, and in column order so the mesh comes
  -- out the same every time.
  local growing, order = {}, {}
  for row = first, last do
    local continued, kept = {}, {}
    for _, run in ipairs(runs(function(c)
      return shows(row, c)
    end)) do
      local key = run[1] * 65536 + run[2]
      local rect = growing[key]
      if rect then
        rect[2] = row
        growing[key] = nil
      else
        rect = { row, row, run[1], run[2] }
      end
      continued[key] = rect
      kept[#kept + 1] = rect
    end
    for _, rect in ipairs(order) do
      if growing[rect[3] * 65536 + rect[4]] == rect then
        face(rect)
      end
    end
    growing, order = continued, kept
  end
  for _, rect in ipairs(order) do
    face(rect)
  end
  -- The tops and bottoms, along each row where the row above or below is
  -- empty.
  for row = first, last do
    local y0, y1 = place.y(row + 1), place.y(row)
    for kind = 2, 3 do
      for _, run in ipairs(runs(function(c)
        return at(row, c) and not at(kind == 2 and row - 1 or row + 1, c)
      end)) do
        local x0, x1 = place.x(run[1]), place.x(run[2] + 1)
        local y = kind == 2 and y1 or y0
        local u0, u1, v0, v1 = paint("row", row, run[1], row, run[2])
        quad(mesh, {
          { x0, y, back, u0, v0 },
          { x1, y, back, u1, v0 },
          { x1, y, front, u1, v1 },
          { x0, y, front, u0, v1 },
        }, { 0, kind == 2 and 1 or -1, 0 })
      end
    end
  end
  -- Runs down each column: the left and right sides.
  for col = left, right do
    local x0, x1 = place.x(col), place.x(col + 1)
    for kind = 1, 2 do
      local row = first
      while row <= last do
        local function open(r)
          return at(r, col) and not at(r, kind == 1 and col - 1 or col + 1)
        end
        if open(row) then
          local start = row
          while row + 1 <= last and open(row + 1) do
            row = row + 1
          end
          local top, bottom = place.y(start), place.y(row + 1)
          local x = kind == 1 and x0 or x1
          local u0, u1, v0, v1 = paint("column", start, col, row, col)
          quad(mesh, {
            { x, bottom, back, u0, v1 },
            { x, bottom, front, u1, v1 },
            { x, top, front, u1, v0 },
            { x, top, back, u0, v0 },
          }, { kind == 1 and -1 or 1, 0, 0 })
        end
        row = row + 1
      end
    end
  end
end

local function lowestRow(g, filled)
  local lowest
  for row = 1 - g.pad, g.rows + g.pad do
    for col = 1 - g.pad, g.cols + g.pad do
      if filled[slot(g, row, col)] then
        lowest = row
      end
    end
  end
  return lowest
end

local function options(settings)
  assert(type(settings) == "table", "extrudedSprite expects an options table")
  assert(finite(settings.height) and settings.height > 0, "extruded sprite height must be positive")
  assert(finite(settings.depth) and settings.depth > 0, "extruded sprite depth must be positive")
  assert(settings.cells == nil or positiveInteger(settings.cells), "cells must be a positive integer")
  local cutoff = settings.alphaCutoff
  if cutoff == nil then
    cutoff = 0.5
  end
  assert(finite(cutoff) and cutoff > 0 and cutoff <= 1, "alphaCutoff must lie in (0, 1]")
  local sides = settings.sides
  if sides == nil then
    sides = "edge"
  end
  if sides ~= "edge" then
    sides = rgb(sides, "sides")
  end
  local outline, border
  if settings.outline ~= nil then
    local o = settings.outline
    assert(type(o) == "table", "outline must be a table")
    local color = o.color ~= nil and rgb(o.color, "outline color") or { 0, 0, 0 }
    outline = {
      cells = count(o.cells, "outline cells"),
      color = color,
      sides = o.sides ~= nil and rgb(o.sides, "outline sides") or color,
    }
  end
  if settings.border ~= nil then
    local b = settings.border
    assert(type(b) == "table", "border must be a table")
    border = {
      cells = count(b.cells, "border cells"),
      color = b.color ~= nil and rgb(b.color, "border color") or { 0, 0, 0 },
    }
  end
  local anchor = settings.anchor or "feet"
  assert(anchor == "feet" or anchor == "center", "anchor must be \"feet\" or \"center\"")
  local material = settings.material
  assert(material == nil or type(material) == "table", "material must be a table")
  return {
    height = settings.height,
    depth = settings.depth,
    cells = settings.cells,
    cutoff = cutoff,
    sides = sides,
    outline = outline,
    border = border,
    anchor = anchor,
    material = material,
  }
end

local function pixels(source)
  assert(
    type(source) == "userdata" and source.typeOf and (source:typeOf("ImageData") or source:typeOf("Canvas")),
    "extrudedSprite expects ImageData or a Canvas"
  )
  if source:typeOf("Canvas") then
    return source:newImageData(), true
  end
  return source, false
end

local function build(source, settings)
  local o = options(settings)
  local data, owned = pixels(source)
  local w, h = data:getDimensions()
  local rows, cols = h, w
  if o.cells then
    if w >= h then
      cols, rows = o.cells, math.max(1, math.floor(o.cells * h / w + 0.5))
    else
      rows, cols = o.cells, math.max(1, math.floor(o.cells * w / h + 0.5))
    end
  end
  local outlineCells = o.outline and o.outline.cells or 0
  local borderCells = o.border and o.border.cells or 0
  local g = grid(rows, cols, outlineCells + borderCells)
  if g.width * g.height > LIMIT then
    if owned then
      data:release()
    end
    error("extruded sprite grid is too large; pass cells to coarsen it", 2)
  end
  local filled, colors = sample(data, g, o.cutoff)
  if owned then
    data:release()
  end
  assert(next(filled) ~= nil, "extruded sprite has no cells at or above alphaCutoff")
  local ring = o.outline and grow(g, filled, o.outline.cells)
  local solid = ring or filled

  -- The atlas: one texel per cell, then a spare row and a row of flat
  -- swatches. A cell with no color takes a neighbor's, so a sample that
  -- strays over an edge still finds the sprite's color.
  local swatches = {}
  local function swatch(color)
    swatches[#swatches + 1] = color
    return #swatches
  end
  local sideSwatch = o.sides ~= "edge" and swatch(o.sides) or nil
  local outlineFace = o.outline and swatch(o.outline.color)
  local outlineSide = o.outline and swatch(o.outline.sides)
  local borderSwatch = o.border and swatch(o.border.color)
  local aw, ah = math.max(cols, #swatches, 1), rows + 2
  local atlas = love.image.newImageData(aw, ah)
  for row = 1, rows do
    for col = 1, cols do
      local color = colors[slot(g, row, col)]
      if not color then
        for dy = -1, 1 do
          for dx = -1, 1 do
            local near = inside(g, row + dy, col + dx) and colors[slot(g, row + dy, col + dx)]
            color = color or near
          end
        end
      end
      color = color or { 0, 0, 0 }
      atlas:setPixel(col - 1, row - 1, color[1], color[2], color[3], 1)
    end
  end
  for k, color in ipairs(swatches) do
    atlas:setPixel(k - 1, rows + 1, color[1], color[2], color[3], 1)
  end
  local image = love.graphics.newImage(atlas)
  atlas:release()
  image:setFilter("nearest", "nearest")

  local function flat(k)
    local u, v = (k - 0.5) / aw, (rows + 1.5) / ah
    return function()
      return u, u, v, v
    end
  end
  -- The sprite's own colors: a face spans its cells' texels, a top or
  -- bottom stretches its row's texels and a side its column's.
  local function texels(kind, row0, col0, row1, col1)
    local function clampRow(r)
      return math.max(1, math.min(rows, r))
    end
    local function clampCol(c)
      return math.max(1, math.min(cols, c))
    end
    local u0, u1 = (clampCol(col0) - 1 + INSET) / aw, (clampCol(col1) - INSET) / aw
    local v0, v1 = (clampRow(row0) - 1 + INSET) / ah, (clampRow(row1) - INSET) / ah
    if kind == "row" then
      local v = (clampRow(row0) - 0.5) / ah
      return u0, u1, v, v
    elseif kind == "column" then
      local u = (clampCol(col0) - 0.5) / aw
      return u, u, v0, v1
    end
    return u0, u1, v0, v1
  end
  local sidePaint = sideSwatch and flat(sideSwatch) or texels
  local function spritePaint(kind, ...)
    if kind == "face" then
      return texels(kind, ...)
    end
    return sidePaint(kind, ...)
  end

  -- Cell positions in model space. Feet put the lowest solid cell on the
  -- origin; center puts the image's center there. Both center X and Z.
  local height = o.height
  local width = height * w / h
  local cellW, cellH = width / cols, height / rows
  local left = -width / 2
  local bottom = -height / 2
  if o.anchor == "feet" then
    bottom = -(rows - lowestRow(g, solid)) * cellH
  end
  local place = {
    x = function(col)
      return left + (col - 1) * cellW
    end,
    y = function(row)
      return bottom + (rows - row + 1) * cellH
    end,
  }

  local half = o.depth / 2
  local body = builder(false)
  layer(body, g, place, filled, half, -half, spritePaint)
  if ring then
    -- The ring's faces show only where the sprite is not, a little behind
    -- the sprite's faces.
    local around = {}
    for index in pairs(ring) do
      if not filled[index] then
        around[index] = true
      end
    end
    local inset = o.depth * PROUD
    local faceSwatch, sideOf = flat(outlineFace), flat(outlineSide)
    layer(body, g, place, ring, half - inset, -half + inset, function(kind, ...)
      if kind == "face" then
        return faceSwatch(kind, ...)
      end
      return sideOf(kind, ...)
    end, around)
  end

  local minimum = { x = math.huge, y = math.huge, z = -half }
  local maximum = { x = -math.huge, y = -math.huge, z = half }
  for _, vertex in ipairs(body.vertices) do
    local p = vertex.position
    minimum.x, minimum.y = math.min(minimum.x, p.x), math.min(minimum.y, p.y)
    maximum.x, maximum.y = math.max(maximum.x, p.x), math.max(maximum.y, p.y)
  end

  local meshes = { scene.indexedMesh(image, body.vertices, body.indices, true) }
  local parts = { { mesh = meshes[1], material = o.material } }
  if o.border then
    local hull = builder(true)
    local margin = o.border.cells * cellH
    layer(hull, g, place, grow(g, solid, o.border.cells), half + margin, -half - margin, flat(borderSwatch))
    meshes[2] = scene.indexedMesh(image, hull.vertices, hull.indices, true)
    local material = o.material or {}
    parts[2] = {
      mesh = meshes[2],
      material = {
        ramp = material.ramp,
        bias = material.bias,
        cull = "front",
        castShadow = false,
      },
    }
  end
  return setmetatable({
    parts = parts,
    owned = { meshes = meshes, image = image },
    minimum = minimum,
    maximum = maximum,
  }, Sprite)
end

function Sprite:bounds()
  assert(self.owned, "extruded sprite was released")
  local lo, hi = self.minimum, self.maximum
  return { min = { x = lo.x, y = lo.y, z = lo.z }, max = { x = hi.x, y = hi.y, z = hi.z } }
end

function Sprite:release()
  if self.owned then
    for _, mesh in ipairs(self.owned.meshes) do
      mesh:release()
    end
    self.owned.image:release()
    self.owned = nil
  end
end

return {
  build = build,
}
