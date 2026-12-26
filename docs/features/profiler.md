---
icon: lucide/activity
---

# Frame profiler

Use `Profiler.new()` to measure a frame directly on the target device.
The runtime is bundled when referenced. In plain Lua, use
`local Profiler = require("tuaprofiler")`.

```tua
local profiler = Profiler.new()

function love.update(dt: number)
  profiler:beginFrame()
  profiler:beginSection("physics")
  -- Advance the world here.
  profiler:endSection()
end

function love.draw()
  profiler:beginSection("draw")
  -- Draw the scene here.
  profiler:endSection()
  local frame = profiler:endFrame()
  local graphics = frame.graphics
  if graphics then
    love.graphics.print(string.format("%.2f ms CPU, %d draws", frame.cpuMs, graphics.drawcalls))
  end
end
```

Pair one `beginFrame()` with one `endFrame()`. If drawing may be skipped,
put both calls in a callback that always finishes. Close nested sections
in reverse order with `endSection()`. Call `reset()` after an interrupted
frame to discard the open stack and all measurements.

The returned `FrameProfile` is reused on the next frame. Copy the numbers
you want to keep. `frame.sections.physics` and other named sections expose
`calls`, `cpuMs` and `elapsedMs`. Multiple calls with one name accumulate.
An outer section includes its children. Use stable names because each
distinct name retains a counter until reset.

`cpuMs` measures process CPU time with `os.clock`. `elapsedMs` uses
`love.timer.getTime` when available and falls back to process CPU time.
`graphics` holds LÖVE's frame counters at the end of the measured region
or `nil` without active graphics. Draw timings include CPU work and driver
waits. They cannot isolate GPU execution. The sample above ends before
presentation and the overlay. For full-loop timing and sampled stacks,
see [VS Code capture](../tooling/debugging/profiling.md).

See the [runnable example](https://github.com/Kyonru/tua-lang/blob/main/examples/features/src/profiler.tua).
