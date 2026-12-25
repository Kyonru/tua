# Scene3D planet

A small planet, generated from a seed, to walk around. The map is 96 units
across and wraps on both axes: walk off one edge and you come back on the
other. The camera bends the ground down with the square of the distance
from the hiker, so the world falls away on every side like a small planet,
and the far side of the map stays below the horizon. One peak rises above
the rolling hills. Trees stand in groves on the gentle ground, pines higher
up and round trees lower down, with open meadows between them and rocks up
to the snow. Dirt paths join a few places along the gentlest ground and
meet at round clearings. A sheer cliff rings the top of the peak, a gate
the hiker cannot climb with the stamina they start with, and one path ends
at its foot. Pairs of climbing gloves lie on the paths past the first
junction: taking a pair gives the stamina to climb the cliff, and the other
pairs go away. The hiker is the island example's: it walks, jumps, glides
on a leaf and climbs steep faces until its stamina runs out.

![The hiker at the end of a dirt path, at the foot of the sheer cliff that rings the planet's snowy peak, with a trail running up to the summit above the cliff](../../../docs/assets/experimental-3d/planet/planet-walk.png)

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
  highest point is the summit. The heights
  go through `Scene3D.heightmap` with terraces, as a raster that reaches 8
  units past each edge with the heights from the other side, so the hidden
  collider has the same ground on both sides of an edge. The ground's
  style sets `wrap` to the map's size, so its band wobble, dry patches and
  speckle repeat with the map and meet without a seam at the edges.
- A cliff 4.8 units tall rings the peak 13 units from the middle of its
  rise: every height sample inside the ring stands 4.8 units higher, so
  each ground facet that crosses it rises that much within a unit or so,
  too steep to stand on anywhere. Within 2 units of the ring the ground
  follows the peak's smooth slope, without hills or terraces, and blends
  back into them by 4 units, so the cliff is about as tall all the way
  around. Trees and rocks keep 3.5 units from it.
- The hiker starts with two pips of stamina, and the cliff is a gate:
  with a jump, two pips get them over a cliff 3.2 units tall but not one
  3.6 tall, and four pips get them over this one. The foot of the gate is where the climb is lowest within 60
  degrees of the direction toward the start.
- Pairs of climbing gloves lie 10 units along each path that leaves the
  hub the paths reach first from the start, but the one back toward the
  start, so whichever way the player goes on from there, they soon find a
  pair. `src/gloves.tua` spins each pair at its copy nearest the hiker, so
  the pairs show and can be taken across the edges. Taking any pair adds
  two pips and takes the other pairs away: one key item in several places.
- `src/paths.tua` joins the start, the gate's foot and up to four places
  on gentle ground with dirt paths. The place nearest the start links
  first to its three nearest places, along routes that keep apart, so its
  paths leave it in different directions. The other places then join by
  the shortest links across the edges, and the gate's foot last, so one
  path ends there. Above the cliff, a trail of its own climbs from the
  top of the gate to the summit, with steps up to 1.15 units, about the
  steepest the hiker can walk. Each link follows the gentlest route that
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
- Nothing remembers the gloves: each run starts without them.
- Only the peak stands tall enough to show over the horizon from far away.
  From the far side of the map it can switch between its copies at the
  horizon, in the fog.

The [ground materials plan](../../../docs/plans/scene3d/ground-materials.md)
lists what comes next: landmarks that draw a lost player back, and a
sea.

## Test

From the repository root, `make scene3d-planet-replay` replays a walk
across the map's east edge in stock LÖVE and opens a window. It checks that
the hiker comes back on the west side, on the ground, that the camera stays
behind them on every frame, and that the ground on both sides of the edge
draws beside them. Then the hiker tries the gate at its foot: with the
stamina they start with and a jump, they do not get up. They walk into a
pair of gloves, which takes every pair away and gives two more pips, and
with those they get up. A pair also moves to its copy across an edge when
the hiker is on the other side. It also checks that the heights and the collider repeat
across the edges, that paths take gentle steps and draw along smooth lines
with no tree on them, that no tree or rock stands by the cliff, and that a
seed always builds the same planet. On ten seeds it checks the level
design rules: the peak is the highest ground and nothing far from it comes
close; the paths and the climb up the gate join every place; at least
three paths leave each hub's clearing; the start's path reaches a hub
within 60 steps; the gate rings the summit and its trail, one path ends at
its foot and one trail climbs to the summit; the climb up the gate is
taller than the start's stamina reaches everywhere around it, and short
enough for four pips at its foot; and at least two pairs of gloves lie
past the first hub, on different paths outside the gate, within 70 route
steps of the start.
