---
icon: lucide/globe
---

# Ground materials and a small planet

**Status: phases 1 to 6 are done on the Mac and wait for a run on the
handheld. Phase 7, a generated small planet, is under way: the planet
example walks across its wrapping map on the Mac, its ground repeats
without a seam, paths join its places and meet at hubs, a cliff rings
the summit as a gate, and climbing gloves past the first hub open it.
Landmarks and a sea are next.**
This plan follows the
[terrain plan](terrain.md), which shapes the ground from a height map and
paints exceptions in LDtk. This one chooses what covers the ground by rules,
so the same rules can cover a generated planet that nobody paints by hand.
The island example is the reference game until the planet has one of its
own.

## Goal

Most of the ground takes its look from its shape: sand at the waterline,
grass on gentle ground, rock where it is too steep to walk, snow on high
peaks. Painting is for exceptions such as paths and flower beds. The same
rules work on the island, on a generated world that wraps around, and on a
small planet with a round horizon. Drawing the ground costs the same however
many materials a world uses, and fits the handheld's budget.

## What other games and engines do

- **Unity** blends painted weight maps of terrain layers, four layers to a
  pass, and recommends at most four layers on each terrain tile. Past a
  base map distance it draws one pre-blended, low-resolution image instead.
  See [Terrain Layers](https://docs.unity3d.com/Manual/class-TerrainLayer.html).
- **Unreal** builds a shader for each landscape component from the layers
  painted on it, and
  [runtime virtual texturing](https://dev.epicgames.com/documentation/unreal-engine/runtime-virtual-texturing-in-unreal-engine?lang=en-US)
  caches the blended result instead of blending every frame.
- **Terrain3D** for Godot stores a base texture, an overlay texture and a
  blend amount for each vertex in 32 bits, and each pixel blends two textures
  from an array of up to 32. See its
  [control map format](https://terrain3d.readthedocs.io/en/latest/docs/controlmap_format.html).
- **A Short Hike**, from its developer's
  [GDC postmortem](https://www.youtube.com/watch?v=ZW8gWgpptI8):
  - At 12:00: a triplanar shader picks the texture from the surface normal,
    so reshaping valleys and mountains needs no retexturing. Beaches and
    paths are painted with Unity's terrain tools, with the blending changed
    to give sharp edges.
  - From 05:00 to 09:00: the world renders to a small texture that is scaled
    up with point filtering. A mostly unlit shader keeps shading flat,
    because big pixels make any noise obvious. A stair-stepped light ramp,
    shifted toward white, keeps lit colors close to the palette. Post effects
    add fog, then edge detection that outlines distant silhouettes, then a
    blue tint in the shadows.
  - From 11:00 to 14:00: virtual cameras for each zone, blending as the
    player walks between them, and an editor tool for rivers and waterfalls.
- **Animal Crossing** bends its world along one axis in the vertex shader,
  so the ground falls away over a near horizon while the map and its physics
  stay flat. See
  [this look at New Leaf's world](https://80.lv/articles/this-is-your-reminder-that-animal-crossing-new-leaf-s-world-is-a-cylinder/).
- **Planets** are usually a cube whose faces are grids pushed out onto a
  sphere, with heights from 3D noise so the faces meet without seams. See
  [Making Worlds: Of Spheres and Cubes](https://acko.net/blog/making-worlds-1-of-spheres-and-cubes/).

## Decisions

- **Materials, not pixels.** Rules and paint choose a material for each
  facet. A material is a color and an optional small texture that repeats.
  A texture costs the same however far it repeats, while a painted image
  grows with the map's area.
- **Textures multiply colors.** White texels keep the color. Draw a texture
  in grays to shade a band's color, or set the color to white and draw it in
  full color. Colors remain wherever textures do not draw: in the preview,
  in LDtk and on a ground mesh drawn with `frame:mesh`.
- **The facet's slope picks the projection**, as in A Short Hike. Gentle
  ground samples its texture from above; cliffs and walls sample from the
  side they face most. That is one texture sample for each pixel, with no
  triplanar blend.
- **One texel size for the whole ground.** One `texelsPerUnit` setting
  applies to every ground texture, and the textures share one size, so
  their texels line up and they pack into one strip.
- **One pass, no cutouts.** The ground's own shader draws textures and
  paint. The separate paint layer and its `discard` go away: on tile-based
  GPUs such as the handheld's Mali, `discard` turns off early depth
  rejection. See
  [hidden surface removal in Mali GPUs](https://developer.arm.com/community/arm-community-blogs/b/mobile-graphics-and-gaming-blog/posts/hidden-surface-graphics-removal-methods-in-mali-gpus).
- **Bend a flat world before building a round one.** A world that wraps at
  its edges and bends away from the camera keeps height maps, LDtk,
  terraces, collision and physics as they are. A real sphere waits for a
  game that must show the planet from space or change the direction of
  gravity.

## Phases

Each phase ends with tests, docs, a run on the Mac and the handheld, and its
own commit.

### 1. Textured materials and paint in one pass

- `Scene3D.groundMesh` bands take a `texture` for their ground and speckle,
  and a `cliffTexture` for their cliffs and walls. `texelsPerUnit` sets how
  many texels cover one world unit.
- Each facet's palette texel carries its material in its alpha, so the
  ground adds no vertex attributes or varyings to the daylight shader. Paint
  is sampled by position in the same shader and stays off cliffs and walls.
- The level importer copies the textures beside the module and draws them
  in the preview.
- The island textures its sand, grass and rock.
- Measure drawing the island's ground on the Mac and the handheld against
  the paint layer it replaces. On the Mac, with the island's trail drawn
  by pixel, building the ground fell from about 42 ms to 17 ms without the
  paint layer, and drawing the default view takes about 0.4 ms either way,
  at 427 × 240 and at 1280 × 720.

Work list:

- Runtime, in one commit:
  - [x] `tuascene3d_heightfield.lua`: `texture`, `cliffTexture` and
    `texelsPerUnit`; a material code in each palette texel's alpha; the
    paint layer removed.
  - [x] `tuascene3d.lua`: the palette with codes, the textures packed into
    one strip, the paint image, and releasing them.
  - [x] `tuascene3d_daylight.lua`: decode the code in the lit shader, sample
    the texture from above or from the side by the facet's normal, draw
    paint in the same pass, skip the alpha test for the ground, and stop
    masking the ground's shadow. Drop the paint part from `Sun:add`, and
    send the ground's images and numbers for each part in `Sun:draw`.
  - [x] Tests: the plain-Lua fixture checks codes, the strip and errors; the
    LÖVE fixture checks a texture and paint drawn in one pass.
  - [x] Docs: "Color the ground" in `surfaces.md`, `SceneGroundBand` and
    `SceneGroundStyle` in `records/world.md`, the `groundMesh` row in
    `reference.md`, and the changelog.
- Level importer, in one commit:
  - [x] The `ground` block takes texture paths and `texelsPerUnit`, checks
    that the textures are declared inputs of one size, and copies them
    beside the module.
  - [x] The preview draws the textures.
  - [x] The generated module's type, the CLI tests and the authoring docs.
- The island, in one commit:
  - [x] Original sand, grass and rock textures, drawn by a script.
  - [x] Choose `texelsPerUnit` from screenshots at the usual camera
    distance and close up.
  - [x] The 600-frame replay and a run on the Mac.
  - [ ] A run on the handheld when it is connected.
  - [x] Time drawing the ground before and after on the Mac.
  - [ ] Time it on the handheld when it is connected.

The island's textures are 32 × 32 grays, four texture pixels to a world
unit, so each repeats every eight units; the scale was chosen from
screenshots at the usual camera distance, close up and facing the cliffs.
On the Mac, building the island's ground
takes about 17 ms with or without the textures, and drawing it takes about
0.4 ms at 427 × 240 and at 1280 × 720, from the usual view, close up and
facing the cliffs, with or without them.

### 2. More rules

- Band edges wobble with noise instead of following contour lines.
- Distance to the water: wet sand, and a darker line at the shore.
- Moisture and temperature noise choose between materials within a band.
- Two materials at each facet corner with a blend amount, cut by noise
  snapped to the texture's texels, for crisp edges finer than the facets.

The first two rules still choose one material for each facet, so they need
no new vertex data and no shader change. Patches come first as one noise
pattern for each patch. Shared moisture and temperature fields wait for the
generated planet, where temperature follows latitude and height.

Smooth noise bunches its values around one half: below 0.1 lies only about
2.5% of it. A patch therefore compares its noise with a fixed, sorted
sample of the same noise, so a share of 0.1 covers about a tenth of the
band, as speckle's share does.

Work list:

- Runtime, in one commit:
  - [x] `wobble = { height, size }` on the style: smooth noise moves each
    facet's band choice, and each wall's, up or down by up to `height`, in
    bumps about `size` units across.
  - [x] `patches` on a band, each `{ color, speckle, texture, share, size }`:
    smooth noise gives a patch about `share` of the band's gentle ground in
    blobs about `size` units across. The first patch that covers a facet
    colors it, with its own speckle; the band's speckle colors the rest. A
    patch without a texture keeps the band's. Patches without speckle looked
    flat beside the speckled grass on the island.
  - [x] Runtime tests, the surfaces page, records, reference and changelog.
- Level importer, in one commit:
  - [x] The `ground` block takes `wobble` and `patches`, and the preview
    gives facets the same colors the runtime does. A unit test holds the
    facets the Lua runtime picks on a small slope.
  - [x] The generated module's type, the CLI tests and the authoring docs.
- The island, in one commit:
  - [x] Wobble the edges between sand and grass and between grass and rock,
    and add patches of dry grass and of flowers.
  - [ ] Screenshots, the 600-frame replay, a run on the Mac, and a run on
    the handheld when it is connected.
- Then decide from the island's screenshots:
  - [x] Whether the shore needs a rule beyond the lowest band, which
    already colors the facets at the waterline. Not now: the water's foam
    draws the line, and the wobbling wet-sand band leaves darker sand in
    tongues along it.
  - [x] Whether edges as fine as a texel are worth a shader change, or
    facet edges suit the low-poly look. Not now: patch and band edges that
    follow the facets read as part of the low-poly look. The idea moves to
    [Later, with evidence](#later-with-evidence).

On the Mac, wobble adds about 2.5 ms to building the island's ground, and
wobble with the island's patches about 4 ms, measured against the same
build in one run while other programs loaded the machine. Each corner of
the noise is worked out once: without that, wobble alone added 8 ms.
Drawing is unchanged, because the rules only choose facet colors.

### 3. Paint materials in LDtk

- The Ground layer's IntGrid values name materials, such as path, flower bed
  or plaza, instead of laying tiles. The shader draws them from a small
  index image with crisp, noise-cut edges, so a path can be one cell wide
  and needs no corner tiles.
- Tile layers and drawings stay as stamps. On large maps, tiles draw from an
  index image and their tileset instead of one baked image.

An index image cannot be filtered, so rounded edges would take four reads
for each pixel. A mask image can: its red, green and blue channels say how
much of each of up to three materials covers each cell. Read with linear
filtering and cut at one half, a single cell becomes a round spot, a line
of cells a path one cell wide with round ends, and a turn a round corner,
with no corner tiles. The shader cuts once for each texel of the ground's
textures, so edges are crisp at the textures' scale, and smooth noise
moves the cut, so a path widens and narrows as it goes. Noise that changed
at every texel made edges look torn. A game that needs more than three
materials can wait for a second map.

Baking tiles into one image costs memory that grows with the map. The
island's 704 × 704 paint is small, so drawing tiles from an index image and
their tileset waits for a map that needs it.

Work list:

- Runtime, in one commit:
  - [x] `materials`, up to three of `{ color, texture, rim }`, and
    `materialMap` on the style. Material textures join the strip, and gentle
    facets take the paintable code when there are materials.
  - [x] The daylight shader reads the map with linear filtering at the
    center of each texel of the textures, cuts it at one half moved by
    smooth noise from a small repeating image, draws a rim along the inside
    of each edge, then pixel paint over it.
  - [x] Runtime tests, a drawn check in the LÖVE fixture, the surfaces
    page, records, reference and changelog.
- Level importer, in one commit:
  - [x] `ground.materials` names the materials, and `ldtk.materials` an
    IntGrid layer whose values name them. The importer writes
    `materials.png` and the module's fields, and the preview draws
    materials the way the shader does. `ground.materialMap` takes a mask
    painted elsewhere instead.
  - [x] The generated module's type, the CLI tests and the authoring docs.
  - [x] Whether `tua level new --terrain` gives its Ground layer materials
    instead of tile rules. It does: a `path` material with a rim, so a new
    project needs no path tileset or rules, and a path can be one cell
    wide.
- The island, in one commit:
  - [x] The path from the trail to the south beach becomes a path material
    with a rim, painted as Ground cells. The Ground layer drops its tile
    rules, so LDtk shows the cells over the preview, at half opacity so the
    rounded path shows through.
  - [x] Screenshots, the 600-frame replay and a run on the Mac.
  - [ ] A run on the handheld when it is connected.

On the Mac, drawing the island's ground takes the same 0.35 to 0.45 ms with
the path material as without it, at 427 × 240 and at 1280 × 720, and
building it the same 21 ms. The shader reads the map and the edge noise only
on gentle facets.

A level's `patches` and `materials` are typed `any` in the generated
module: Luau never found an optional list of the module's records exactly
equal to Scene3D's, so `level.ground` stopped passing to `groundMesh` as it
is. Games read the two lists through their Scene3D types, and a CLI test
holds the call.

### 4. The look

- An edge-detection pass over the depth buffer that, with fog, outlines
  distant silhouettes.
- A light ramp preset, stair-stepped and lifted toward each color's palette
  value.

The outline compares each pixel's depth with its neighbors' on both axes.
Depth buffer values change evenly across the view over any flat surface, so
their second difference is zero on a plane however low it is seen, and grows
only past an edge. A plain difference outlined ground seen at a low angle.
The line goes on the near side of the edge, so it never spreads onto the sky
or the surface behind. At the edges of the view the surface is taken to
continue; a clamped neighbor turned the second difference back into a plain
one there.

Lines are part of the scene image, so the blur's prepare pass draws them
too, and tilt-shift and depth of field blur them with what they outline.
Drawn only on the sharp image, they vanished where the island's tilt-shift
blurs the distance, which is where they matter most.

A water surface or ground that ends in view has a silhouette against the
sky. The island's sea is 90 units wide, so its edge is 60 to 90 units from
the camera, inside the range of the island's own silhouettes. Only distance
tells them apart, so lines take an end depth and a fade at both ends, and
the island ends them 24 units behind the hiker. On the Mac, outlines added
no measurable time to the island at 240 lines or at full resolution.

Work list:

- Outlines, in one commit:
  - [x] `camera:setOutline({ color, threshold, startDepth, endDepth, fade })`
    in the lens, with the depth canvas it reads, in the blur's prepare pass
    and the composite.
  - [x] Readback checks in the LÖVE lens fixture: lines on the near side, in
    front of the sky, none on a floor at a low threshold, the depth range,
    the fade, the pixel view and an orthographic view. Breaking the second
    difference or the side fails them.
  - [x] The lens page, records, reference, changelog and screenshots.
  - [x] The island's Lens page and O key, on by default, from just behind
    the focus. The 600-frame replay and a run on the Mac.
  - [ ] A run on the handheld when it is connected.
- Light ramp preset, in one commit:
  - [x] `Scene3D.lightRamp` builds a stair-stepped ramp image whose top
    step is white, so lit faces keep their palette color and shade toward a
    lifted tint instead of black. The island's hand-made ramp becomes a call.
  - [ ] A run on the handheld when it is connected.

The island's hand-made ramp had its steps closer together toward the light.
An ease-out of each step's place, `1 - (1 - t)²`, comes within 0.04 of it in
every channel, and the island's replay frames changed by at most 8 of 255
levels.

### 5. Rivers, waterfalls and camera zones (done on the Mac)

- The importer builds river and waterfall meshes from LDtk paths, fitted to
  the terrain.
- Camera zones placed in LDtk, which the camera blends between as the player
  walks.

The runtime fits and carves rivers, not the importer. Terraces are computed
when the game builds the heightfield, and the island changes them while it
runs, so a channel baked into the height image would be terraced into
notches, and a surface fitted in the importer would float once the terraces
changed. `Scene3D.heightmap` takes the rivers instead: it smooths each path,
walks it from its first point, and keeps the water surface at the lowest
ground across the river's width and banks seen so far, so the water only
runs downhill and never stands above a bank. It then lowers the corners
within the river's width to a flat bed below that surface, eases the banks
back up to the terraced ground, and sets the terrace shares of those
corners to 0, so the channel keeps one slope between corners. Where the
river crosses a terrace wall, the water falls down a notch one cell long:
a waterfall. The bed reaches at least three quarters of a cell from the
middle, so the channel stays connected on a diagonal; on the island's
one-unit grid a rounded bed only one or two corners wide came out blobby
and mostly foam. Carving only lowers the ground: raising banks below the
water would dam a river's mouth.

The water is a ribbon along the fitted surface, drawn by the shore water
pass, so it shades by how much water lies over the ground and foams where
the water is thin. Its crest pattern runs along the ribbon instead of
downwind, and the ribbon's texture coordinate along the flow counts only
the horizontal run, so the pattern stretches into streaks and runs faster
down a fall. Water steeper than about 30 degrees foams white in those
streaks. The importer passes paths and widths, and its preview draws the
river from above.

The sea reaches under a river's mouth, where the channel dips below sea
level, and the water pass blended every surface without testing one
against another, so the sea's shoreline showed through the river. Rivers
now draw first and keep their depth in a buffer of their own, and other
water is tested against it while it still reads the ground's depth for its
shore. Reading the river's depth as the sea's ground instead drew a foam
line where the two met, and fading the river's end let the sea's shoreline
through again.

Work list:

- Rivers in the runtime, in one commit:
  - [x] `rivers` in the heightmap settings: each a path of X/Z points, a
    width, a depth, a bank and an optional outlet, such as the sea's
    level. The field keeps each river's fitted surface for
    `field:river(name)`.
  - [x] `Scene3D.riverSurface(river, settings)` builds the ribbon, drawn
    with `frame:water` like a pond, with a flow speed, color, foam and
    clarity.
  - [x] Runtime tests for the surface, the carve and the ribbon; a drawn
    check in LÖVE that the sea stays under a river and a fall foams; the
    surfaces page, records, reference and changelog.
- The level importer, in one commit:
  - [x] A manifest's `rivers` name LDtk paths with a width and depth, and
    reach the game from `level:rivers()`, typed to pass to the heightmap.
    A function serves them, so they are fresh after a hot reload. The
    preview draws them.
  - [x] CLI tests and the authoring docs.
- The island, in one commit:
  - [x] A stream from the crag down across the terraces to the sea,
    painted as a path in LDtk. It starts below the crag at (5.5, -3.5)
    and bends between the trees, so none stands in its bed.
  - [x] Screenshots, the replay and a run on the Mac.
  - [ ] A run on the handheld when it is connected.
- Camera zones, in one commit:
  - [x] Zones placed in LDtk as rectangles with camera settings, blended
    by distance from their edges as the player walks. The importer gives
    a placement its rectangle with `"area": true`; the blending is the
    island's own code until a second game needs it. Steering keeps the
    player's view for two seconds, and outside every zone the camera
    returns to it.
  - [x] The replay checks the blend, the wait after steering, the turn to
    the falls and the return; ignoring the player's steering fails it.
  - [ ] A run on the handheld when it is connected.

### 6. Curvature (done on the Mac)

- [x] A world radius bends every Scene3D vertex shader, on both axes, down
  with the square of the distance from a center: ground, water, foliage,
  models and particles. Only drawing bends. Positions, lighting, shadows,
  collision and physics stay flat.
- [x] Try it on the island first: the View page steps from Flat through
  Gentle (240), Round (120) and Small planet (60).
- [ ] A run on the handheld when it is connected.

The curve centers on the point the camera looks at, not on the camera.
The island's camera stands 28 units behind the hiker, so a curve around
the eye would already tilt the hiker down the slope; around the focus,
the hiker stays on top and the world falls away on every side.
`camera:project` and culling use the bent position, so labels and culled
objects follow the drawing. `camera:screenRay` stays flat, so a click far
from the center on a strong curve lands a little short.

The bend moves vertices, so a face stays flat between them. Still water
was a fan of 32 triangles reaching the shoreline ring; under a strong
curve their middles sank below the bent bed and the depth test hid the
sea. Water now draws as a grid, a vertex about every two units, while the
camera has a curve.

Shore water draws without a depth test and reads the scene's depth to
find the ground. Past the horizon the bent sea faces away from the
camera, and where no ground lay under the near water, that far side drew
over it as a pale band along the horizon. The water's vertex shader now
works out whether the bent surface faces the camera, from the curve's
slope, and the water skips what faces away. The bent water is the top of
a convex shape, so the parts that face the camera are exactly the parts
it sees.

### 7. A generated small planet

- A map that wraps on both axes, with heights from repeating noise,
  terraces, the material rules, and generated paths between points of
  interest. It is built in chunks that wrap, near the player.
- The postmortem's level design lessons become generator rules:
  - one main peak, so climbing is progress;
  - cliffs as gates between regions, passable with a new ability;
  - paths that meet at hubs, so following one leads back;
  - caves and landmarks that draw a lost player back;
  - several copies of a key item near the start, where taking one removes
    the rest.
- The curve hides distant landmarks. Choose the radius so the main landmark
  shows over the horizon, or make the landmark tall enough.

The planet is a torus drawn as a planet, in the
[planet example](https://github.com/Kyonru/tua/tree/main/examples/3d/scene3d-planet).
The map wraps on both axes, `W` units across, and the camera's curve stays
on, so the map's far side falls below the horizon before the player could
see it repeat. A real sphere waits under [Later](#later-with-evidence).
The example's map is 96 units across with a curve radius of 80. From its
camera, 28 units back and 0.5 radians up, flat ground falls below the
horizon about 30 units ahead of the hiker, well before the far side of the
map, 48 units away. Only the peak stands tall enough to show over the
horizon from far away, where it can switch between copies in the fog.

- Each frame, every ground chunk, tree and rock draws once, at whichever
  of its copies, offset by multiples of `W`, lies nearest the point the
  camera looks at. The ground's paint and materials follow each mesh's own
  coordinates, so a chunk moved by `W` keeps them.
- When the hiker crosses an edge, the game moves the hiker back into
  `[0, W)` and shifts the camera's eye and target by the same amount in
  the same update, so the drawing does not jump.
- The collider is a heightfield with a margin of wrapped heights past each
  edge, so a capsule on the edge finds ground on both sides. An object
  within the margin of an edge gets a second collider on the other side.
- Heights come from noise that repeats every `W` units, sampled on a grid
  and handed to `Scene3D.heightmap` as a height raster, so the terraces and
  material rules apply as they do on the island.

Work:

- [x] Build the ground in chunks: `Scene3D.groundMesh(field, style,
  region)` builds the cells whose centers lie inside a region, and each
  chunk's facets look as they do in the whole mesh. Mesh assets keep the
  box around their vertices, so a daylight world culls each chunk and fits
  the sun's shadow by where its facets are, not by its origin.
- [x] Testing chunks found that a shadow map the size of the draw target
  shared LÖVE's pooled depth buffer with it and hid part of the scene. The
  shadow map now renders before the scene clears its depth.
- [x] The planet example, `examples/3d/scene3d-planet`: a seeded generator
  of repeating heights through terraces and the material rules, chunks
  drawn at their nearest copies, the curve always on, the island's hiker
  wrapping at the edges, and a replay that walks across an edge.
- [x] Give wobble and patches a period, so a wrapping map can use them
  without a seam at its edges: `wrap` in the ground style repeats wobble,
  patches and speckle. Textures and material edge noise keep their own
  repeat, so their sizes must fit the wrap.
- [x] Generated paths between points of interest, drawn into the material
  map. The places are the start, the peak and spots on gentle ground well
  apart. A spanning tree by distance joins them, the peak last, so its path
  is a spur and none crosses the summit. Each link follows the gentlest
  route found with `Grid`'s A\* search on whole-unit cells, its cost
  reading wrapped heights, and draws into the material map at two pixels a
  unit, so the material edge noise repeats with the map. Trees keep off
  the paths. The search's cells make stair steps, so the drawn line is
  smoothed: each cell on a path moves toward the middle of its neighbors
  along the paths, eight times by half the way, with the cells where
  paths end held still. Paths that share cells share the moves, so forks
  still meet.
- [ ] The level design rules above, one at a time, each with a replay or
  a check on the generator. The replay checks them on ten seeds, from
  layouts built without meshes, about a quarter of a second each.
  - [x] One main peak: the summit is the highest point of the ground,
    after its terraces, which can lie several units from the middle of
    its rise, and all ground farther than the peak's radius lies at least
    4 units lower.
  - [x] Paths that meet at hubs: the place nearest the start links first
    to its three nearest places, along routes that keep apart. Then later
    routes pay less to step onto a path and more to step beside one, so
    they join paths rather than run beside them. A hub is where three or
    more drawn paths cross a ring 4.5 units around a junction of the
    routes, and a round clearing marks it. If there is none, the place
    nearest the start takes another link and the paths are laid again.
    The replay checks that every place is joined and that the start's
    path reaches a hub within 60 steps.
  - [x] Cliffs as gates between regions, passable with a new ability: a
    cliff 4.8 units tall rings the summit, a step in the heights between
    the samples inside and outside a circle, so each facet across it is
    too steep to stand on. Near it the ground follows the peak's smooth
    slope without hills or terraces, so the climb is 4.8 to 5.1 units on
    sixty seeds, and trees and rocks keep away. The start's two pips with
    a jump get over a cliff 3.2 units tall, not one 3.6 tall; four pips
    get over this one. One path ends at the foot, where the climb is
    lowest within 60 degrees of the start's direction, and a steeper
    trail climbs from the top to the summit. The replay tries the gate
    with both and checks the rule on its seeds. The ability comes with
    the key item below.
  - [ ] Caves and landmarks that draw a lost player back.
  - [x] Several copies of a key item near the start, where taking one
    removes the rest: pairs of climbing gloves, worth the two pips the
    gate needs, lie 10 units along each path that leaves the first hub
    the paths reach from the start, but the way back, so whichever way
    the player goes on, they soon find a pair. Each pair shows and can be
    taken at its copy nearest the hiker. Over sixty seeds every planet
    has two or three pairs, at most 54 route steps from the start. The
    replay walks into a pair, checks that no pair is left and that the
    hiker then gets up the gate, and checks the rule on its seeds.
- [ ] A sea and shores on the planet.
- [ ] A run on the handheld when it is connected.

## Later, with evidence

- A real sphere: a cube's faces as grids, heights from 3D noise, up pointing
  away from the center and gravity toward it.
- Pre-blended distant ground, if far ground costs too much on the handheld.
- Mipmapped ground textures, if they shimmer in practice.
- Two materials at each facet corner with a blend amount, cut by noise
  snapped to the texture's texels, if a game needs edges finer than its
  facets.

## Open questions

- Whether `texelsPerUnit` should follow the camera's usual distance or stay
  the artist's choice.
- How a wrapping map appears in LDtk: one level whose edges must match, or
  neighboring levels.
