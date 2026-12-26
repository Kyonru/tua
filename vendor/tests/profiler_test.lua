local Profiler = require("tuaprofiler")
local previous = love
local time = 0
local active = true
local buffer
love = {
  timer = {
    getTime = function()
      return time
    end,
  },
  graphics = {
    isActive = function()
      return active
    end,
    getStats = function(stats)
      assert(buffer == nil or stats == buffer)
      buffer = stats
      stats.drawcalls = 42
      return stats
    end,
  },
}
local p = Profiler.new()
assert(not pcall(p.endFrame, p))
assert(not pcall(p.beginSection, p, "bad"))
p:beginFrame()
assert(not pcall(p.beginFrame, p))
assert(not pcall(p.endSection, p))
p:beginSection("draw")
time = 1
p:beginSection("pins")
assert(not pcall(p.endFrame, p))
time = 1.25
p:endSection()
p:endSection()
p:beginSection("draw")
time = 1.5
p:endSection()
local result = p:endFrame()
assert(result.cpuMs >= 0 and result.elapsedMs == 1500)
assert(result.sections.draw.calls == 2 and result.sections.draw.elapsedMs == 1500)
assert(result.sections.pins.elapsedMs == 250 and result.graphics.drawcalls == 42)
p:beginFrame()
assert(p:endFrame() == result and result.sections.draw.calls == 0)
active = false
p:beginFrame()
assert(p:endFrame().graphics == nil)
p:beginFrame()
p:beginSection("aborted")
p:reset()
love = nil
p:beginFrame()
assert(next(p:endFrame().sections) == nil)
local plain = Profiler.new()
plain:beginFrame()
assert(plain:endFrame().graphics == nil)
love = previous
