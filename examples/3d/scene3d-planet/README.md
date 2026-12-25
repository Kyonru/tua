# Scene3D planet

A small planet, generated from a seed, to walk around. The map is 96 units
across and wraps on both axes: walk off one edge and you come back on the
other. The camera bends the ground down with the square of the distance
from the hiker, so the world falls away on every side like a small planet,
and the far side of the map stays below the horizon. One peak rises above
the rolling hills. Trees stand in groves on the gentle ground, pines higher
up and round trees lower down, with open meadows between them and rocks up
to the snow. Dirt paths join a few places along the gentlest ground and
meet at round clearings, and one climbs to the peak. The hiker is the
island example's: it walks, jumps, glides on a leaf and climbs steep faces
until its stamina runs out.

![The hiker at the start of a dirt path on a meadow of the planet, below the terraced peak, with the ground curving away at the horizon](../../../docs/assets/experimental-3d/planet/planet-walk.png)

## Run

From this directory, use a Tua build with Scene3D and LÖVE 11:

```sh
tua build
love build
```

When using a Tua compiler built in this checkout, run
`../../../target/debug/tua build` for the first command.

| Keyboard | Gamepad | Action |
| --- | --- | --- |
| Arrows or WASD | D-pad or left stick | Walk. Keep pushing into a steep face to climb it |
| Space | Bottom face button | Jump. Hold while falling to glide |
| Q, E | L2, R2 | Turn the camera around the hiker |
| Esc | Guide | Quit |

## How it is built

- `src/planet.tua` makes the heights from noise that repeats every 96
  units: each axis walks once around a circle in two of the four
  dimensions of LÖVE's simplex noise, so a point and the same point a map
  width away get the same height. A smooth bump makes the peak, and its
  highest point is the summit the peak's path climbs to. The heights
  go through `Scene3D.heightmap` with terraces, as a raster that reaches 8
  units past each edge with the heights from the other side, so the hidden
  collider has the same ground on both sides of an edge. The ground's
  style sets `wrap` to the map's size, so its band wobble, dry patches and
  speckle repeat with the map and meet without a seam at the edges.
- `src/paths.tua` joins the start, the peak and up to four places on gentle
  ground with dirt paths. The place nearest the start links first to its
  three nearest places, along routes that keep apart, so its paths leave
  it in different directions. The other places then join by the shortest
  links across the edges, and the peak last, so one path ends at its
  summit. Each link follows the gentlest route that
  [`Grid`'s A\* search](../../../docs/features/square-grids.md#movement-ranges-and-routes)
  finds over whole-unit cells, with no step steeper than 0.7 units. A step
  onto an earlier path costs less and a step beside one costs more, so
  later paths join earlier ones instead of running beside them. The search
  moves between neighboring cells, so a curve comes out as stair steps;
  each cell on a path then moves toward the middle of its neighbors along
  the paths a few times, which rounds the steps into smooth curves. The
  cells where paths end stay put.
- Where three or more paths meet, a round clearing marks a hub, so a
  player who follows any path comes back to a junction they know. If the
  routes meet nowhere, the place nearest the start takes another link and
  the paths are laid again. The paths and clearings draw into the ground's
  material map, and trees and rocks keep off them.
- The map draws as 36 chunks of 16 by 16 units, each from
  [`Scene3D.groundMesh(field, style, region)`](../../../docs/features/experimental-3d/surfaces.md#build-a-large-ground-in-chunks).
  Every tree and rock is built into the chunk it stands in. Each frame,
  `Planet.follow` draws every chunk at whichever of its copies, a whole
  number of map widths apart, lies nearest the point the camera looks at.
- When the hiker crosses an edge, `src/main.tua` carries them back a map
  width with `Hiker.shift`, and moves the camera's target by the same
  amount in the same update, so the view does not jump. Hidden colliders
  near an edge have a copy past it.
- The [curve](../../../docs/features/experimental-3d/cameras.md#bend-the-world-like-a-small-planet)
  has a radius of 80. Flat ground falls below the horizon about 30 units
  ahead of the hiker, well before the map's far side, 48 units away.

## Limits

- There is no sea yet.
- Only the peak stands tall enough to show over the horizon from far away.
  From the far side of the map it can switch between its copies at the
  horizon, in the fog.

The [ground materials plan](../../../docs/plans/scene3d/ground-materials.md)
lists what comes next: level design rules such as cliffs that open with a
new ability, and landmarks that draw a lost player back.

## Test

From the repository root, `make scene3d-planet-replay` replays a walk
across the map's east edge in stock LÖVE and opens a window. It checks that
the hiker comes back on the west side, on the ground, that the camera stays
behind them on every frame, and that the ground on both sides of the edge
draws beside them. It also checks that the heights and the collider repeat
across the edges, that paths take gentle steps and draw along smooth lines
with no tree on them, and that a seed always builds the same planet. On nine seeds it checks the
level design rules: the peak is the highest ground and nothing far from it
comes close; the paths join every place; at least three paths leave each
hub's clearing; the start's path reaches a hub within 60 steps; and one
path climbs to the summit.
