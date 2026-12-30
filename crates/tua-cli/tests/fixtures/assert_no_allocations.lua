-- LuaJIT includes trace compilation in collectgarbage("count"). Drop existing
-- traces and pause compilation only while measuring the Lua allocations.
return function(label, count, run)
  local compiling = jit and jit.status()
  if compiling then
    jit.off()
    jit.flush()
  end
  run()
  collectgarbage()
  collectgarbage("stop")
  run()
  local before = collectgarbage("count")
  for _ = 1, count do
    run()
  end
  local allocated = collectgarbage("count") - before
  collectgarbage("restart")
  if compiling then
    jit.on()
  end
  assert(allocated == 0, label .. " allocated " .. allocated .. " KiB")
end
