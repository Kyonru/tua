local Baton = require("baton")
local Touch = require("tuatouch")
local t, width, height = 0, 1000, 500
local mouseDown, keyDown = false, false
local mouseX = 0
local original = function()
  return "forwarded"
end
love = {
  timer = {
    getTime = function()
      return t
    end,
  },
  graphics = {
    getDimensions = function()
      return width, height
    end,
  },
  keyboard = {
    isDown = function()
      return keyDown
    end,
  },
  mouse = {
    getPosition = function()
      return mouseX, 0
    end,
    isDown = function()
      return mouseDown
    end,
  },
  touchpressed = original,
}

local controls = Baton.new({
  pointer = true,
  controls = {
    click = { "touch:press" },
    confirm = { "key:return", "touch:tap" },
    hold = { "touch:hold" },
    drag = { "touch:drag" },
    cast = { "touch:flick" },
    pan = { "touch:pan" },
    zoom = { "touch:pinch" },
    mouse = { "mouse:1" },
  },
})
local gestures = Touch.new({
  controls = controls,
  mouse = true,
  capture = function(x)
    return x < width / 2 and "card" or "board"
  end,
})
local function step(dt)
  t = t + dt
  gestures:update(dt)
  controls:update()
end

controls:attach()
gestures:attach()
gestures:attach()
assert(love.touchpressed(10, 100, 200) == "forwarded")
mouseDown = true
mouseX = 100
love.mousepressed(100, 200, 1, true)
step(0.02)
assert(controls:pressed("click") and not controls:down("mouse"))
assert(controls:getActiveDevice() == "touch")
mouseDown = false
mouseX = 101
love.mousereleased(101, 202, 1, true)
love.touchreleased(10, 101, 202)
step(0.02)
assert(controls:pressed("confirm") and controls:released("confirm"))
assert(not controls:pressed("mouse") and controls:released("click"))
assert(controls:getActiveDevice() == "touch")
mouseX = 200
love.mousemoved(200, 202, 99, 0, false)
step(0.02)
assert(controls:getActiveDevice() == "kbm", "real mouse movement resumes after touch")
assert(not controls:pressed("confirm") and #gestures:events() == 0)

keyDown = true
step(0.01)
love.touchpressed(1, 20, 20)
love.touchreleased(1, 20, 20)
step(0.01)
assert(controls:down("confirm") and not controls:released("confirm"))
keyDown = false
step(0.01)

gestures:record()
love.touchpressed(20, 100, 200)
step(0.04)
love.touchmoved(20, 250, 175)
step(0.02)
assert(controls:down("drag"))
love.touchreleased(20, 700, 100)
step(0.01)
assert(controls:pressed("cast") and controls:released("cast"))
local events = gestures:events()
local flick = events[#events - 1]
assert(flick.kind == "flick" and flick.owner == "card" and #flick.points == 3)
assert(flick.vx > 9000 and flick.vy < 0)
local samples = gestures:stopRecording()
width, height = width / 2, height / 2
gestures:play(samples)
step(0.07)
assert(controls:pressed("cast") and controls:released("drag"))
events = gestures:events()
assert(events[#events].x == 350 and events[#events].y == 50)

love.mousepressed(30, 20, 1, false)
step(0.5)
assert(controls:pressed("hold") and controls:getActiveDevice() == "kbm")
love.mousereleased(30, 20, 1, false)
step(0.01)
assert(controls:released("hold") and not controls:pressed("confirm"))
love.touchpressed(1, 100, 0)
step(0.01)
love.touchmoved(1, 110, 0)
step(0.25)
love.touchreleased(1, 110, 0)
step(0.01)
assert(not controls:pressed("cast"), "a pause stops a flick")

love.touchpressed(1, 300, 50)
love.touchpressed(2, 350, 50)
love.touchmoved(2, 400, 60)
step(0.01)
assert(controls:down("pan") and controls:down("zoom"))
local x, y = gestures:pointer()
assert(x == 300 and y == 50, "second contact never takes the first pointer")
love.touchreleased(2, 400, 60)
step(0.01)
assert(controls:down("click") and controls:released("zoom"))
love.touchreleased(1, 300, 50)
step(0.01)
assert(not controls:pressed("confirm") and not controls:pressed("cast"))
love.touchpressed(1, 100, 50)
love.touchpressed(2, 350, 50)
love.touchmoved(2, 400, 60)
step(0.01)
assert(not controls:down("zoom"), "different owners do not pair")
love.focus(false)
step(0.01)
assert(controls:released("click") and not controls:pressed("confirm"))
love.touchpressed(1, 100, 50)
step(0.01)
controls:_screenInput(false)
controls:_screenInput(true)
assert(not controls:down("click"), "a screen release clears the contact")
gestures:detach()
love.mousepressed(100, 100, 1, true)
step(0.01)
assert(controls:pressed("mouse"), "detaching restores normal mouse handling")
controls:detach()
assert(love.touchpressed == original)

-- The two callbacks describe a translation in one frame. The separation
-- is temporarily smaller between callbacks, but never changes on screen.
local pair = Touch.new({ controls = controls })
pair:press(1, 300, 50)
pair:press(2, 400, 50)
pair:move(1, 330, 60)
pair:move(2, 430, 60)
pair:update(0.01)
controls:update()
assert(controls:pressed("pan") and not controls:pressed("zoom"))
local pan = pair:events()[#pair:events()]
assert(pan.kind == "pan" and pan.dx == 30 and pan.dy == 10)
assert(pair:events()[2].paired and not pair:events()[1].paired)
pair:move(1, 310, 60)
pair:move(2, 450, 60)
pair:release(1, 310, 60)
pair:release(2, 450, 60)
pair:update(0.01)
controls:update()
assert(controls:pressed("zoom") and controls:released("zoom"))
local gesturesSeen = {}
for _, e in ipairs(pair:events()) do
  if e.kind == "pan" or e.kind == "pinch" then
    table.insert(gesturesSeen, e)
  end
end
assert(#gesturesSeen == 1 and gesturesSeen[1].scale == 1.4)

-- A single playback step can cross both the hold deadline and a drag.
gestures:attach()
gestures:record()
love.mousepressed(20, 40, 1, false)
step(0.5)
t = t + 0.02
love.mousemoved(100, 40, 80, 0, false)
t = t + 0.03
love.mousereleased(150, 40, 1, false)
step(0.01)
local mouseStroke = gestures:stopRecording()
for _, dt in ipairs({ 0.01, 0.56 }) do
  gestures:play(mouseStroke)
  local kinds = {}
  local holds = 0
  for _ = 1, math.ceil(0.56 / dt) do
    step(dt)
    if controls:pressed("hold") then holds = holds + 1 end
    for _, e in ipairs(gestures:events()) do
      assert(e.mouse and controls:getActiveDevice() == "kbm")
      if e.kind == "hold" then assert(e.time == 0.45) end
      table.insert(kinds, e.kind)
    end
  end
  assert(holds == 1 and not controls:down("hold"))
  assert(table.concat(kinds, ",") == "press,hold,drag,move,drag,flick,release")
end
gestures:detach()

-- Leaving a screen cancels its contacts. A new visit must never see
-- a tap that started while the screen was covered or absent.
local Screens = require("tuascreens")
for _, attached in ipairs({ true, false }) do
  local screenInput = Baton.new({ controls = { buy = { "touch:tap" }, held = { "touch:press" } } })
  local contacts = Touch.new({ controls = screenInput })
  if attached then contacts:attach() end
  local stack = Screens.new()
  local shop = { controls = screenInput }
  local function tick()
    contacts:update(0.01)
    stack:update(0.01)
  end
  stack:push(shop)
  tick()
  contacts:press(1, 100, 200)
  tick()
  assert(screenInput:down("held"))
  stack:push({})
  tick()
  contacts:press(2, 100, 200)
  stack:pop()
  tick()
  assert(not screenInput:down("held"))
  stack:pop()
  if attached then
    love.touchpressed(3, 100, 200)
  else
    contacts:press(3, 100, 200)
  end
  tick()
  stack:push(shop)
  tick()
  contacts:release(3, 100, 200)
  tick()
  assert(not screenInput:pressed("buy") and #contacts:events() == 0)
  contacts:press(4, 100, 200)
  contacts:release(4, 100, 200)
  tick()
  assert(screenInput:pressed("buy"))
  stack:close()
  contacts:detach()
end
