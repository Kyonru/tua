export type SurfaceGrid = {
  draw: (self: SurfaceGrid, surface: LayoutSurface, texture: Canvas | Image, shader: Shader, grow: number?) -> boolean,
  release: (self: SurfaceGrid) -> (),
}
export type SurfaceCache = {
  get: (self: SurfaceCache, key: string) -> Canvas,
  clear: (self: SurfaceCache) -> (),
}
declare Surface2D: {
  read vertexShader: string,
  grid: (columns: number, rows: number) -> SurfaceGrid,
  cache: (capacity: number, paint: (key: string) -> Canvas) -> SurfaceCache,
}
