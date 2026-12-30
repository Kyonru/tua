-- Optional LÖVE contact recognizer. Keep platform IDs private and give
-- each stroke a stable number for events, recording and the overlay.
local Touch = {}
Touch.__index = Touch
local mouse = {}
local function length(x, y)
  return math.sqrt(x * x + y * y)
end

local function now()
  return love.timer.getTime()
end

function Touch.new(options)
  options = options or {}
  local self = setmetatable({
    controls = options.controls,
    capture = options.capture,
    mouse = options.mouse,
    slop = options.slop or 0.02,
    holdTime = options.holdTime or 0.45,
    flickSpeed = options.flickSpeed or 0.8,
    active = {},
    counts = {},
    pending = {},
    frame = {},
    serial = 0,
  }, Touch)
  return self
end

-- One held action can have several fingers behind it. Publish only
-- transitions so lifting a secondary finger cannot end another drag.
local function action(self, c, kind, down)
  if c.held[kind] == down then return end
  c.held[kind] = down
  local count = (self.counts[kind] or 0) + (down and 1 or -1)
  self.counts[kind] = count
  if self.controls and count == (down and 1 or 0) then
    self.controls:_gesture(kind, down, c.mouse)
  end
end

local function emit(self, c, kind, t, dx, dy, scale, x, y)
  local e = {
    kind = kind,
    id = c.id,
    owner = c.owner,
    primary = c.primary,
    paired = c.multi == true,
    mouse = c.mouse,
    x = x or c.x,
    y = y or c.y,
    dx = dx or 0,
    dy = dy or 0,
    time = t,
    scale = scale or 1,
    vx = c.vx,
    vy = c.vy,
    speed = length(c.vx, c.vy),
    points = c.points,
  }
  self.pending[#self.pending + 1] = e
  if kind ~= "move" and kind ~= "cancel" and kind ~= "release" then
    action(self, c, kind, true)
    if kind == "tap" or kind == "flick" then
      action(self, c, kind, false)
    end
  end
end

local function record(self, c, kind, t)
  if not self.recording then return end
  local w, h = love.graphics.getDimensions()
  self.origin = self.origin or t
  self.recording[#self.recording + 1] = {
    kind = kind,
    id = c.id,
    mouse = c.mouse,
    x = c.x / w,
    y = c.y / h,
    time = t - self.origin,
  }
end

local function geometry(a, b)
  return (a.x + b.x) / 2, (a.y + b.y) / 2, length(a.x - b.x, a.y - b.y)
end

-- Compare the final positions in a frame. The intermediate distance
-- after only one finger has moved would turn a translation into a pinch.
local function flushPair(self)
  local pair = self.pair
  if not pair or not pair.time then return end
  local t = pair.time
  pair.time = nil
  local x, y, dist = geometry(pair.a, pair.b)
  local a = pair.a
  local dx, dy = x - pair.x, y - pair.y
  if (dx ~= 0 or dy ~= 0) and (a.held.pan or length(dx, dy) >= a.slop) then
    emit(self, a, "pan", t, dx, dy, 1, x, y)
    pair.x, pair.y = x, y
  end
  if dist ~= pair.dist and (a.held.pinch or math.abs(dist - pair.dist) >= a.slop) then
    local ratio = math.max(1, dist) / math.max(1, pair.dist)
    emit(self, a, "pinch", t, 0, 0, ratio, x, y)
    pair.dist = dist
  end
end

-- A hold can become due between two samples in the same update.
local function hold(self, c, t)
  local deadline = c.points[1].time + self.holdTime
  if not c.multi and not c.held.drag and not c.held.hold and t >= deadline then
    emit(self, c, "hold", deadline)
  end
end

function Touch:press(id, x, y, t)
  if self.active[id] then return end
  local controls = self.controls
  if controls then
    if controls._screenInactive or (controls._screenOwner and not controls._attached) then return end
    -- Manually forwarded contacts also belong to the current screen.
    controls._touch = self
  end
  t = t or now()
  local size = math.min(love.graphics.getDimensions())
  self.serial = self.serial + 1
  local c = {
    id = self.serial,
    owner = self.capture and self.capture(x, y) or "",
    primary = not next(self.active),
    mouse = id == mouse,
    x = x,
    y = y,
    vx = 0,
    vy = 0,
    slop = size * self.slop,
    speed = size * self.flickSpeed,
    points = { { x = x, y = y, time = t } },
    held = {},
  }
  if c.primary then
    self.primary = c
    self.x, self.y = x, y
  elseif self.primary and self.primary.owner == c.owner then
    local a = self.primary
    c.multi = true
    if not a.multi then
      hold(self, a, t)
      a.multi = true
      for _, name in ipairs({ "hold", "drag" }) do
        if a.held[name] then action(self, a, name, false) end
      end
      local px, py, dist = geometry(a, c)
      self.pair = { a = a, b = c, x = px, y = py, dist = dist }
    end
  end
  self.active[id] = c
  record(self, c, "press", t)
  emit(self, c, "press", t)
end

local function sample(self, c, x, y, t)
  hold(self, c, t)
  local points = c.points
  local dx, dy = x - c.x, y - c.y
  c.x, c.y = x, y
  if c.primary then self.x, self.y = x, y end
  -- Use a short trailing window. A pause before lifting kills a flick
  -- even when the platform sends no stationary move callbacks.
  local i = c.recent or 1
  while i < #points and t - points[i].time > 0.09 do
    i = i + 1
  end
  c.recent = i
  local p = points[i]
  local elapsed = t - p.time
  if elapsed > 0 and elapsed <= 0.12 then
    c.vx, c.vy = (x - p.x) / elapsed, (y - p.y) / elapsed
  else
    c.vx, c.vy = 0, 0
  end
  points[#points + 1] = { x = x, y = y, time = t }
  if c.multi then
    local pair = self.pair
    if pair and (c == pair.a or c == pair.b) then pair.time = t end
  elseif c.held.drag or length(x - points[1].x, y - points[1].y) > c.slop then
    if c.held.hold then action(self, c, "hold", false) end
    emit(self, c, "drag", t, dx, dy)
  end
  return dx, dy
end

function Touch:move(id, x, y, t)
  local c = self.active[id]
  if not c then return end
  t = t or now()
  local dx, dy = sample(self, c, x, y, t)
  record(self, c, "move", t)
  emit(self, c, "move", t, dx, dy)
end

local function finish(self, id, c, t, kind)
  record(self, c, kind, t)
  emit(self, c, kind, t)
  local pair = self.pair
  if pair and (c == pair.a or c == pair.b) then
    for _, name in ipairs({ "pan", "pinch" }) do
      if pair.a.held[name] then action(self, pair.a, name, false) end
    end
    self.pair = nil
  end
  for name, down in pairs(c.held) do
    if down then action(self, c, name, false) end
  end
  if c.primary then self.primary = nil end
  self.active[id] = nil
end

function Touch:release(id, x, y, t)
  local c = self.active[id]
  if not c then return end
  t = t or now()
  sample(self, c, x, y, t)
  if c.multi then flushPair(self) end
  if not c.multi then
    if c.held.drag and length(c.vx, c.vy) >= c.speed then
      emit(self, c, "flick", t)
    elseif not c.held.drag and not c.held.hold then
      emit(self, c, "tap", t)
    end
  end
  finish(self, id, c, t, "release")
end

function Touch:cancel()
  self.playback = nil
  for id, c in pairs(self.active) do
    finish(self, id, c, now(), "cancel")
  end
end

function Touch:_leaveScreen()
  self:cancel()
  self.frame, self.pending = {}, {}
end

function Touch:record()
  self:cancel()
  self.recording, self.origin = {}, nil
end

function Touch:stopRecording()
  local samples = self.recording or {}
  self.recording = nil
  return samples
end

function Touch:play(samples)
  self:cancel()
  self.playback = { data = samples, index = 1, time = 0 }
end

function Touch:update(dt)
  local playback = self.playback
  local t = now()
  if playback then
    local w, h = love.graphics.getDimensions()
    playback.time = playback.time + dt
    t = playback.time
    local s = playback.data[playback.index]
    while s and s.time <= t do
      local id = s.mouse and mouse or s.id
      if s.kind == "cancel" then
        local c = self.active[id]
        if c then
          hold(self, c, s.time)
          finish(self, id, c, s.time, "cancel")
        end
      elseif s.kind == "press" or s.kind == "move" or s.kind == "release" then
        self[s.kind](self, id, s.x * w, s.y * h, s.time)
      end
      playback.index = playback.index + 1
      s = playback.data[playback.index]
    end
    if not s then self:cancel() end
  end
  flushPair(self)
  for _, c in pairs(self.active) do
    hold(self, c, t)
  end
  if #self.pending > 0 or #self.frame > 0 then
    self.frame, self.pending = self.pending, {}
  end
end

function Touch:events()
  return self.frame
end

function Touch:pointer()
  if not self.x and love.mouse then
    local x, y = love.mouse.getPosition()
    return x, y, false
  end
  return self.x or 0, self.y or 0, self.primary ~= nil
end

local callbacks = {}
function callbacks.touchpressed(self, id, x, y)
  self:press(id, x, y)
end

function callbacks.touchmoved(self, id, x, y)
  self:move(id, x, y)
end

function callbacks.touchreleased(self, id, x, y)
  self:release(id, x, y)
end

function callbacks.mousepressed(self, x, y, button, synthetic)
  if button == 1 and not synthetic then self:press(mouse, x, y) end
end

function callbacks.mousemoved(self, x, y, _, _, synthetic)
  if synthetic then return end
  if not next(self.active) then self.x, self.y = x, y end
  self:move(mouse, x, y)
end

function callbacks.mousereleased(self, x, y, button, synthetic)
  if button == 1 and not synthetic then self:release(mouse, x, y) end
end

function callbacks.focus(self, focused)
  if not focused then self:cancel() end
end

callbacks.resize = Touch.cancel

local function wrap(self, name, callback, previous)
  local function wrapper(...)
    local live = not self.playback or name == "focus" or name == "resize"
    if live and self.wrappers and self.wrappers[name] == wrapper then
      callback(self, ...)
    end
    if previous then return previous(...) end
  end
  return wrapper
end

function Touch:attach()
  if self.wrappers then return end
  if self.controls then self.controls._touch = self end
  self.wrappers, self.previous = {}, {}
  for name, callback in pairs(callbacks) do
    if self.mouse or name:sub(1, 5) ~= "mouse" then
      self.previous[name] = love[name]
      self.wrappers[name] = wrap(self, name, callback, love[name])
      love[name] = self.wrappers[name]
    end
  end
end

function Touch:detach()
  self:cancel()
  for name, wrapper in pairs(self.wrappers or {}) do
    if love[name] == wrapper then love[name] = self.previous[name] end
  end
  if self.controls and self.controls._touch == self then
    self.controls._touch, self.controls._syntheticMouse = nil, nil
  end
  self.wrappers, self.previous = nil, nil
end

function Touch:draw()
  local g = love.graphics
  g.push("all")
  g.setColor(0.2, 1, 0.9, 0.9)
  for _, c in pairs(self.active) do
    local points = c.points
    for i = 2, #points do
      local a, b = points[i - 1], points[i]
      g.line(a.x, a.y, b.x, b.y)
    end
    g.circle("line", c.x, c.y, c.slop)
    g.print(c.id .. " " .. c.owner, c.x + c.slop, c.y)
  end
  g.pop()
end

return Touch
