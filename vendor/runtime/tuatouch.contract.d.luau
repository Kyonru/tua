export type TouchPoint = { x: number, y: number, time: number }
export type TouchSample = {
  mouse: boolean?,
  id: number,
  kind: "press" | "move" | "release" | "cancel",
  x: number,
  y: number,
  time: number,
}
export type TouchEvent = {
  id: number,
  primary: boolean,
  paired: boolean,
  mouse: boolean,
  owner: string,
  kind: "press" | "move" | "release" | "cancel" | "tap" | "hold" | "drag" | "flick" | "pan" | "pinch",
  x: number,
  y: number,
  dx: number,
  dy: number,
  vx: number,
  vy: number,
  speed: number,
  scale: number,
  time: number,
  points: { TouchPoint },
}
export type TouchOptions = {
  read controls: Input?,
  read mouse: boolean?,
  read slop: number?,
  read holdTime: number?,
  read flickSpeed: number?,
  read capture: ((x: number, y: number) -> string)?,
}
export type TouchPlayer = {
  attach: (self: TouchPlayer) -> (),
  detach: (self: TouchPlayer) -> (),
  update: (self: TouchPlayer, dt: number) -> (),
  press: (self: TouchPlayer, id: unknown, x: number, y: number, time: number?) -> (),
  move: (self: TouchPlayer, id: unknown, x: number, y: number, time: number?) -> (),
  release: (self: TouchPlayer, id: unknown, x: number, y: number, time: number?) -> (),
  cancel: (self: TouchPlayer) -> (),
  events: (self: TouchPlayer) -> { TouchEvent },
  pointer: (self: TouchPlayer) -> (number, number, boolean),
  draw: (self: TouchPlayer) -> (),
  record: (self: TouchPlayer) -> (),
  stopRecording: (self: TouchPlayer) -> { TouchSample },
  play: (self: TouchPlayer, samples: { TouchSample }) -> (),
}
declare Touch: {
  new: (options: TouchOptions?) -> TouchPlayer,
}
