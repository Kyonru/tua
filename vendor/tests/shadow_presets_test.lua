local daylight = require("tuascene3d_daylight")
local world = { solids = {} }
daylight.attach(world, nil)
local sun = world.sun
local function check(name, resolution, filter, enabled)
  sun:setShadowPreset(name)
  local settings = sun:getShadows()
  assert(
    settings.enabled == enabled and settings.resolution == resolution and settings.filter == filter
  )
  sun.dirty = false
  sun:setShadowPreset(name)
  assert(not sun.dirty)
end
check("high", 2048, "soft", true)
check("off", 512, "hard", false)
check("handheld", 512, "hard", true)
assert(not pcall(sun.setShadowPreset, sun, "unknown"))
assert(sun:getShadows().resolution == 512)
sun:setShadows({ filter = "soft" })
assert(sun:getShadows().filter == "soft" and not sun.dirty)
check("balanced", 1024, "soft", true)
