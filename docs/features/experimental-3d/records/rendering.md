---
icon: lucide/sun
---

# Camera, material and particle records

Look up projections, lights, fog, lens effects, materials, particle fields and emitter options.

[← Options and results overview](index.md)

## SceneOrthoOptions {#sceneorthooptions}

| Field | Type | Meaning |
| --- | --- | --- |
| `projection` | `"orthographic"` | Select the camera projection at creation. |
| `span` | `number` | vertical viewport size in world units |

## ScenePerspectiveOptions {#sceneperspectiveoptions}

| Field | Type | Meaning |
| --- | --- | --- |
| `projection` | `"perspective"` | Select the camera projection at creation. |
| `fovY` | `number` | vertical field of view in radians |

## SceneProjection {#sceneprojection}

| Field | Type | Meaning |
| --- | --- | --- |
| `x?` | `number` | logical screen coordinate when projectable |
| `y?` | `number` | logical screen coordinate when projectable |
| `depth` | `number` | signed forward distance |
| `visible` | `boolean` | inside viewport and clipping range |

## SceneCurvature {#scenecurvature}

| Field | Type | Meaning |
| --- | --- | --- |
| `radius` | `number` | world radius the drawn ground bends around; smaller bends more |
| `center?` | `ScenePoint` | the point on X/Z that stays where it is, defaults to the point the camera looks at |

## ScenePointLight {#scenepointlight}

| Field | Type | Meaning |
| --- | --- | --- |
| `position` | `ScenePoint` | World-space origin. |
| `color` | `{ number }` | Linear RGB intensity multipliers |
| `range` | `number` | Positive world-space radius |
| `intensity?` | `number` | Defaults to 1 |
| `direction?` | `ScenePoint` | Aim a spot this way. Omit it to light every direction |
| `angle?` | `number` | Spot cone half-angle in radians, above 0 and below pi. Defaults to pi/6 |
| `softness?` | `number` | Share of the angle over which the spot's edge fades, from 0 to 1. Defaults to 0.25 |
| `dither?` | `number` | Step the falloff through this many levels, an integer from 2 to 64, with an ordered 4 × 4 screen pattern |

## SceneCloudShadows {#scenecloudshadows}

Call `world.sun:setCloudShadows(layer)` once on a daylight world. The sun
borrows the table and its image. Change the offsets in your update loop.
The next draw projects the layer along the light direction onto sunlit
surfaces below it. Local point lights keep their color and intensity.

| Field | Type | Meaning |
| --- | --- | --- |
| `image` | `Image` | Tiling density map with repeat wrapping. Density above 0.5 gives more shade. |
| `densityWeights?` | `{ number }` | Three finite RGB coefficients. Defaults to `{ 1, 0, 0 }` for the red channel. |
| `size` | `number` | World units per tile along X and Z, from 0.000001 to 1 billion. |
| `height` | `number` | World Y of the horizontal layer. |
| `x?`, `z?` | `number` | Tile origin in world units. Both default to 0. |
| `strength?` | `number` | Maximum reduction in direct visibility, from 0 to 1. Defaults to 0.65. |
| `softness?` | `number` | Transition width around density 0.5, from 0 for a crisp edge to 1 for a broad fade. Defaults to 0.4. |

```lua
-- Use a seamless grayscale image with linear data.
local density = love.graphics.newImage("clouds.png", { linear = true })
density:setWrap("repeat", "repeat")
local layer: SceneCloudShadows =
  { image = density, size = 180, height = 65, x = 0, softness = 0.4, strength = 0.75 }
world.sun:setCloudShadows(layer)

local function updateClouds(dt: number)
  layer.x = ((layer.x or 0) + 2.5 * dt) % layer.size
end
```

For evolving shadows, pack different density patterns into red, green
and blue. The shader multiplies the sampled channels by `densityWeights`
and adds the results before applying softness and strength. For example,
`{ 0.75, 0.25, 0 }` blends the first two patterns. The weights can change
between draws without replacing the image.

Clouds use a texture lookup in the receiving shader. They work with the
geometry shadow map disabled. Moving the layer alone never redraws that
map. Pass `nil` to `setCloudShadows` before releasing the image.

## SceneShadowSettings {#sceneshadowsettings}

| Field | Type | Meaning |
| --- | --- | --- |
| `enabled?` | `boolean` | Draw and sample the shadow map. Defaults to true. |
| `resolution?` | `number` | Shadow map width and height in pixels. Defaults to the world's `shadowResolution`. |
| `filter?` | `"soft"\|"hard"` | Blend four depth comparisons, or use one for hard texel edges. Defaults to soft. |

