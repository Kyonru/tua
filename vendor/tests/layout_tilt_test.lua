local Layout = require("tualayout")

local function near(a, b)
  assert(math.abs(a - b) < 1e-8, tostring(a) .. " is not " .. tostring(b))
end

-- A card scaled, rotated and tilted in perspective: drawing and picking
-- agree everywhere on its face.
local card = {
  x = 200,
  y = 150,
  angle = 0.2,
  scaleX = 1.5,
  pivotX = 30,
  pivotY = 40,
  yaw = 0.6,
  pitch = -0.3,
  perspective = 300,
}
for _, point in ipairs({ { 0, 0 }, { 60, 0 }, { 60, 80 }, { 10, 70 }, { 30, 40 } }) do
  local x, y = Layout.fromLocal(point[1], point[2], card)
  local lx, ly = Layout.toLocal(x, y, card)
  near(lx, point[1])
  near(ly, point[2])
end
local px, py = Layout.fromLocal(30, 40, card)
near(px, 200)
near(py, 150)

do
  local plane = { x = 80, y = 90, angle = 0.3, yaw = 0.4, pitch = -0.2, perspective = 180 }
  local tile = Layout.surface(60, 90, plane)
  local x, y = Layout.fromLocal(15, -22.5, plane)
  assert(tile:contains(x, y) and Layout.pick({ tile }, x, y) == 1)
  local yaw, pitch = tile:tilt(x, y, 0.4, 0.3)
  near(yaw, 0.2)
  near(pitch, 0.15)
  assert(tile:press(x, y))
  assert(not tile:drag(x + 4, y + 4, 8))
  assert(tile:drag(1000, 2000, 8) and tile:drag(x, y, 8))
  tile:release()
  assert(not tile.dragging and not tile:drag(1000, 2000, 8))
  assert(not tile:press(-500, 0))
  local bounds = tile.bounds
  tile:resize(40, 60)
  assert(tile.bounds == bounds and bounds.x == -20 and bounds.height == 60)
  plane.yaw = math.pi / 2
  assert(not tile:contains(80, 90))
  local a, b = tile:tilt(80, 90, 0.4, 0.3)
  assert(a == 0 and b == 0)
  plane.yaw, plane.pitch, plane.angle = math.pi, 0, 0
  local diffuse, dx, dy = tile:lighting(-0.75, 0, 4)
  near(diffuse, 0.8)
  near(dx, 3)
  near(dy, 0)
  local screen = Layout.rect(0, 0, 120, 120)
  assert(tile:intersects(screen))
  plane.parent = { x = 65 }
  assert(not tile:intersects(screen) and tile:intersects(screen, 6))
  plane.parent.clip = Layout.rect(0, 0, 10, 10)
  assert(not tile:press(145, 90))
  assert(not pcall(tile.resize, tile, -1, 5))
end

-- A positive yaw sends the right edge away, so it draws shorter than the
-- left. A positive pitch sends the top edge away, so the top is narrower.
local turned = { yaw = 0.8, perspective = 200 }
local _, rightTop = Layout.fromLocal(50, -50, turned)
local _, leftTop = Layout.fromLocal(-50, -50, turned)
assert(math.abs(rightTop) < math.abs(leftTop))
local leaning = { pitch = 0.5, perspective = 200 }
local topX = Layout.fromLocal(50, -50, leaning)
local bottomX = Layout.fromLocal(50, 50, leaning)
assert(topX < bottomX)

-- Without a perspective distance a turn only foreshortens.
local x = Layout.fromLocal(50, 0, { yaw = math.pi / 3 })
near(x, 25)
local lx = Layout.toLocal(25, 0, { yaw = math.pi / 3 })
near(lx, 50)

-- Turned over, the face mirrors and still maps back.
local flipped = { x = 100, y = 100, yaw = math.pi, perspective = 400 }
local fx = Layout.fromLocal(20, 0, flipped)
assert(fx < 100)
lx = Layout.toLocal(fx, 100, flipped)
near(lx, 20)

-- Edge on, the card covers nothing. Behind the viewer, nothing is drawn.
assert(Layout.toLocal(100, 100, { x = 100, y = 100, yaw = math.pi / 2 }) == nil)
assert(Layout.fromLocal(-100, 0, { yaw = 1.2, perspective = 10 }) == nil)
local edge = { yaw = math.pi / 2, perspective = 400 }
assert(Layout.toLocal(-1, 0, edge) == nil)
assert(not pcall(Layout.fromLocal, 1, 1, { perspective = 0 }))
assert(not pcall(Layout.toLocal, 1, 1, { perspective = -1 }))
local clipped = { x = 20, clip = Layout.rect(0, 0, 5, 5) }
near(Layout.fromLocal(10, 0, clipped), 30)
assert(Layout.toLocal(30, 0, clipped) == nil)
clipped.parent = clipped
assert(not pcall(Layout.fromLocal, 0, 0, clipped))

-- Picking a tilted card inside a moving tray, up to its edges.
local tray = { x = 50, y = 20 }
local tilted = {
  parent = tray,
  x = 100,
  y = 100,
  pivotX = 30,
  pivotY = 40,
  yaw = 0.5,
  pitch = 0.2,
  perspective = 250,
}
local cards = { { bounds = Layout.rect(0, 0, 60, 80), transform = tilted } }
local inX, inY = Layout.fromLocal(59, 1, tilted)
assert(Layout.pick(cards, inX, inY) == 1)
local outX, outY = Layout.fromLocal(61, 1, tilted)
assert(Layout.pick(cards, outX, outY) == nil)
local cx, cy = Layout.fromLocal(30, 40, tilted)
near(cx, 150)
near(cy, 120)

-- Untilted transforms keep their exact results.
local plain = { x = 10, y = 20, angle = math.pi / 2, scaleX = 2, pivotX = 1 }
local ax, ay = Layout.fromLocal(3, 0, plain)
near(ax, 10)
near(ay, 24)
local bx, by = Layout.toLocal(ax, ay, plain)
near(bx, 3)
near(by, 0)

-- Navigation measures from where a tilted item is drawn. Turned away, the
-- third item's center draws nearer than the second's.
local items = {
  { bounds = Layout.rect(-5, -5, 10, 10) },
  { bounds = Layout.rect(0, 0, 10, 10), transform = { x = 38 } },
  { bounds = Layout.rect(0, 0, 10, 10), transform = { x = 40 } },
}
assert(Layout.neighbor(items, 1, "right") == 2)
items[3].transform.yaw = 1.4
assert(Layout.neighbor(items, 1, "right") == 3)
items[3].transform.yaw = math.pi / 2
assert(Layout.neighbor(items, 1, "right") == 2)
