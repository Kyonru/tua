local Baton = require("baton")
local Touch = require("tuatouch")
local t, width, height = 0, 1000, 500
local mouseDown, keyDown = false, false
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
    isDown = function()
      return mouseDown
    end,
  },
  touchpressed = original,
}

local controls = Baton.new({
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
love.mousepressed(100, 200, 1, true)
step(0.02)
assert(controls:pressed("click") and not controls:down("mouse"))
assert(controls:getActiveDevice() == "touch")
mouseDown = false
love.mousereleased(101, 202, 1, true)
love.touchreleased(10, 101, 202)
step(0.02)
assert(controls:pressed("confirm") and controls:released("confirm"))
assert(not controls:pressed("mouse") and controls:released("click"))
step(0.02)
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
