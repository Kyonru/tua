-- Named offsets. Only explicit targets and grouped effects have an owner.
local Effects = {}
local Group = {}
Group.__index = Group
local Effect = {}
Effect.__index = Effect

local function check(value)
  assert(type(value) == "number" and math.abs(value) < math.huge, "expected a finite motion value")
  return value
end

local function positive(value)
  assert(check(value) > 0, "expected a positive motion value")
  return value
end

local function delta(dt)
  assert(check(dt) >= 0, "motion delta must be nonnegative")
end

-- A clock for named phases. Snapshot the boundaries so the same declaration
-- can drive several independent actors. Crossing an entire phase in one tick
-- still reports its entry, without running callbacks from inside the clock.
local Sequence = {}
Sequence.__index = Sequence

function Effects.sequence(steps, delay)
  assert(type(steps) == "table" and #steps > 0, "expected at least one motion phase")
  local names, ends, indices = {}, {}, {}
  local total = 0
  for i = 1, #steps do
    local step = steps[i]
    local name = step.name
    assert(
      type(name) == "string" and name ~= "" and not indices[name],
      "expected a unique phase name"
    )
    local finish = check(total + positive(step.duration))
    assert(finish > total, "motion phase too short for the sequence")
    names[i], ends[i], indices[name] = name, finish, i
    total = finish
  end
  local self = setmetatable({ names = names, ends = ends, indices = indices }, Sequence)
  self:reset(delay)
  return self
end

function Sequence:reset(delay)
  if delay == nil then
    delay = 0
  end
  delta(delay)
  self.delay = delay
  self.index = delay > 0 and 0 or 1
  self.phase = self.names[self.index]
  self.elapsed, self.progress = 0, 0
  self.first, self.last = 1, 0
end

function Sequence:update(dt)
  delta(dt)
  -- Repeated fractional ticks can land just short of an exact boundary.
  -- Allow a billionth of this tick, never advancing a paused clock.
  local tolerance = dt * 1e-9
  self.first = self.last + 1
  if self.delay - dt > tolerance then
    self.delay = self.delay - dt
    return
  end
  local i = math.max(1, self.index)
  local ends = self.ends
  local t = math.min(ends[#ends], self.elapsed + math.max(0, dt - self.delay))
  while ends[i] and ends[i] - t <= tolerance do
    t = math.max(t, ends[i])
    i = i + 1
  end
  self.delay, self.elapsed = 0, t
  self.index, self.last = i, math.min(i, #ends)
  self.phase = self.names[i]
  local start = ends[i - 1] or 0
  self.progress = ends[i] and (t - start) / (ends[i] - start) or 1
end

function Sequence:entered(name)
  local i = self.indices[name]
  return i ~= nil and i >= self.first and i <= self.last
end

function Sequence:isFinished()
  return self.index > #self.ends
end

-- Sample expensive visual work independently of the animation clock.
-- Keep the original beat through uneven frame times, dropping missed draws.
local Cadence = {}
Cadence.__index = Cadence

function Effects.cadence(fps)
  local period = fps == nil and 0 or check(1 / positive(fps))
  return setmetatable({ period = period }, Cadence)
end

function Cadence:reset()
  self.origin, self.last, self.tick = nil, nil, nil
end

function Cadence:due(now, visible)
  check(now)
  if visible == false then
    self:reset()
    return false
  end
  if self.period == 0 then
    return true
  end
  if not self.origin or now < self.last then
    self.origin, self.tick = now, -1
  end
  self.last = now
  local tick = math.floor((now - self.origin) / self.period + 1e-9)
  if tick <= self.tick then
    return false
  end
  self.tick = tick
  return true
end

-- Consume only the frozen part of a frame. A second impact can extend
-- the pause without adding the durations of simultaneous contacts.
local HitStop = {}
HitStop.__index = HitStop

function Effects.hitStop()
  return setmetatable({ remaining = 0 }, HitStop)
end

function HitStop:trigger(seconds)
  delta(seconds)
  self.remaining = math.max(self.remaining, seconds)
end

function HitStop:update(dt)
  delta(dt)
  local frozen = math.min(dt, self.remaining)
  self.remaining = self.remaining - frozen
  return dt - frozen
end

function HitStop:reset()
  self.remaining = 0
end

local tau = 2 * math.pi
local presets = {
  oscillate = { field = "value", amplitude = 1, frequency = 1 },
  bob = { field = "y", amplitude = 6, frequency = 1 },
  sway = { field = "rotation", amplitude = 0.1, frequency = 0.5 },
  orbit = { field = "x", second = "y", amplitude = 24, frequency = 0.5 },
  bounce = { field = "y", amplitude = 12, frequency = 1 },
  punch = { field = "scale", strength = 0.2, duration = 0.25 },
  recoil = { field = "x", strength = 8, duration = 0.18 },
  squash = { field = "scaleX", second = "scaleY", strength = 0.2, duration = 0.2 },
  shake = { field = "x", second = "y", strength = 6, duration = 0.3, frequency = 24 },
}

function Effects.group()
  return setmetatable({ active = {} }, Group)
end

Effects.default = Effects.group()

local function attach(self)
  if self.group and not self.index then
    local list = self.group.active
    self.index = #list + 1
    list[self.index] = self
  end
end

local function detach(self)
  if self.index then
    local group = self.group
    local list = group.active
    if group.visiting then
      -- A target setter can stop any effect, including one still to come.
      list[self.index] = false
      group.dirty = true
    else
      local last = list[#list]
      list[self.index] = last
      last.index = self.index
      list[#list] = nil
    end
    self.index = nil
  end
end

-- Apply only this effect's change. Other offsets on the same field survive
-- completion and cancellation. Absolute gameplay coordinates stay separate.
local function publish(self, x, y)
  local object, revision = self.object, self.revision
  local dx = x - self.value
  -- Commit each component before invoking a setter. A nested stop or reset
  -- can then undo exactly the offset already applied.
  self.value = x
  if self.second then
    self.x = x
  end
  if object and dx ~= 0 then
    object[self.field] = object[self.field] + dx
  end
  if self.second and revision == self.revision then
    local dy = y - self.y
    self.y = y
    if object and dy ~= 0 then
      object[self.second] = object[self.second] + dy
    end
  end
end

local function sample(self, t)
  local kind = self.kind
  if self.duration then
    local u = t / self.duration
    -- Absorb accumulated rounding at the end of an exact number of frames.
    if u >= 1 - 1e-12 then
      self.finished = true
      detach(self)
      publish(self, 0, 0)
      return
    end
    local amount = self.amount * (1 - u) ^ 2
    if kind == "shake" then
      local phase = t * self.speed
      publish(self, amount * math.sin(phase), amount * math.sin(phase * 1.37))
    elseif kind == "squash" then
      local size = self.amount * math.sin(u * math.pi)
      publish(self, size, -size)
    elseif kind == "recoil" then
      publish(self, -amount)
    else
      publish(self, amount * math.sin(u * tau * 1.5))
    end
  elseif kind == "damp" then
    self.value = check(self.target) + (self.value - self.target) * math.exp(-self.rate * t)
  elseif kind == "decay" then
    self.value = self.initial * (1 - math.exp(-self.rate * t)) / self.rate
  else
    local phase = self.phase + self.speed * t
    if kind == "orbit" then
      publish(self, self.amount * math.cos(phase), self.amount * math.sin(phase))
    elseif kind == "bounce" then
      publish(self, -self.amount * math.abs(math.sin(phase / 2)))
    else
      publish(self, self.amount * math.sin(phase))
    end
  end
end

function Effects.new(kind, first, second)
  local self = setmetatable({ kind = kind, value = 0, y = 0 }, Effect)
  if kind == "damp" or kind == "decay" then
    self.initial = check(first)
    self.rate = positive(second or 8)
  else
    local preset = presets[kind]
    self.field, self.second = preset.field, preset.second
    local options = first or {}
    if second ~= nil or options[self.field] ~= nil or (self.second and options[self.second] ~= nil) then
      check(first[self.field])
      if self.second then
        check(first[self.second])
      end
      self.object = first
      options = second or {}
    end
    self.group = options.group or (self.object and Effects.default)
    if self.group then
      assert(getmetatable(self.group) == Group, "expected a motion group")
    end
    if preset.duration then
      self.duration = positive(options.duration or preset.duration)
      self.amount = check(options.strength or preset.strength)
    else
      self.amount = check(options.amplitude or preset.amplitude)
      self.phase = check(options.phase or 0)
    end
    if preset.frequency then
      self.speed = tau * positive(options.frequency or preset.frequency)
    end
  end
  self:reset()
  return self
end

function Effect:reset()
  self.revision = (self.revision or 0) + 1
  self.time, self.finished, self.paused = 0, false, false
  if self.kind == "damp" then
    self.target, self.value = self.initial, self.initial
  else
    sample(self, 0)
  end
  attach(self)
end

function Effect:pause()
  self.paused = true
end

function Effect:resume()
  self.paused = false
end

function Effect:isFinished()
  return self.finished
end

function Effect:stop()
  self.revision = self.revision + 1
  detach(self)
  self.finished = true
  publish(self, 0, 0)
end

local function advance(self, dt)
  if not self.paused and not self.finished then
    self.time = self.time + dt
    sample(self, self.kind == "damp" and dt or self.time)
  end
end

function Effect:update(dt)
  assert(not self.index, "advance a managed effect through its group")
  delta(dt)
  advance(self, dt)
  if self.second then
    return self.x, self.y
  end
  return self.value
end

local function visit(list, action, dt)
  for i = #list, 1, -1 do
    if list[i] then
      action(list[i], dt)
    end
  end
end

local function dispatch(group, action, dt)
  local list = group.active
  local outer = group.visiting
  group.visiting = action
  local ok, err = pcall(visit, list, action, dt)
  group.visiting = outer
  if not outer and group.dirty then
    local kept = 0
    for i = 1, #list do
      local effect = list[i]
      if effect then
        kept = kept + 1
        list[kept] = effect
        effect.index = kept
      end
    end
    for i = #list, kept + 1, -1 do
      list[i] = nil
    end
    group.dirty = false
  end
  if not ok then
    error(err, 0)
  end
end

function Group:update(dt)
  delta(dt)
  assert(not self.visiting, "cannot update a motion group recursively")
  if not self.paused then
    dispatch(self, advance, dt)
  end
end

function Group:pause()
  self.paused = true
end

function Group:resume()
  self.paused = false
end

function Group:clear()
  if self.visiting ~= Effect.stop then
    dispatch(self, Effect.stop)
  end
end

return Effects
