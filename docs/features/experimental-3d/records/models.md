---
icon: lucide/layers
---

# Sprites, meshes and model records

Look up billboard placement and style, directional layouts, sprite stacks and mesh or model geometry.

[← Options and results overview](index.md)

## SceneBillboardPlacement {#scenebillboardplacement}

| Field | Type | Meaning |
| --- | --- | --- |
| `position` | `ScenePoint` | feet in world space |
| `height` | `number` | positive world height |
| `yaw?` | `number` | Fixed heading in radians around world Y. Omit to face the camera. |

## SceneBillboardStyle {#scenebillboardstyle}

| Field | Type | Meaning |
| --- | --- | --- |
| `tipOffset?` | `ScenePoint` | world displacement of the top edge; feet stay fixed |
| `material?` | `SceneMaterial` | Appearance applied to this placement or part. |
| `height` | `number` | positive height in world units |
| `anchor?` | `"feet"\|"center"` | Bottom center by default; center anchors impacts at their midpoint. |
| `facing?` | `"camera"\|"upright"` | Select the orientation of the artwork. |

## SceneBillboardSway {#scenebillboardsway}

| Field | Type | Meaning |
| --- | --- | --- |
| `x` | `number` | maximum X tip displacement per unit of height |
| `z` | `number` | maximum Z tip displacement per unit of height |
| `phase` | `number` | wave phase in radians |
| `waveX` | `number` | phase advance per world X unit |
| `waveZ` | `number` | phase advance per world Z unit |

## SceneDirectionalLayout {#scenedirectionallayout}

| Field | Type | Meaning |
| --- | --- | --- |
| `directions?` | `number` | equally spaced directions in a single-row atlas |
| `rows?` | `{ SceneDirectionalRow }` | atlas rows in increasing order of elevation |
| `columns?` | `number` | atlas columns, defaults to the largest direction count |

## SceneDirectionalRow {#scenedirectionalrow}

| Field | Type | Meaning |
| --- | --- | --- |
| `elevation` | `number` | viewing elevation in radians from -pi/2 to pi/2 |
| `directions` | `number` | horizontal frames starting in column one |
| `rotate?` | `boolean` | rotate a single camera-facing view with projected heading |

## SceneStackLayout {#scenestacklayout}

| Field | Type | Meaning |
| --- | --- | --- |
| `columns` | `number` | Atlas column count. |
| `rows` | `number` | Atlas row count. |
| `slices` | `number` | Number of occupied atlas cells. |
| `order?` | `"bottomToTop"` | First cell is the bottom slice. |

## SceneStackPose {#scenestackpose}

| Field | Type | Meaning |
| --- | --- | --- |
| `position` | `ScenePoint` | bottom center in world units |
| `yaw?` | `number` | radians around world Y |

## SceneStackSize {#scenestacksize}

| Field | Type | Meaning |
| --- | --- | --- |
| `material?` | `SceneMaterial` | Appearance applied to this placement or part. |
| `width` | `number` | Full width along local X. |
| `depth` | `number` | Full extent along local Z. |
| `height` | `number` | Full vertical extent in world units. |

## SceneExtrudeOptions {#sceneextrudeoptions}