## SceneMaterial {#scenematerial}

| Field | Type | Meaning |
| --- | --- | --- |
| `color?` | `{ number }` | opaque RGB channels in [0, 1] |
| `outlineWidth?` | `number` | dark face-edge width in world units |
| `ditherLevels?` | `number` | ordered color levels per channel, integer from 2 to 256 |

## SceneRootBlend {#scenerootblend}

[Match the base of a plant to the ground](../surfaces.md#blend-roots-into-the-ground).
Use upright meshes rooted at local Y zero. The material samples RGB at
the resting vertex position, with the same XZ projection as [SceneTintMap](#scenetintmap).
Local height determines the weight before wind, terrain placement or bending.
The blend preserves mesh opacity. Vertices outside the square have zero weight.

| Field | Type | Meaning |
| --- | --- | --- |
| `image` | `Image` | Borrow the color texture used by the ground. Keep it alive until the last model is removed. |
| `x`, `z` | `number` | Center of the ground texture in world units |
| `size` | `number` | Side length in world units, 0.000001 to 1 billion |
| `height` | `number` | Local Y where only the mesh texture remains, 0.000001 to 1 billion |
| `strength?` | `number` | Ground weight at the base, 0 to 1. Defaults to 1. |

## SceneTintMap {#scenetintmap}

[Share a palette across the ground and plants](../surfaces.md#color-a-field).
The shader samples each vertex at its resting world XZ position, before wind
and contact. UV is `(position.xz - center) / size + 0.5`. Outside the square
vertices keep their original color. Triangles interpolate the result, so
use patches wider than the ground mesh spacing.

| Field | Type | Meaning |
| --- | --- | --- |
| `image` | `Image` | Borrowed linear texture. RGB times gain multiplies surface color. Alpha weights the effect without changing opacity. |
| `x`, `z` | `number` | Center in world units. U increases with X, V with Z. |
| `size` | `number` | Side length in world units, 0.000001 to 1 billion |
| `strength?` | `number` | Blend weight from 0 (disabled) to 1 (default), multiplied by alpha |
| `gain?` | `number` | RGB multiplier from 0 to 8. Default 1. At 2 a half-gray texel preserves the original color. |

Edit the same record between draws. The map affects neither geometry nor
shadow casting. Remove all users before releasing the image.

## SceneBendMap {#scenebendmap}

Use [a moving contact window](../surfaces.md#press-grass-down-around-an-actor)
on upright meshes. Keep the same record and edit its fields between draws.

| Field | Type | Meaning |
| --- | --- | --- |
| `image` | `Image` | Caller-owned, repeating linear data texture. Release it after removing its models. |
| `x`, `z` | `number` | Center of the active square in world units |
| `size` | `number` | Side length and sampling period in world units, 0.000001 to 1 billion |
| `active?` | `boolean` | Default true. With no active maps, the shader skips the contact variant. |

UV is the fractional part of resting world XZ divided by `size`.
The center controls clipping only. A fade across the outer 6% on each
side hides wrap boundaries. The map addresses one surface per XZ position.

Blue stores pressure from 0 to 255. Red and green store the XZ push
already multiplied by pressure, encoded as `128 + 127 * component`.
The shader caps the vector length at the pressure and ignores alpha.
At full pressure it suppresses wind, moves the tip sideways by up to
86% of its height and lowers it by 78%. The lever is positive local Y
times the smallest model scale and per-copy scale. Normals, roots at Y
zero and collisions stay fixed.

## SceneDaylightMaterial {#scenedaylightmaterial}

| Field | Type | Meaning |
| --- | --- | --- |
| `ramp?` | `Image` | painted diffuse gradient |
| `bias?` | `number` | offset along the diffuse ramp |
| `foliage?` | `SceneFoliageMaterial` | camera-facing cutout renderer |
| `cull?` | `"none"\|"back"\|"front"` | [Faces to skip](../surfaces.md#choose-which-faces-to-draw) in the color and shadow passes. Defaults to `"none"`, the only supported value for camera-facing foliage. |
| `normalMap?` | `Image` | [Tangent-space normal texture](../surfaces.md#light-small-surface-details) at the base UVs. Use linear RGB, red toward +U and green toward −V. |
| `normalStrength?` | `number` | Nonnegative slope multiplier. Requires `normalMap`. Defaults to 1. Zero uses the mesh normal. |
| `occlusionMap?` | `Image` | Ambient light multiplier in the linear red channel at the base UVs. White preserves ambient light. |
| `rootBlend?` | [`SceneRootBlend`](#scenerootblend) | Fade from ground RGB into the mesh texture. Excludes `grass = true` and `foliage`. |
| `tintMap?` | [`SceneTintMap`](#scenetintmap) | Color over world XZ on regular daylight meshes. Excludes `grass = true` and `foliage`. |
| `bendBySway?` | `boolean` | With a bend map, use twice the length of `VertexSway.xy` as horizontal reach. Zero-weight vertices and meshes without sway stay fixed. Default false uses positive local Y. |
| `bendMap?` | [`SceneBendMap`](#scenebendmap) | Local contact on upright or sway-weighted meshes. Requires `castShadow = false` and excludes `grass = true` and `foliage`. |
| `wind?` | [`SceneWind`](#scenewind) | Shared gusts on regular daylight surfaces. Incompatible with `grass = true` or `foliage`. |
| `grass?` | `boolean` | weight wind by the mesh vertical UV |
| `windStrength?` | `number` | Amount of vertex displacement. |
| `windSpeed?` | `number` | Animation speed multiplier. |
| `alphaCutoff?` | `number` | Minimum coverage for a texel to survive the cutout. |
| `rim?` | `{ number }` | enable, size, light alignment, softness |
| `rimColor?` | `{ number }` | RGB |
| `specular?` | `{ number }` | enable, size, softness |
| `specularColor?` | `{ number }` | RGB |
| `castShadow?` | `boolean` | defaults to true for opaque parts and foliage |

## SceneLightRamp {#scenelightramp}

| Field | Type | Meaning |
| --- | --- | --- |
| `steps?` | `number` | flat steps from shade to light, a whole number from 2 to 64, defaults to 4 |
| `shade?` | `{ number }` | RGB in [0, 1] of the darkest step, defaults to { 0.74, 0.7, 0.9 } |
| `light?` | `{ number }` | RGB in [0, 1] of the brightest step, defaults to { 1, 1, 1 } |

## SceneFogProfile {#scenefogprofile}

| Field | Type | Meaning |
| --- | --- | --- |
| `distanceMode?` | `"forward"\|"ground"` | palette distance along the view or across the XZ plane |
| `density?` | `number` | optical extinction per world unit at ground level |
| `heightFalloff?` | `number` | exponential density decay per unit above world Y zero |
| `visibilityRange?` | `number` | fade scene coverage over the last quarter of this eye distance |
| `startDepth` | `number` | distance in world units |
| `endDepth` | `number` | distance in world units |
| `middleDepth?` | `number` | defaults to halfway between startDepth and endDepth |
| `intensity?` | `number` | multiplier for stop opacity in [0,1], defaults to one |
| `near` | `{ number }` | RGBA at startDepth |
| `middle` | `{ number }` | RGBA at middleDepth |
| `far` | `{ number }` | RGBA at and beyond endDepth |

## SceneTiltShift {#scenetiltshift}

| Field | Type | Meaning |
| --- | --- | --- |
| `center?` | `number` | sharp band position from 0 at the viewport top to 1 at its bottom, defaults to 0.5 |
| `width?` | `number` | sharp band height as a share of the viewport height, defaults to 0.2 |
| `falloff?` | `number` | share of the viewport height over which blur grows to full, defaults to 0.3 |
| `blur?` | `number` | largest blur radius as a share of the viewport height, up to 0.05, defaults to 0.01 |
| `angle?` | `number` | band rotation in radians, defaults to 0 |

## SceneWind {#scenewind}

Mutate the same table between draws. See [wind across a landscape](../surfaces.md#share-wind-across-a-landscape).

| Field | Type | Meaning |
| --- | --- | --- |
| `time` | `number` | Seconds shared by all participating materials |
| `x`, `z` | `number` | World direction, normalized together. Set both to zero for calm. |
| `wavelength?` | `number` | Positive distance between crests in world units, default 24 |
| `speed?` | `number` | Signed travel in units per second, default 4. Zero stops the crests while local sway continues. |
| `phase?` | `number` | Offset in radians, default 0 |
| `gusts?` | `number` | Traveling push and light strength from 0 to 1, default 1 |
| `contrast?` | `number` | Brightness variation from 0 to 1, default 0.2. Zero keeps only motion. |
| `branches?`, `flutter?` | `number` | Optional [mesh sway](../reference.md#scenemeshsway) layers from 0 to 1, default 0 |

## SceneDepthOfField {#scenedepthoffield}

| Field | Type | Meaning |
| --- | --- | --- |
| `focus` | `number` | sharpest distance along the view direction in world units |
| `range?` | `number` | depth that stays sharp around the focus, defaults to 0 |
| `falloff?` | `number` | depth beyond the sharp range over which blur grows to full, defaults to the focus distance or 1 |
| `blur?` | `number` | largest blur radius as a share of the viewport height, up to 0.05, defaults to 0.01 |
| `near?` | `boolean` | blur surfaces in front of the sharp range, defaults to true |

## SceneOutline {#sceneoutline}

| Field | Type | Meaning |
| --- | --- | --- |
| `color?` | `{ number }` | RGBA of the lines, where alpha is their strength, defaults to { 0, 0, 0, 0.5 } |
| `threshold?` | `number` | how far the surface behind a silhouette must lie, as a share of its distance, defaults to 0.1 |
| `startDepth?` | `number` | distance along the view direction where lines begin, defaults to 0 |
| `endDepth?` | `number` | distance where lines end, defaults to none |
| `fade?` | `number` | depth over which lines fade in after startDepth and out before endDepth, defaults to 0 |

## SceneEmitterOptions {#sceneemitteroptions}

| Field | Type | Meaning |
| --- | --- | --- |
| `position` | `ScenePoint` | World-space origin. |
| `rate` | `number` | Emissions per second |
| `normal?` | `ScenePoint` | Defaults to +Y |
| `extent?` | `ScenePoint` | Axis-aligned spawn box half extents |

## SceneParticleFieldOptions {#sceneparticlefieldoptions}

Constant velocity and acceleration act in world space. End size and color default to the initial values. The default blend is alpha; use add for glowing sparks.

| Field | Type | Meaning |
| --- | --- | --- |
| `position` | `ScenePoint` | Center in world space |
| `extent?` | `ScenePoint` | Spawn box half extents |
| `count` | `number` | Number of looping billboards |
| `lifetime` | `number` | Seconds per cycle |
| `size` | `number` | Initial diameter |
| `endSize?` | `number` | Final diameter |
| `velocity?` | `ScenePoint` | Initial world velocity |
| `acceleration?` | `ScenePoint` | Constant world acceleration |
| `angularVelocity?` | `number` | Radians per second |
| `color?` | `{ number }` | Initial RGBA |
| `endColor?` | `{ number }` | Final RGBA |
| `seed?` | `number` | Integer placement seed |
| `blendMode?` | `"alpha"\|"add"` | Defaults to alpha |
| `texture?` | `Image` | Shared billboard texture |

## SceneParticleLayer {#sceneparticlelayer}

| Field | Type | Meaning |
| --- | --- | --- |
| `rotation?` | `SceneParticleValue` | Billboard angle in radians |
| `shape?` | `"ring"\|"disk"\|"cone"` | Select the spawn distribution; defaults to ring. |
| `angle?` | `number` | Cone half-angle in radians |
| `length?` | `number` | Maximum spawn distance along a cone ray |
| `velocityLimit?` | `{speed:number,decay:number,sizeDrag: number?}` | Damp speeds above the threshold; optional size-dependent drag. |
| `collisionPlane?` | `{normal:ScenePoint,point: ScenePoint?,bounce: number?}` | World normal, optional point and restitution in [0,1]. |
| `sizeOverLife?` | `{ { number } }` | Normalized age and size multiplier keys |
| `opacityOverLife?` | `{ { number } }` | Billboard age and opacity keys |
| `art?` | `ScenePaintArt` | Camera-facing artwork, alternative to asset |
| `asset?` | `SceneModelAsset\|SceneStaticModel` | Shared particle mesh model; choose this or billboard art. |
| `count` | `number` | Particles requested per emission. |
| `lifetime` | `SceneParticleValue` | Seconds |
| `size` | `SceneParticleValue` | Starting uniform mesh scale |
| `radius?` | `SceneParticleValue` | Initial spread radius in the contact plane |
| `peakSize?` | `number` | Optional scale at one quarter of the lifetime |
| `endSize?` | `number` | Defaults to zero |
| `speed?` | `SceneParticleValue` | Launch speed along the cone ray or radially along the contact surface |
| `acceleration?` | `ScenePoint` | Constant world-space acceleration in units per second squared |
| `drag?` | `number` | Exponential velocity damping per second, default zero |
| `lift?` | `SceneParticleValue` | Speed along the contact normal |
| `offset?` | `SceneParticleValue` | Initial offset along the contact normal |

## SceneLineStyle {#scenelinestyle}

| Field | Type | Meaning |
| --- | --- | --- |
| `width` | `number` | Full ribbon width in world units. |
| `color?` | `{ number }` | RGB tint in [0,1]. |
| `image?` | `Image` | Cutout texture, stretched once between the endpoints. |
