-- Frame and inclusive section times in milliseconds. Each instance owns
-- its buffers. No hooks or globals are installed in the game's main loop.
local Profiler = {}
Profiler.__index = Profiler

local function sample()
  return { calls = 0, elapsedMs = 0, cpuMs = 0 }
end

function Profiler.new()
  local timer = love and love.timer
  local frame = sample()
  frame.sections = {}
  frame.graphics = nil
  return setmetatable({
    now = timer and timer.getTime or os.clock,
    frame = frame,
    stats = {},
    stack = {},
    depth = 0,
  }, Profiler)
end

local function start(self, target)
  local depth = self.depth + 1
  self.depth = depth
  local slot = self.stack[depth]
  if not slot then
    slot = {}
    self.stack[depth] = slot
  end
  slot.target = target
  slot.cpu = os.clock()
  slot.time = self.now()
end

local function finish(self)
  local slot = self.stack[self.depth]
  local target = slot.target
  target.elapsedMs = target.elapsedMs + (self.now() - slot.time) * 1000
  target.cpuMs = target.cpuMs + (os.clock() - slot.cpu) * 1000
  target.calls = target.calls + 1
  self.depth = self.depth - 1
end

local function clear(target)
  target.calls = 0
  target.elapsedMs = 0
  target.cpuMs = 0
end

function Profiler:beginFrame()
  assert(self.depth == 0, "previous frame is still open")
  clear(self.frame)
  for _, section in pairs(self.frame.sections) do
    clear(section)
  end
  start(self, self.frame)
end

function Profiler:beginSection(name)
  assert(self.depth > 0, "begin a frame first")
  assert(type(name) == "string" and name ~= "", "expected a section name")
  local sections = self.frame.sections
  local section = sections[name]
  if not section then
    section = sample()
    sections[name] = section
  end
  start(self, section)
end

function Profiler:endSection()
  assert(self.depth > 1, "no open section")
  finish(self)
end

function Profiler:endFrame()
  assert(self.depth == 1, "expected an open frame with all sections closed")
  finish(self)
  local graphics = love and love.graphics
  if graphics and graphics.getStats and (not graphics.isActive or graphics.isActive()) then
    self.frame.graphics = graphics.getStats(self.stats)
  else
    self.frame.graphics = nil
  end
  return self.frame
end

function Profiler:reset()
  self.depth = 0
  self.stack = {}
  self.frame.sections = {}
  self.frame.graphics = nil
  clear(self.frame)
end

return Profiler
