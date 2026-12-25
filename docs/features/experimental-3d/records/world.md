---
icon: lucide/box
---

# World and placement records

Look up world axes, placement transforms, terrain, foliage, water and solid geometry options.

[← Options and results overview](index.md)

## ScenePoint {#scenepoint}

| Field | Type | Meaning |
| --- | --- | --- |
| `x` | `number` | Horizontal X component. |
| `y` | `number` | Vertical component, positive upward. |
| `z` | `number` | Horizontal Z component. |

## SceneWorldOptions {#sceneworldoptions}

| Field | Type | Meaning |
| --- | --- | --- |
| `particleLimit?` | `number` | Shared capacity for live particles and reserved field slots. Defaults to 256. |
| `lighting?` | `"daylight"` | Enable the daylight renderer and its directional sun. |
| `shadowResolution?` | `number` | Directional shadow map width and height in pixels. Defaults to 1024. |
| `msaa?` | `number` | Samples for the solid scene canvas: 0 (default), 2, 4 or 8. |

## ScenePlacementTransform {#sceneplacementtransform}

| Field | Type | Meaning |
| --- | --- | --- |
| `center?` | `ScenePoint` | new world-space bounds center |
| `scale?` | `ScenePoint` | absolute positive scale on authored dimensions |
| `pitch?` | `number` | radians |
| `yaw?` | `number` | radians |
| `roll?` | `number` | radians |

## ScenePlanePlacement {#sceneplaneplacement}

| Field | Type | Meaning |
| --- | --- | --- |
| `collisionSide?` | `"both"\|"front"\|"back"` | front is local positive Y; defaults to both |
| `sensor?` | `boolean` | query as a nonblocking sensor, defaults to false |
| `visible?` | `boolean` | draw this placement, defaults to true |
| `collision?` | `boolean` | include this placement in spatial queries, defaults to true |
| `layer?` | `string` | collision layer name, defaults to "default" |
| `owner?` | `any` | opaque game identity shared by related placements |
| `center` | `ScenePoint` | World-space center of the bounds. |
| `width` | `number` | full local X extent |
| `depth` | `number` | full local Z extent |
| `material?` | `SceneMaterial` | Appearance applied to this placement or part. |
| `pitch?` | `number` | Rotation around local X in radians. |
| `yaw?` | `number` | Y-axis rotation in radians. |
| `roll?` | `number` | Z-axis rotation in radians. |
| `scale?` | `ScenePoint` | Positive multipliers along the local axes. |

## SceneSolidPlacement {#scenesolidplacement}

Size is full width, height and depth. Roll around Z, pitch around X, then yaw around Y. Scale acts on the local axes before rotation.

| Field | Type | Meaning |
| --- | --- | --- |
| `sensor?` | `boolean` | query as a nonblocking sensor, defaults to false |
| `visible?` | `boolean` | draw this placement, defaults to true |
| `collision?` | `boolean` | include this placement in spatial queries, defaults to true |
| `layer?` | `string` | collision layer name, defaults to "default" |
| `owner?` | `any` | opaque game identity shared by related placements |
| `center` | `ScenePoint` | bounding-box center in world units; Y is up |
| `size` | `ScenePoint` | full extents in world units |
| `material?` | `SceneMaterial` | shared appearance copied at placement |
| `pitch?` | `number` | X rotation in radians |
| `yaw?` | `number` | Y rotation in radians |
| `roll?` | `number` | Z rotation in radians |
| `scale?` | `ScenePoint` | positive local-axis size multipliers |
| `color?` | `{ number }` | opaque RGB channels from zero to one |

## SceneHeightGrid {#sceneheightgrid}

A grid of N by M cells needs (N + 1) × (M + 1) corner heights. Column and row start at zero.

| Field | Type | Meaning |
| --- | --- | --- |
| `originX` | `number` | World X of the first grid corner. |
| `originZ` | `number` | World Z of the first grid corner. |
| `spacingX` | `number` | World units between adjacent columns. |
| `spacingZ` | `number` | World units between adjacent rows. |
| `cellsX` | `number` | Number of cells along X. |
| `cellsZ` | `number` | Number of cells along Z. |

## SceneHeightmapSettings {#sceneheightmapsettings}

Each image pixel is one grid corner. The grid size comes from the image.

