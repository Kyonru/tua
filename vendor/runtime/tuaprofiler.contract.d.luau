export type ProfileTime = {
  read calls: number,
  read elapsedMs: number,
  read cpuMs: number,
}
export type FrameProfile = ProfileTime & {
  read sections: { [string]: ProfileTime },
  read graphics: { [string]: number }?,
}
export type FrameProfiler = {
  beginFrame: (self: FrameProfiler) -> (),
  beginSection: (self: FrameProfiler, name: string) -> (),
  endSection: (self: FrameProfiler) -> (),
  endFrame: (self: FrameProfiler) -> FrameProfile,
  reset: (self: FrameProfiler) -> (),
}
declare Profiler: {
  new: () -> FrameProfiler,
}