| Field | Type | Meaning |
| --- | --- | --- |
| `height` | `number` | World height of the whole image, transparent margins included. The width follows its aspect. |
| `depth` | `number` | Thickness along local Z in world units. |
| `cells?` | `number` | Blocks across the image's longer side. Omit for one block per pixel. |
| `alphaCutoff?` | `number` | Share of a block that must be opaque, above 0 and up to 1. Defaults to 0.5. |
| `sides?` | `"edge"\|{ number }` | Stretch the edge pixels' colors across the depth, or give one RGB color. Defaults to `"edge"`. |
| `outline?` | [`SceneExtrudeOutline`](#sceneextrudeoutline) | Ring of blocks around the sprite, set back from its faces. |
| `border?` | [`SceneExtrudeBorder`](#sceneextrudeborder) | Line around the whole solid, drawn inside out. |
| `anchor?` | `"feet"\|"center"` | `"feet"` stands the lowest solid block on the origin; `"center"` uses the image's center. Defaults to `"feet"`. |
| `material?` | [`SceneDaylightMaterial`](rendering.md#scenedaylightmaterial) | Appearance of the solid. The border borrows its ramp and bias. |

## SceneExtrudeOutline {#sceneextrudeoutline}

| Field | Type | Meaning |
| --- | --- | --- |
| `cells?` | `number` | Blocks the ring reaches past the sprite. Defaults to 1. |
| `color?` | `{ number }` | RGB of the ring's faces. Defaults to black. |
| `sides?` | `{ number }` | RGB of the ring's sides, the sprite's 3D block. Defaults to `color`. |

## SceneExtrudeBorder {#sceneextrudeborder}

| Field | Type | Meaning |
| --- | --- | --- |
| `cells?` | `number` | Blocks the line reaches past the solid on every side. Defaults to 1. |
| `color?` | `{ number }` | RGB of the line. Defaults to black. |

## SceneMeshPose {#scenemeshpose}

Position locates the authored pivot. Omitted rotation is zero and omitted scale is one.

| Field | Type | Meaning |
| --- | --- | --- |
| `position` | `ScenePoint` | world position of the authored pivot |
| `pitch?` | `number` | Rotation around local X in radians. |
| `yaw?` | `number` | Y-axis rotation in radians. |
| `roll?` | `number` | Z-axis rotation in radians. |
| `scale?` | `ScenePoint` | positive scale on the local axes |

## SceneMeshVertex {#scenemeshvertex}

| Field | Type | Meaning |
| --- | --- | --- |
| `position` | `ScenePoint` | local coordinates relative to the authored pivot |
| `normal` | `ScenePoint` | local surface normal |
| `u` | `number` | Horizontal texture coordinate. |
| `v` | `number` | Vertical texture coordinate. |

## SceneModelAsset {#scenemodelasset}

| Field | Type | Meaning |
| --- | --- | --- |
| `parts` | `{ SceneModelPart }` | Ordered parts; material overrides use one-based indices. |

## SceneModelBounds {#scenemodelbounds}

| Field | Type | Meaning |
| --- | --- | --- |
| `min` | `ScenePoint` | lowest indexed vertex coordinates in model space |
| `max` | `ScenePoint` | highest indexed vertex coordinates in model space |

## SceneModelBox {#scenemodelbox}

| Field | Type | Meaning |
| --- | --- | --- |
| `center` | `ScenePoint` | world-space center |
| `size` | `ScenePoint` | full dimensions before rotation |
| `scale?` | `ScenePoint` | optional positive multiplier on the target dimensions |
| `pitch?` | `number` | Rotation around local X in radians. |
| `yaw?` | `number` | Y-axis rotation in radians. |
| `roll?` | `number` | Z-axis rotation in radians. |

## SceneModelPart {#scenemodelpart}

| Field | Type | Meaning |
| --- | --- | --- |
| `mesh` | `SceneMeshAsset` | Shared geometry for this part. |
| `material?` | [`SceneDaylightMaterial`](rendering.md#scenedaylightmaterial) | Appearance applied to this placement or part. |

## SceneInstanceOffset {#sceneinstanceoffset}

Each entry in [`writeOffsets`](../surfaces.md#edit-a-few-copies) replaces
one complete row. `reserveOffsets(capacity, true)` enables yaw, scale,
tint and seed. [Terrain rows](../surfaces.md#anchor-a-patch-to-a-terrain-cell)
use `heights` instead.

| Field | Type | Meaning |
| --- | --- | --- |
| `x`, `y`, `z` | `number` | World displacement from the model pivot along each axis. |
| `yaw?` | `number` | Extra rotation in radians around world Y. Defaults to zero. |
| `scale?` | `number` | Positive uniform multiplier. Defaults to one. |
| `tint?` | `{ number }` | RGB multiplier in [0, 1]. Defaults to white. |
| `seed?` | `number` | Phase offset for mesh sway. Defaults to zero. |
| `heights?` | `{ number }` | Required only for terrain rows. Four Y offsets relative to `y` in the order returned by `field:corners(i, j)`. |

## SceneOffsetStats {#sceneoffsetstats}

[`offsetStats()`](../reference.md#scenemodelinstance) returns a snapshot.
The last three counters accumulate over the model's lifetime, including
buffer growth and resets.

| Field | Type | Meaning |
| --- | --- | --- |
| `count` | `number` | Active copies. The original placement without a stream counts as zero. |
| `capacity` | `number` | Rows reserved in the current buffer. |
| `allocations` | `number` | Instance buffers allocated. |
| `writes` | `number` | Successful calls to the buffer's `setVertices`. |
| `bytes` | `number` | Logical vertex data submitted to LÖVE. Actual driver transfers can differ. |