| Field | Type | Meaning |
| --- | --- | --- |
| `low` | `number` | World height of black. |
| `high` | `number` | World height of white; above `low`. |
| `spacing?` | `number` | World units between neighboring pixels; defaults to 1. |
| `originX?` | `number` | World X of the top-left pixel; defaults to centering the map. |
| `originZ?` | `number` | World Z of the top-left pixel; defaults to centering the map. |
| `terrace?` | [`SceneTerrace`](#sceneterrace) | Shelves along contour lines, for drawing and collision. |
| `rivers?` | `{ [string]:` [`SceneRiverSpec`](#sceneriverspec) `}` | Rivers by name, fitted to the ground and carved into it. |

## SceneRiverPoint {#sceneriverpoint}

| Field | Type | Meaning |
| --- | --- | --- |
| `x` | `number` | World X. |
| `z` | `number` | World Z. |

## SceneRiverSpec {#sceneriverspec}

One river in a heightmap's `rivers`. See [Carve rivers and waterfalls](../surfaces.md#carve-rivers-and-waterfalls).

| Field | Type | Meaning |
| --- | --- | --- |
| `points` | `{` [`SceneRiverPoint`](#sceneriverpoint) `}` | The river's path on X and Z, from its source to its end. |
| `width` | `number` | Width of the water in world units. |
| `depth?` | `number` | Depth of the channel's bed below the water. Defaults to `width / 4`. |
| `bank?` | `number` | Distance beyond the water's edge over which the bank eases back to the ground. Defaults to `width / 2`. |
| `outlet?` | `number` | Height of the water the river runs into, such as the sea's. The river ends where it comes down to it. |

## SceneRiver {#sceneriver}

A river as the heightmap fitted it, from `field:river(name)`.

| Field | Type | Meaning |
| --- | --- | --- |
| `points` | `{ ScenePoint }` | The middle of the river every quarter cell or less, at the height of its water. |
| `width` | `number` | Width of the water, at least one and a half cells. |
| `depth` | `number` | Depth of the bed below the water. |
| `bank` | `number` | Width of each bank. |
| `mouth` | `boolean` | True when the river ends at its outlet. |

## SceneRiverSettings {#sceneriversettings}

| Field | Type | Meaning |
| --- | --- | --- |
| `speed?` | `number` | How fast the waves run down the river, in world units per second. Defaults to 1.5. |
| `color?` | `{ number }` | RGB of deep water in [0, 1]. Defaults to a dark teal. |
| `foam?` | `number` | Water thickness along the view over which foam builds up, in world units. Defaults to 0.06. |
| `clarity?` | `number` | Water thickness along the view at which the water reaches its deep color, in world units. Defaults to 0.5. |

## SceneTerrace {#sceneterrace}

| Field | Type | Meaning |
| --- | --- | --- |
| `step` | `number` | World height between shelves. |
| `hardness` | `number` | From 0, the painted slope, to 1, flat shelves joined by vertical walls. In between, shelves joined by ramps. With a `hardnessMap`, the hardness of its ramps. |
| `base?` | `number` | Height of the lowest shelf; lower ground stays as painted. Defaults to `low`. |
| `hardnessMap?` | `string\|ImageData\|`[`SceneHeightRaster`](#sceneheightraster) | A grayscale image the size of the height image that gives each grid corner its own hardness. Black keeps the painted slope, white makes vertical walls. |
| `detail?` | `number` | Collision samples per pixel along each axis, a whole number from 1 to 16. Defaults to 4. |

## SceneHeightRaster {#sceneheightraster}

The decoded image returned by `PGM.decode` or a `builtin = "pgm"` pipeline.

| Field | Type | Meaning |
| --- | --- | --- |
| `width` | `number` | Pixels across. |
| `height` | `number` | Pixels down. |
| `maxValue` | `number` | The sample value of white. |
| `get(column, row)` | `number` | The sample at a zero-based column and row. |

## SceneGroundStyle {#scenegroundstyle}

The colors of a [`Scene3D.groundMesh`](../reference.md#module-factories). Each facet takes one color from the band under its center, textures shade the colors, and paint draws over the gentle facets.

| Field | Type | Meaning |
| --- | --- | --- |
| `bands` | [`{ SceneGroundBand }`](#scenegroundband) | Height bands from lowest to highest; at least one. |
| `cliffAngle?` | `number` | Slope in radians above which a band with a cliff color uses it. Defaults to π/4. |
| `paint?` | `string\|ImageData` | An image stretched over the map. Its opaque pixels color the gentle ground under them. |
| `paintEdges?` | `"pixel"\|"facet"` | `"pixel"`, the default, draws the paint pixel by pixel over the ground. `"facet"` colors each facet with the pixel under its center. |
| `texelsPerUnit?` | `number` | Texture pixels along one world unit, for every band's textures. Defaults to 8. |
| `wobble?` | [`SceneGroundWobble`](#scenegroundwobble) | Moves the edges between bands off the contour lines. |
| `wrap?` | [`SceneGroundWrap`](#scenegroundwrap) | Repeats wobble, patches and speckle for a map that wraps. |
| `materials?` | [`{ SceneGroundMaterial }`](#scenegroundmaterial) | Up to three materials drawn over the gentle ground where `materialMap` covers it. |
| `materialMap?` | `string\|ImageData` | An image stretched over the map. Its red, green and blue say how much of materials 1, 2 and 3 cover each pixel. |

## SceneGroundWrap {#scenegroundwrap}

The size of a map that wraps, for a [`SceneGroundStyle`](#scenegroundstyle). Wobble, patches and speckle repeat with it, so the ground past one edge looks like the ground inside the other. See [Build a large ground in chunks](../surfaces.md#build-a-large-ground-in-chunks).

| Field | Type | Meaning |
| --- | --- | --- |
| `x?` | `number` | World units after which the ground repeats along X, a whole number of the field's cells. |
| `z?` | `number` | World units after which the ground repeats along Z, a whole number of the field's cells. Give `x`, `z` or both. |

## SceneGroundRegion {#scenegroundregion}

The part of a heightfield a [`Scene3D.groundMesh`](../reference.md#module-factories) builds, in world units. The mesh holds the cells whose centers lie inside it. See [Build a large ground in chunks](../surfaces.md#build-a-large-ground-in-chunks).

| Field | Type | Meaning |
| --- | --- | --- |
| `minX` | `number` | The region's west edge, its smallest X. |
| `minZ` | `number` | The region's north edge, its smallest Z. |
| `maxX` | `number` | The region's east edge, its largest X. |
| `maxZ` | `number` | The region's south edge, its largest Z. |

## SceneGroundBand {#scenegroundband}

| Field | Type | Meaning |
| --- | --- | --- |
| `top?` | `number` | World height where the band ends. Only the last band may leave it out. |
| `color` | `{ number }` | RGB in [0, 1] of the band's gentle facets. |
| `cliff?` | `{ number }` | RGB of facets steeper than `cliffAngle`. Without it the band keeps `color` on any slope. |
| `speckle?` | [`SceneGroundSpeckle`](#scenegroundspeckle) | A second color on a share of the gentle facets. |
| `patches?` | [`{ SceneGroundPatch }`](#scenegroundpatch) | Blobs of other colors on the gentle facets. The first that covers a facet colors it; speckle colors the rest. |
| `texture?` | `string\|ImageData` | A repeating image whose pixels multiply the colors of the band's gentle and speckled facets. Every texture of a ground has the same size. |
| `cliffTexture?` | `string\|ImageData` | A repeating image whose pixels multiply the band's cliff and wall colors. Walls without it take `texture`. |

## SceneGroundSpeckle {#scenegroundspeckle}

| Field | Type | Meaning |
| --- | --- | --- |
| `color` | `{ number }` | RGB in [0, 1] of the chosen facets. |
| `share` | `number` | Fraction of the band's gentle, unpainted facets, from 0 to 1. The same facets on every run and platform. |

## SceneGroundPatch {#scenegroundpatch}

| Field | Type | Meaning |
| --- | --- | --- |
| `color` | `{ number }` | RGB in [0, 1] of the patch's facets. |
| `share` | `number` | Fraction of the band's gentle facets the patch covers, from 0 to 1. The same facets on every run and platform. |
| `size` | `number` | World units across a typical blob. |
| `speckle?` | [`SceneGroundSpeckle`](#scenegroundspeckle) | A second color on a share of the patch's facets. The band's speckle stays outside its patches. |
| `texture?` | `string\|ImageData` | A repeating image for the patch. Defaults to the band's `texture`. |

## SceneGroundMaterial {#scenegroundmaterial}

| Field | Type | Meaning |
| --- | --- | --- |
| `color` | `{ number }` | RGB in [0, 1] where the material covers the ground. |
| `texture?` | `string\|ImageData` | A repeating image whose pixels multiply the material's colors. Every texture of a ground has the same size. |
| `rim?` | `{ number }` | RGB of a line about a texel wide along the inside of the material's edge. |

## SceneGroundWobble {#scenegroundwobble}

| Field | Type | Meaning |
| --- | --- | --- |
| `height` | `number` | World units the edges between bands move up or down, at most. |
| `size` | `number` | World units across a typical bump. |

## ScenePaintStyle {#scenepaintstyle}

| Field | Type | Meaning |
| --- | --- | --- |
| `rotation?` | `number` | Billboard rotation in radians |
| `facing?` | `"camera"\|"upright"\|"ground"` | Select the orientation of the artwork. |
| `scale?` | `number` | positive uniform scale |
| `opacity?` | `number` | from zero to one |

## SceneFoliageSpec {#scenefoliagespec}

Defaults to fixed facing, alpha cutoff 0.5, card size 1 and wind strength 0. Supply a fill texture to enable fill modulation.

| Field | Type | Meaning |
| --- | --- | --- |
| `shape` | `Image\|Canvas` | alpha mask |
| `ramp` | `Image\|Canvas` | horizontal lighting gradient |
| `facing?` | `"fixed"\|"leaf"\|"object"` | Select the orientation of the artwork. |
| `fill?` | `Image\|Canvas` | Optional image modulating the foliage lighting ramp. |
| `fillAmount?` | `number` | Fill contribution from 0 to 1. |
| `fillScale?` | `number` | Texture scale of the fill pattern. |
| `alphaCutoff?` | `number` | Minimum coverage for a texel to survive the cutout. |
| `cardSize?` | `number` | Leaf size or object-facing multiplier; defaults to 1. |
| `normalOffset?` | `number` | Offset along the normal, in local units. |
| `lightDirection?` | `ScenePoint` | Direction toward the light in world space. |
| `windDirection?` | `ScenePoint` | Direction of wind displacement. |
| `windStrength?` | `number` | Amount of vertex displacement. |
| `windSpeed?` | `number` | Animation speed multiplier. |
| `rimColor?` | `{ number }` | RGBA, alpha controls rim strength |
| `rimPower?` | `number` | Exponent shaping the rim highlight. |
| `rimStart?` | `number` | Threshold where the rim begins. |
| `flipV?` | `boolean` | bottom-origin source UVs |

## SceneRampMaterial {#scenerampmaterial}

| Field | Type | Meaning |
| --- | --- | --- |
| `ramp` | `Image` | two-dimensional color lookup, X is diffuse and Y is facing |
| `lightDirection` | `ScenePoint\|"camera"` | world direction toward the light, or follow the active view |

## SceneWaterSpec {#scenewaterspec}

| Field | Type | Meaning |
| --- | --- | --- |
| `center` | `ScenePoint` | center of the water plane |
| `size` | `SceneWaterSize` | Full width and depth of the water footprint. |
| `terrain?` | `SceneHeightfield` | Sample this heightfield for bed depth. |
| `shape?` | `"ellipse"` | Elliptical footprint. |
| `reflection?` | `Image\|Canvas` | alpha silhouette panorama |
| `shore?` | `SceneWaterShore` | Draw stylized waves and foam, and wash the water up and down the shore around its resting level. |

## SceneWaterShore {#scenewatershore}

The water deepens in color away from the ground, carries drifting wave crests and draws foam where it meets the ground. See [Wash water up a shore](../surfaces.md#wash-water-up-a-shore).

| Field | Type | Meaning |
| --- | --- | --- |
| `rise` | `number` | Height from the lowest to the highest water in world units, from 0 to 1. |
| `period?` | `number` | Seconds per wash. Defaults to 5. |
| `foam?` | `number` | Thickness along the view over which foam builds up toward flat ground, in world units. Steep faces use 3.5 times as much. Defaults to 0.12. |
| `clarity?` | `number` | Thickness along the view at which the water reaches its deep color and becomes opaque, in world units. Defaults to 0.6. |
| `waves?` | `SceneWaterWaves` | Raise swells that travel downwind and move the waterline along the shore. |

## SceneWaterWaves {#scenewaterwaves}

Five swells travel downwind: the longest straight along the wind and four shorter ones at angles to either side. See [Roll swells onto a shore](../surfaces.md#roll-swells-onto-a-shore).

| Field | Type | Meaning |
| --- | --- | --- |
| `height` | `number` | Height from trough to crest in world units at full wind strength. The wind passed to `update` scales it and sets the direction. |
| `length?` | `number` | Distance between crests of the longest swell in world units. Defaults to 4. |
| `period?` | `number` | Seconds between crests of the longest swell passing a point. Defaults to 3. |

## SceneWaterWind {#scenewaterwind}

| Field | Type | Meaning |
| --- | --- | --- |
| `x` | `number` | world velocity along X |
| `z` | `number` | world velocity along Z |

## SceneWaterSize {#scenewatersize}

| Field | Type | Meaning |
| --- | --- | --- |
| `x` | `number` | full width |
| `z` | `number` | full depth |

## SceneWaterImpulse {#scenewaterimpulse}

A positive or negative strength displaces the simulated water surface.

| Field | Type | Meaning |
| --- | --- | --- |
| `strength` | `number` | signed displacement |
