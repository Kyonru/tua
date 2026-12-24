//! The ground's colors and the top-down preview of a level.
//!
//! A manifest's `ground` style follows `Scene3D.groundMesh`: height bands
//! with wobbling edges, cliff colors on steep facets, textures, a painted
//! image, patches, a speckle and painted materials.
//! The bake writes it into the generated module for the game, and draws the
//! preview with the same rules, so the preview colors each facet as the
//! game does, terraces and their walls included.
use super::paint::resolve;
use super::terrace::{contour, Shape, Wall};
use super::tiles::{Canvas, Image};
use serde::Deserialize;
use std::collections::BTreeMap;
use std::fmt::Write as _;
use std::fs::File;
use std::path::{Path, PathBuf};

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
pub(super) struct Style {
    bands: Vec<Band>,
    /// Degrees from flat; facets steeper than this take their band's cliff
    /// color. The default, 45, is Scene3D's walking limit.
    cliff_angle: Option<f64>,
    paint: Option<String>,
    paint_edges: Option<String>,
    texels_per_unit: Option<f64>,
    wobble: Option<Wobble>,
    materials: Option<Vec<Material>>,
    material_map: Option<String>,
}

/// A material that a mask image or an LDtk layer paints over the ground.
/// Its name is how `ldtk.materials` refers to it.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Material {
    name: String,
    color: String,
    texture: Option<String>,
    rim: Option<String>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Wobble {
    height: f64,
    size: f64,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Band {
    top: Option<f64>,
    color: String,
    cliff: Option<String>,
    speckle: Option<Speckle>,
    patches: Option<Vec<Patch>>,
    texture: Option<String>,
    cliff_texture: Option<String>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Speckle {
    color: String,
    share: f64,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Patch {
    color: String,
    share: f64,
    size: f64,
    speckle: Option<Speckle>,
    texture: Option<String>,
}

#[derive(Default, Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
pub(super) struct Preview {
    pixels_per_cell: Option<u32>,
}

type Rgb = [u8; 3];

struct CheckedBand {
    top: f64,
    color: Rgb,
    cliff: Option<Rgb>,
    speckle: Option<(Rgb, f64)>,
    patches: Vec<CheckedPatch>,
    /// Indices into the style's textures.
    texture: Option<usize>,
    cliff_texture: Option<usize>,
}

struct CheckedPatch {
    color: Rgb,
    share: f64,
    size: f64,
    speckle: Option<(Rgb, f64)>,
    /// The patch's own texture; it takes the band's otherwise.
    texture: Option<usize>,
    /// The noise value under which the patch covers the ground.
    below: f64,
    layer: i64,
}

struct CheckedMaterial {
    name: String,
    color: Rgb,
    texture: Option<usize>,
    rim: Option<Rgb>,
}

/// The image whose red, green and blue say how much of each material
/// covers the ground, from a file or from an LDtk layer.
struct MaterialMap {
    path: Option<PathBuf>,
    image: Image,
}

/// An LDtk IntGrid layer's cells, whose values name ground materials.
pub(super) struct MaterialCells {
    pub(super) width: usize,
    pub(super) cells: Vec<u32>,
    pub(super) values: BTreeMap<u32, String>,
    /// The file, level and layer, for the report.
    pub(super) source: String,
}

/// `Scene3D.groundMesh`'s texture scale when the style sets none.
const DEFAULT_TEXELS: f64 = 8.0;
/// `Scene3D.groundMesh` keeps up to this many textures in a ground.
const MAX_TEXTURES: usize = 63;
/// Files the level writes beside its module, which a texture must not
/// replace.
const LEVEL_FILES: [&str; 8] = [
    "height.png",
    "hardness.png",
    "ground.png",
    "materials.png",
    "preview.png",
    "level.tua",
    "level-info.txt",
    "palette.txt",
];

/// A band's repeating texture, copied beside the module under its own name.
pub(super) struct Texture {
    pub(super) path: PathBuf,
    pub(super) name: String,
    image: Image,
}

pub(super) struct Paint {
    /// The file the paint comes from, unless LDtk layers are drawn over it.
    path: Option<PathBuf>,
    image: Image,
}

impl Paint {
    pub(super) fn image(&self) -> &Image {
        &self.image
    }
}

pub(super) struct Checked {
    bands: Vec<CheckedBand>,
    cliff_degrees: f64,
    paint: Option<Paint>,
    /// "pixel" or "facet", when the manifest names one; by pixel otherwise.
    paint_edges: Option<&'static str>,
    textures: Vec<Texture>,
    /// Texture pixels along one world unit, when the manifest sets it.
    texels: Option<f64>,
    /// How far band edges move, and how wide their bumps are.
    wobble: Option<(f64, f64)>,
    materials: Vec<CheckedMaterial>,
    material_map: Option<MaterialMap>,
}

/// A band's or patch's speckle color and share, checked.
fn speckle_of(speckle: Option<Speckle>, name: &str) -> Result<Option<(Rgb, f64)>, String> {
    match speckle {
        Some(s) if !(0.0..=1.0).contains(&s.share) => {
            Err(format!("{name}.speckle.share must be from 0 to 1"))
        }
        Some(s) => Ok(Some((
            rgb(&s.color, &format!("{name}.speckle.color"))?,
            s.share,
        ))),
        None => Ok(None),
    }
}

fn rgb(value: &str, name: &str) -> Result<Rgb, String> {
    value
        .strip_prefix('#')
        .filter(|s| s.len() == 6 && s.bytes().all(|b| b.is_ascii_hexdigit()))
        .and_then(|s| u32::from_str_radix(s, 16).ok())
        .map(|v| [(v >> 16) as u8, (v >> 8) as u8, v as u8])
        .ok_or_else(|| format!("{name} must be a color like \"#8FC966\", got {value:?}"))
}

pub(super) fn decode_paint(path: &Path) -> Result<(usize, usize, Vec<u8>), String> {
    let mut decoder = png::Decoder::new(File::open(path).map_err(|e| e.to_string())?);
    decoder.set_transformations(png::Transformations::EXPAND | png::Transformations::STRIP_16);
    let mut reader = decoder.read_info().map_err(|e| e.to_string())?;
    let size = reader.output_buffer_size();
    if size > 64 * 1024 * 1024 {
        return Err("paint exceeds 64 MiB decoded".into());
    }
    let mut bytes = vec![0; size];
    let info = reader.next_frame(&mut bytes).map_err(|e| e.to_string())?;
    let rgba = bytes[..info.buffer_size()]
        .chunks_exact(info.color_type.samples())
        .flat_map(|p| match *p {
            [v] => [v, v, v, 255],
            [v, a] => [v, v, v, a],
            [r, g, b] => [r, g, b, 255],
            [r, g, b, a] => [r, g, b, a],
            _ => unreachable!(),
        })
        .collect();
    Ok((info.width as usize, info.height as usize, rgba))
}

/// Read a band's texture once, however many bands name it, and return its
/// index. Every texture must be the size of the first.
fn texture(
    textures: &mut Vec<Texture>,
    root: &Path,
    inputs: &[PathBuf],
    source: &str,
    name: &str,
) -> Result<usize, String> {
    let path = resolve(root, source, inputs).map_err(|e| format!("{name}: {e}"))?;
    if let Some(index) = textures.iter().position(|t| t.path == path) {
        return Ok(index);
    }
    let (width, height, rgba) =
        decode_paint(&path).map_err(|e| format!("{}: {e}", path.display()))?;
    if let Some(first) = textures.first() {
        let (w, h) = (first.image.width, first.image.height);
        if (width, height) != (w, h) {
            return Err(format!(
                "{name} is {width} x {height} pixels; every ground texture must be {w} x {h}, the size of the first"
            ));
        }
    }
    let file = path.file_name().unwrap().to_string_lossy().into_owned();
    if LEVEL_FILES.contains(&file.as_str()) {
        return Err(format!(
            "{name}: the level writes its own {file} beside the module; rename the texture"
        ));
    }
    if textures.iter().any(|t| t.name == file) {
        return Err(format!(
            "{name}: another ground texture is also named {file}; rename one of them"
        ));
    }
    if textures.len() == MAX_TEXTURES {
        return Err(format!("ground draws at most {MAX_TEXTURES} textures"));
    }
    textures.push(Texture {
        path,
        name: file,
        image: Image {
            width,
            height,
            rgba,
        },
    });
    Ok(textures.len() - 1)
}

impl Style {
    /// Check the style as `groundMesh` would, and read its paint image and
    /// textures.
    pub(super) fn check(self, root: &Path, inputs: &[PathBuf]) -> Result<Checked, String> {
        if self.bands.is_empty() {
            return Err("ground needs at least one band in bands".into());
        }
        let count = self.bands.len();
        let mut below = f64::NEG_INFINITY;
        let mut bands = Vec::with_capacity(count);
        let mut textures = Vec::new();
        for (index, band) in self.bands.into_iter().enumerate() {
            let name = format!("ground.bands[{}]", index + 1);
            let top = match band.top {
                None if index + 1 == count => f64::INFINITY,
                None => {
                    return Err(format!(
                        "{name} needs a top; only the last band may leave it out"
                    ))
                }
                Some(top) if !top.is_finite() => return Err(format!("{name}.top must be finite")),
                Some(top) if top <= below => {
                    return Err(format!("{name}.top must be above the band before it"))
                }
                Some(top) => top,
            };
            below = top;
            let speckle = speckle_of(band.speckle, &name)?;
            let mut read = |source: Option<String>, field: &str| {
                source
                    .map(|source| {
                        let field = format!("{name}.{field}");
                        texture(&mut textures, root, inputs, &source, &field)
                    })
                    .transpose()
            };
            let texture = read(band.texture, "texture")?;
            let cliff_texture = read(band.cliff_texture, "cliffTexture")?;
            let mut patches = Vec::new();
            for (at, patch) in band.patches.into_iter().flatten().enumerate() {
                let what = format!("{name}.patches[{}]", at + 1);
                if !(0.0..=1.0).contains(&patch.share) {
                    return Err(format!("{what}.share must be from 0 to 1"));
                }
                if !(patch.size.is_finite() && patch.size > 0.0) {
                    return Err(format!("{what}.size must be a positive number"));
                }
                let own = read(patch.texture, &format!("patches[{}].texture", at + 1))?;
                patches.push(CheckedPatch {
                    color: rgb(&patch.color, &format!("{what}.color"))?,
                    share: patch.share,
                    size: patch.size,
                    speckle: speckle_of(patch.speckle, &what)?,
                    texture: own,
                    below: noise_below(patch.share),
                    layer: PATCH_LAYER - 64 * index as i64 - at as i64,
                });
            }
            bands.push(CheckedBand {
                top,
                color: rgb(&band.color, &format!("{name}.color"))?,
                cliff: band
                    .cliff
                    .map(|c| rgb(&c, &format!("{name}.cliff")))
                    .transpose()?,
                speckle,
                patches,
                texture,
                cliff_texture,
            });
        }
        let cliff_degrees = self.cliff_angle.unwrap_or(45.0);
        if !(cliff_degrees > 0.0 && cliff_degrees <= 90.0) {
            return Err("ground.cliffAngle must be in degrees, above 0 and at most 90".into());
        }
        let paint_edges = match self.paint_edges.as_deref() {
            None => None,
            Some("pixel") => Some("pixel"),
            Some("facet") => Some("facet"),
            Some(_) => return Err("ground.paintEdges must be \"pixel\" or \"facet\"".into()),
        };
        if let Some(texels) = self.texels_per_unit {
            if !(texels.is_finite() && texels > 0.0) {
                return Err("ground.texelsPerUnit must be a positive number".into());
            }
        }
        if let Some(wobble) = &self.wobble {
            if !(wobble.height.is_finite() && wobble.height >= 0.0) {
                return Err("ground.wobble.height must be a number of at least 0".into());
            }
            if !(wobble.size.is_finite() && wobble.size > 0.0) {
                return Err("ground.wobble.size must be a positive number".into());
            }
        }
        let read_image = |source: String| -> Result<(PathBuf, Image), String> {
            let path = resolve(root, &source, inputs)?;
            let (width, height, rgba) =
                decode_paint(&path).map_err(|e| format!("{}: {e}", path.display()))?;
            Ok((
                path,
                Image {
                    width,
                    height,
                    rgba,
                },
            ))
        };
        let paint = self
            .paint
            .map(read_image)
            .transpose()?
            .map(|(path, image)| Paint {
                path: Some(path),
                image,
            });
        let list = self.materials.unwrap_or_default();
        if list.len() > 3 {
            return Err("ground.materials lists at most three materials".into());
        }
        let mut materials: Vec<CheckedMaterial> = Vec::with_capacity(list.len());
        for (index, material) in list.into_iter().enumerate() {
            let name = format!("ground.materials[{}]", index + 1);
            if !super::key(&material.name) {
                return Err(format!(
                    "{name}.name must be a name like \"path\", got {:?}",
                    material.name
                ));
            }
            if materials.iter().any(|m| m.name == material.name) {
                return Err(format!(
                    "{name}.name: another material is also named {:?}",
                    material.name
                ));
            }
            let texture = material
                .texture
                .map(|source| {
                    let field = format!("{name}.texture");
                    texture(&mut textures, root, inputs, &source, &field)
                })
                .transpose()?;
            materials.push(CheckedMaterial {
                color: rgb(&material.color, &format!("{name}.color"))?,
                rim: material
                    .rim
                    .map(|c| rgb(&c, &format!("{name}.rim")))
                    .transpose()?,
                name: material.name,
                texture,
            });
        }
        let material_map = match self.material_map {
            Some(_) if materials.is_empty() => {
                return Err(
                    "ground.materialMap needs ground.materials to name its materials".into(),
                )
            }
            Some(source) => {
                let (path, image) = read_image(source)?;
                Some(MaterialMap {
                    path: Some(path),
                    image,
                })
            }
            None => None,
        };
        Ok(Checked {
            bands,
            cliff_degrees,
            paint,
            paint_edges,
            textures,
            texels: self.texels_per_unit,
            wobble: self.wobble.map(|w| (w.height, w.size)),
            materials,
            material_map,
        })
    }
}

impl Checked {
    /// Without a style, the preview shows sand up to half a unit above the
    /// water, grass above, and rock where the ground is too steep to walk.
    pub(super) fn plain(water: f64) -> Self {
        Self {
            bands: vec![
                CheckedBand {
                    top: water + 0.5,
                    color: [0xE8, 0xD2, 0x9A],
                    cliff: None,
                    speckle: None,
                    patches: Vec::new(),
                    texture: None,
                    cliff_texture: None,
                },
                CheckedBand {
                    top: f64::INFINITY,
                    color: [0x8D, 0xBF, 0x62],
                    cliff: Some([0x8C, 0x84, 0x78]),
                    speckle: None,
                    patches: Vec::new(),
                    texture: None,
                    cliff_texture: None,
                },
            ],
            cliff_degrees: 45.0,
            paint: None,
            paint_edges: None,
            textures: Vec::new(),
            texels: None,
            wobble: None,
            materials: Vec::new(),
            material_map: None,
        }
    }

    /// The textures to copy beside the module, in the order bands name them.
    pub(super) fn textures(&self) -> &[Texture] {
        &self.textures
    }

    /// One line for the level report, when the style has textures.
    pub(super) fn describe_textures(&self) -> Option<String> {
        let first = self.textures.first()?;
        let names: Vec<&str> = self.textures.iter().map(|t| t.name.as_str()).collect();
        Some(format!(
            "ground textures: {}, {} x {} pixels, {} per world unit",
            names.join(", "),
            first.image.width,
            first.image.height,
            self.texels.unwrap_or(DEFAULT_TEXELS)
        ))
    }

    pub(super) fn paint_path(&self) -> Option<&Path> {
        self.paint.as_ref().and_then(|p| p.path.as_deref())
    }

    /// The LDtk layers drawn over the base paint, for the game. The preview
    /// keeps the base alone: LDtk draws those layers itself, over it.
    pub(super) fn layered(&self, canvas: &Canvas) -> Result<Paint, String> {
        let image = canvas.over(self.paint.as_ref().map(|p| &p.image))?;
        Ok(Paint { path: None, image })
    }

    /// Give the game `paint` from here on.
    pub(super) fn set_paint(&mut self, paint: Paint) {
        self.paint = Some(paint);
    }

    /// Draw the material map from an LDtk layer's cells, one pixel a cell,
    /// each material at full cover in its channel, and return a line for
    /// the level report.
    pub(super) fn paint_materials(&mut self, cells: MaterialCells) -> Result<String, String> {
        if self.materials.is_empty() {
            return Err(
                "ldtk.materials needs ground.materials to name the materials its values paint"
                    .into(),
            );
        }
        if self.material_map.is_some() {
            return Err(
                "choose one source of ground materials: ground.materialMap or ldtk.materials"
                    .into(),
            );
        }
        let mut channels = BTreeMap::new();
        for (&value, name) in &cells.values {
            if value == 0 {
                return Err("ldtk.materials.values start at 1; 0 is unpainted ground".into());
            }
            let channel = self
                .materials
                .iter()
                .position(|m| m.name == *name)
                .ok_or_else(|| {
                    format!(
                        "ldtk.materials.values maps {value} to {name:?}, which ground.materials does not name"
                    )
                })?;
            channels.insert(value, channel);
        }
        let mut rgba = Vec::with_capacity(cells.cells.len() * 4);
        for (i, &value) in cells.cells.iter().enumerate() {
            let mut pixel = [0, 0, 0, 255];
            if value != 0 {
                let channel = channels.get(&value).ok_or_else(|| {
                    format!(
                        "the cell at column {}, row {} has IntGrid value {value}, which ldtk.materials.values does not map",
                        i % cells.width,
                        i / cells.width
                    )
                })?;
                pixel[*channel] = 255;
            }
            rgba.extend(pixel);
        }
        let painted = cells.cells.iter().filter(|&&value| value != 0).count();
        let line = format!(
            "ground materials: {}, {painted} of {} cells painted",
            cells.source,
            cells.cells.len()
        );
        self.material_map = Some(MaterialMap {
            path: None,
            image: Image {
                width: cells.width,
                height: cells.cells.len() / cells.width.max(1),
                rgba,
            },
        });
        Ok(line)
    }

    /// The material map the bake writes beside the module as
    /// `materials.png`: a file to copy, or an image to write. Materials
    /// without a map are an error.
    pub(super) fn material_map(&self) -> Result<Option<(Option<&Path>, &Image)>, String> {
        match &self.material_map {
            Some(map) => Ok(Some((map.path.as_deref(), &map.image))),
            None if self.materials.is_empty() => Ok(None),
            None => Err(
                "ground.materials needs a materialMap image or an ldtk.materials layer to paint them"
                    .into(),
            ),
        }
    }

    /// The style as a Lua table that `Scene3D.groundMesh` accepts.
    pub(super) fn write_module(&self, module: &mut String) {
        let color = |c: &Rgb| {
            format!(
                "{{ {}, {}, {} }}",
                f64::from(c[0]) / 255.0,
                f64::from(c[1]) / 255.0,
                f64::from(c[2]) / 255.0
            )
        };
        let speckle_field = |(speckle, share): &(Rgb, f64)| {
            format!(
                " speckle = {{ color = {}, share = {share} }},",
                color(speckle)
            )
        };
        module.push_str("type GroundSpeckle = { color: { number }, share: number }\n");
        module.push_str("type GroundWobble = { height: number, size: number }\n");
        module.push_str(
            "type GroundBand = { top: number?, color: { number }, cliff: { number }?, speckle: GroundSpeckle?, patches: any, texture: any, cliffTexture: any }\n",
        );
        // The field types match Scene3D's ground style exactly, so the table
        // passes to groundMesh. Image paths are typed `any` because plain
        // Lua projects have no ImageData type to name. Optional lists of
        // records, `patches` and `materials`, are `any` too: a table's
        // fields must match exactly, and Luau never finds an optional list
        // of the module's records exactly equal to Scene3D's, though the
        // records are the same.
        module.push_str(
            "local ground: { bands: { GroundBand }, cliffAngle: number?, paint: any, paintEdges: (\"pixel\" | \"facet\")?, texelsPerUnit: number?, wobble: GroundWobble?, materials: any, materialMap: any } = {\n  bands = {\n",
        );
        for band in &self.bands {
            module.push_str("    {");
            if band.top.is_finite() {
                write!(module, " top = {},", band.top).unwrap();
            }
            write!(module, " color = {},", color(&band.color)).unwrap();
            if let Some(cliff) = &band.cliff {
                write!(module, " cliff = {},", color(cliff)).unwrap();
            }
            if let Some(speckle) = &band.speckle {
                module.push_str(&speckle_field(speckle));
            }
            if !band.patches.is_empty() {
                module.push_str(" patches = {");
                for patch in &band.patches {
                    write!(
                        module,
                        " {{ color = {}, share = {}, size = {},",
                        color(&patch.color),
                        patch.share,
                        patch.size
                    )
                    .unwrap();
                    if let Some(speckle) = &patch.speckle {
                        module.push_str(&speckle_field(speckle));
                    }
                    if let Some(index) = patch.texture {
                        let name = &self.textures[index].name;
                        write!(module, " texture = here .. \"/{name}\",").unwrap();
                    }
                    module.push_str(" },");
                }
                module.push_str(" },");
            }
            for (field, index) in [
                ("texture", band.texture),
                ("cliffTexture", band.cliff_texture),
            ] {
                if let Some(index) = index {
                    let name = &self.textures[index].name;
                    write!(module, " {field} = here .. \"/{name}\",").unwrap();
                }
            }
            module.push_str(" },\n");
        }
        writeln!(
            module,
            "  }},\n  cliffAngle = {},",
            self.cliff_degrees.to_radians()
        )
        .unwrap();
        if self.paint.is_some() {
            module.push_str("  paint = here .. \"/ground.png\",\n");
        }
        if let Some(edges) = self.paint_edges {
            writeln!(module, "  paintEdges = \"{edges}\",").unwrap();
        }
        if let Some(texels) = self.texels {
            writeln!(module, "  texelsPerUnit = {texels},").unwrap();
        }
        if let Some((height, size)) = self.wobble {
            writeln!(module, "  wobble = {{ height = {height}, size = {size} }},").unwrap();
        }
        if self.material_map.is_some() {
            module.push_str("  materials = {\n");
            for material in &self.materials {
                write!(module, "    {{ color = {},", color(&material.color)).unwrap();
                if let Some(rim) = &material.rim {
                    write!(module, " rim = {},", color(rim)).unwrap();
                }
                if let Some(index) = material.texture {
                    let name = &self.textures[index].name;
                    write!(module, " texture = here .. \"/{name}\",").unwrap();
                }
                module.push_str(" },\n");
            }
            module.push_str("  },\n  materialMap = here .. \"/materials.png\",\n");
        }
        module.push_str("}\n");
    }
}

/// The grid the preview draws, in world units.
pub(super) struct Grid<'a> {
    pub(super) cells: [usize; 2],
    pub(super) origin: [f64; 2],
    pub(super) spacing: f64,
    /// World heights of the corners, row by row.
    pub(super) rows: &'a [Vec<f64>],
}

// The same repeatable value in [0, 1) that `groundMesh` gives each facet,
// and each corner of its noise lattices. Lua's `%` never goes negative, as
// `rem_euclid` does not.
const PRIME: i64 = 67108859;
fn hash(i: i64, j: i64, layer: i64) -> f64 {
    let mut h = (i * 7919 + j * 104729 + layer * 15485863 + 1).rem_euclid(PRIME);
    for _ in 0..3 {
        h = (h * h + 12345) % PRIME;
    }
    h as f64 / PRIME as f64
}

fn speckle(i: usize, j: usize, half: i64) -> f64 {
    hash(i as i64, j as i64, half)
}

// `groundMesh`'s noise layers: one for wobble, three for the sample of the
// noise, and 64 for each band's patches.
const WOBBLE_LAYER: i64 = -1;
const SAMPLE_LAYER: i64 = -2;
const PATCH_LAYER: i64 = -5;

// The noise that moves material edges in the daylight shader: a repeating
// image of this many pixels a side, of the hash on its own layer, read with
// linear filtering at one pixel to two map pixels. It moves the cut by up to
// half of EDGE_AMOUNT either way, and a rim is RIM_TEXELS texels wide.
const EDGE_SIZE: usize = 32;
const EDGE_LAYER: i64 = -100000;
const EDGE_AMOUNT: f64 = 0.6;
const RIM_TEXELS: f64 = 1.25;

/// An image read as the GPU reads it with linear filtering at `uv`, its
/// edges clamped or repeated. `pixel` gives a pixel's channels.
fn filtered(
    size: [usize; 2],
    uv: [f64; 2],
    repeat: bool,
    pixel: impl Fn(usize, usize) -> [f64; 3],
) -> [f64; 3] {
    let axis = |t: f64, n: usize| {
        let at = t * n as f64 - 0.5;
        let low = at.floor();
        let index = |i: f64| {
            if repeat {
                (i as i64).rem_euclid(n as i64) as usize
            } else {
                i.clamp(0.0, n as f64 - 1.0) as usize
            }
        };
        (index(low), index(low + 1.0), at - low)
    };
    let (x0, x1, fx) = axis(uv[0], size[0]);
    let (y0, y1, fy) = axis(uv[1], size[1]);
    let (a, b, c, d) = (pixel(x0, y0), pixel(x1, y0), pixel(x0, y1), pixel(x1, y1));
    std::array::from_fn(|k| {
        let near = a[k] + (b[k] - a[k]) * fx;
        let far = c[k] + (d[k] - c[k]) * fx;
        near + (far - near) * fy
    })
}

/// The edge noise at a world point, as the shader reads it.
fn edge_noise(uv: [f64; 2]) -> f64 {
    static NOISE: std::sync::OnceLock<Vec<f64>> = std::sync::OnceLock::new();
    let noise = NOISE.get_or_init(|| {
        let mut values = Vec::with_capacity(EDGE_SIZE * EDGE_SIZE);
        for j in 0..EDGE_SIZE {
            for i in 0..EDGE_SIZE {
                let byte = (hash(i as i64, j as i64, EDGE_LAYER) * 256.0).floor();
                values.push(byte / 255.0);
            }
        }
        values
    });
    filtered([EDGE_SIZE, EDGE_SIZE], uv, true, |i, j| {
        [noise[j * EDGE_SIZE + i]; 3]
    })[0]
}

/// `groundMesh`'s smooth noise in [0, 1], with its arithmetic in the same
/// order, so both pick the same facets.
fn smooth(x: f64, z: f64, size: f64, layer: i64) -> f64 {
    let (gx, gz) = (x / size, z / size);
    let (i, j) = (gx.floor(), gz.floor());
    let (fx, fz) = (gx - i, gz - j);
    let sx = fx * fx * (3.0 - 2.0 * fx);
    let sz = fz * fz * (3.0 - 2.0 * fz);
    let (i, j) = (i as i64, j as i64);
    let (a, b) = (hash(i, j, layer), hash(i + 1, j, layer));
    let (c, d) = (hash(i, j + 1, layer), hash(i + 1, j + 1, layer));
    let near = a + (b - a) * sx;
    let far = c + (d - c) * sx;
    near + (far - near) * sz
}

/// The value under which `share` of a sorted sample of the noise lies, one
/// point in each of 64 x 64 lattice cells, as `groundMesh` measures it.
fn noise_below(share: f64) -> f64 {
    const SAMPLE: i64 = 64;
    static SORTED: std::sync::OnceLock<Vec<f64>> = std::sync::OnceLock::new();
    if share <= 0.0 {
        return -1.0;
    }
    if share >= 1.0 {
        return 2.0;
    }
    let sorted = SORTED.get_or_init(|| {
        let mut sample = Vec::with_capacity((SAMPLE * SAMPLE) as usize);
        for j in 0..SAMPLE {
            for i in 0..SAMPLE {
                let x = i as f64 + hash(i, j, SAMPLE_LAYER - 1);
                let z = j as f64 + hash(i, j, SAMPLE_LAYER - 2);
                sample.push(smooth(x, z, 1.0, SAMPLE_LAYER));
            }
        }
        sample.sort_by(f64::total_cmp);
        sample
    });
    sorted[(share * (SAMPLE * SAMPLE) as f64).floor() as usize]
}

impl Checked {
    /// The band a height at a place belongs to, with the wobble there
    /// added: the first whose top is above it.
    fn band(&self, y: f64, x: f64, z: f64) -> &CheckedBand {
        let y = match self.wobble {
            Some((height, size)) => y + (smooth(x, z, size, WOBBLE_LAYER) * 2.0 - 1.0) * height,
            None => y,
        };
        self.bands
            .iter()
            .find(|band| y < band.top)
            .unwrap_or_else(|| self.bands.last().unwrap())
    }

    fn by_pixel(&self) -> bool {
        self.paint.is_some() && self.paint_edges != Some("facet")
    }

    /// A piece's color at a world point, with its texture's pixel there
    /// multiplied in.
    fn textured(&self, piece: &Piece, p: [f64; 3]) -> Rgb {
        self.multiply(piece.color, piece.texture, piece.normal, p)
    }

    /// A color with a texture's pixel at a world point multiplied in. The
    /// texture lies as the daylight shader lays it: seen from above on
    /// gentle ground, and from the side a steep piece faces most.
    fn multiply(&self, color: Rgb, texture: Option<usize>, normal: [f64; 3], p: [f64; 3]) -> Rgb {
        let Some(image) = texture.map(|index| &self.textures[index].image) else {
            return color;
        };
        let texels = self.texels.unwrap_or(DEFAULT_TEXELS);
        let f = normal.map(f64::abs);
        let plane = if f[1] >= f[0].max(f[2]) {
            [p[0], p[2]]
        } else if f[0] >= f[2] {
            [p[2], -p[1]]
        } else {
            [p[0], -p[1]]
        };
        let at = |v: f64, size: usize| {
            (((v * texels / size as f64).rem_euclid(1.0) * size as f64) as usize).min(size - 1)
        };
        let (column, row) = (at(plane[0], image.width), at(plane[1], image.height));
        let texel = &image.rgba[(row * image.width + column) * 4..][..3];
        std::array::from_fn(|k| ((u32::from(color[k]) * u32::from(texel[k]) + 127) / 255) as u8)
    }

    /// The material over a world point, as the daylight shader draws it:
    /// the map read with linear filtering at the center of the textures'
    /// texel there, cut at one half moved by the edge noise, with the
    /// material that covers most, its rim inside the edge, and its texture.
    fn material(&self, grid: &Grid, piece: &Piece, p: [f64; 3]) -> Option<Rgb> {
        let map = &self.material_map.as_ref()?.image;
        let texels = self.texels.unwrap_or(DEFAULT_TEXELS);
        let center = [p[0], p[2]].map(|v| ((v * texels).floor() + 0.5) / texels);
        let span = [
            grid.cells[0] as f64 * grid.spacing,
            grid.cells[1] as f64 * grid.spacing,
        ];
        let uv = [
            (center[0] - grid.origin[0]) / span[0],
            (center[1] - grid.origin[1]) / span[1],
        ];
        let cover = filtered([map.width, map.height], uv, false, |i, j| {
            let at = (j * map.width + i) * 4;
            std::array::from_fn(|k| f64::from(map.rgba[at + k]) / 255.0)
        });
        let total = cover[0] + cover[1] + cover[2];
        let pixel = (span[0] / map.width as f64).min(span[1] / map.height as f64);
        let scale = 1.0 / (EDGE_SIZE as f64 * 2.0 * pixel);
        let noise = edge_noise([center[0] * scale, center[1] * scale]);
        let cut = 0.5 + (noise - 0.5) * EDGE_AMOUNT;
        if total <= cut {
            return None;
        }
        let [r, g, b] = cover;
        let channel = if g > r && g >= b {
            1
        } else if b > r && b > g {
            2
        } else {
            0
        };
        // The runtime fills unused channels with the first material.
        let material = self.materials.get(channel).unwrap_or(&self.materials[0]);
        let rim_width = RIM_TEXELS / (pixel * texels);
        let color = match material.rim {
            Some(rim) if total < cut + rim_width => rim,
            _ => material.color,
        };
        Some(self.multiply(color, material.texture, piece.normal, p))
    }
}

/// The color of the paint over a world point, where it is opaque enough
/// for `groundMesh` to draw it: alpha of at least one half.
fn painted(paint: &Paint, grid: &Grid, x: f64, z: f64) -> Option<Rgb> {
    let paint = &paint.image;
    let span = [
        grid.cells[0] as f64 * grid.spacing,
        grid.cells[1] as f64 * grid.spacing,
    ];
    let column = ((((x - grid.origin[0]) / span[0]) * paint.width as f64).floor() as usize)
        .min(paint.width - 1);
    let row = ((((z - grid.origin[1]) / span[1]) * paint.height as f64).floor() as usize)
        .min(paint.height - 1);
    let p = &paint.rgba[(row * paint.width + column) * 4..][..4];
    (p[3] >= 128).then_some([p[0], p[1], p[2]])
}

/// A flat triangle of the drawn ground: its corners, color, texture and
/// upward unit normal, and whether materials and paint drawn by pixel cover
/// it.
struct Piece {
    corners: [[f64; 3]; 3],
    color: Rgb,
    texture: Option<usize>,
    normal: [f64; 3],
    paintable: bool,
}

/// One facet by `groundMesh`'s rules: its band's cliff color when it is
/// steep, else the paint over its center when paint colors whole facets,
/// else the speckle, when `roll` falls under its share, or the color of the
/// first patch that covers its center, or of its band. A degenerate facet
/// draws nothing.
fn facet(
    style: &Checked,
    grid: &Grid,
    steep: f64,
    roll: f64,
    corners: [[f64; 3]; 3],
) -> Option<Piece> {
    let [a, b, c] = corners;
    let (u, v) = (
        [b[0] - a[0], b[1] - a[1], b[2] - a[2]],
        [c[0] - a[0], c[1] - a[1], c[2] - a[2]],
    );
    let mut n = [
        u[1] * v[2] - u[2] * v[1],
        u[2] * v[0] - u[0] * v[2],
        u[0] * v[1] - u[1] * v[0],
    ];
    let length = (n[0] * n[0] + n[1] * n[1] + n[2] * n[2]).sqrt();
    if length < 1e-12 {
        return None;
    }
    if n[1] < 0.0 {
        n = [-n[0], -n[1], -n[2]];
    }
    let normal = [n[0] / length, n[1] / length, n[2] / length];
    let mx = (a[0] + b[0] + c[0]) / 3.0;
    let my = (a[1] + b[1] + c[1]) / 3.0;
    let mz = (a[2] + b[2] + c[2]) / 3.0;
    let band = style.band(my, mx, mz);
    let piece = |color, texture, paintable| Piece {
        corners,
        color,
        texture,
        normal,
        paintable,
    };
    if let Some(cliff) = band.cliff.filter(|_| normal[1] < steep) {
        return Some(piece(cliff, band.cliff_texture, false));
    }
    // Paint by facet keeps materials and pixel paint off its facets.
    let facet_paint = style.paint.as_ref().filter(|_| !style.by_pixel());
    if let Some(color) = facet_paint.and_then(|paint| painted(paint, grid, mx, mz)) {
        return Some(piece(color, None, false));
    }
    let patch = band
        .patches
        .iter()
        .find(|patch| smooth(mx, mz, patch.size, patch.layer) < patch.below);
    let (base, speckle, texture) = match patch {
        Some(patch) => (patch.color, patch.speckle, patch.texture.or(band.texture)),
        None => (band.color, band.speckle, band.texture),
    };
    let color = speckle
        .filter(|&(_, share)| roll < share)
        .map_or(base, |(color, _)| color);
    Some(piece(color, texture, true))
}

/// A wall's color: the cliff color of the band of the shelf above it, or
/// that band's color darkened, every other shelf darker still.
fn wall_color(style: &Checked, wall: &Wall) -> Rgb {
    let [foot, _, top, _] = wall.corners;
    let band = style.band(
        wall.top - 1e-6,
        (foot[0] + top[0]) / 2.0,
        (foot[2] + top[2]) / 2.0,
    );
    let mut amount = if band.cliff.is_some() { 1.0 } else { 0.8 };
    if wall.shelf % 2 == 1 {
        amount *= 0.88;
    }
    band.cliff
        .unwrap_or(band.color)
        .map(|c| (f64::from(c) * amount + 0.5).floor() as u8)
}

/// Twice the signed area of the triangle a, b, c.
fn edge(a: [f64; 2], b: [f64; 2], c: [f64; 2]) -> f64 {
    (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
}

/// A terraced ground's shelves and each grid corner's vertical and graded
/// shares.
pub(super) type Terraced<'a> = (&'a Shape, [&'a [f64]; 2]);

/// Draw the ground from above at `per_cell` pixels a cell: each facet in its
/// color, shaded by a light from the upper left, with the paint over it, a
/// line along the top of each terrace wall, water tinted by depth, and each
/// river band, its middle and half its width, as water.
pub(super) fn preview(
    style: &Checked,
    grid: &Grid,
    terrace: Option<Terraced>,
    water: Option<f64>,
    rivers: &[(Vec<[f64; 2]>, f64)],
    per_cell: usize,
) -> Result<Vec<u8>, String> {
    let [cells_x, cells_z] = grid.cells;
    let (width, height) = (cells_x * per_cell, cells_z * per_cell);
    if width * height > 4096 * 4096 {
        return Err(format!(
            "the {width} x {height} preview exceeds 4096 x 4096 pixels; lower preview.pixelsPerCell"
        ));
    }
    let steep = style.cliff_degrees.to_radians().cos();
    let mut pieces = Vec::with_capacity(cells_x * cells_z * 2);
    let mut walls = Vec::new();
    match terrace {
        Some((shape, shares)) => contour(
            shape,
            grid,
            shares,
            |i, j, half, corners| {
                pieces.extend(facet(style, grid, steep, speckle(i, j, half), corners));
            },
            |wall| walls.push(wall),
        ),
        None => {
            let corner = |i: usize, j: usize| {
                [
                    grid.origin[0] + i as f64 * grid.spacing,
                    grid.rows[j][i],
                    grid.origin[1] + j as f64 * grid.spacing,
                ]
            };
            for j in 0..cells_z {
                for i in 0..cells_x {
                    let (a, b, c, d) = (
                        corner(i, j),
                        corner(i + 1, j),
                        corner(i, j + 1),
                        corner(i + 1, j + 1),
                    );
                    // The B-C diagonal splits each cell, as in drawing and
                    // collision.
                    pieces.extend(facet(style, grid, steep, speckle(i, j, 0), [a, b, c]));
                    pieces.extend(facet(style, grid, steep, speckle(i, j, 1), [b, d, c]));
                }
            }
        }
    }

    // Find the piece and the ground's height under each pixel's center.
    let scale = per_cell as f64 / grid.spacing;
    let to_pixels = |p: [f64; 3]| {
        [
            (p[0] - grid.origin[0]) * scale,
            (p[2] - grid.origin[1]) * scale,
        ]
    };
    let mut owner = vec![usize::MAX; width * height];
    let mut heights = vec![0.0; width * height];
    for (index, piece) in pieces.iter().enumerate() {
        let [p, q, r] = piece.corners.map(to_pixels);
        let area = edge(p, q, r);
        if area.abs() < 1e-12 {
            continue;
        }
        let span = |axis: usize, limit: usize| {
            let low = p[axis].min(q[axis]).min(r[axis]);
            let high = p[axis].max(q[axis]).max(r[axis]);
            let first = (low - 0.5).floor().max(0.0) as usize;
            let last = ((high - 0.5).ceil().max(0.0) as usize).min(limit - 1);
            first..=last
        };
        for py in span(1, height) {
            for px in span(0, width) {
                let center = [px as f64 + 0.5, py as f64 + 0.5];
                let w = [
                    edge(q, r, center) / area,
                    edge(r, p, center) / area,
                    edge(p, q, center) / area,
                ];
                let k = py * width + px;
                if w.iter().all(|&w| w >= -1e-9) && owner[k] == usize::MAX {
                    owner[k] = index;
                    heights[k] = (0..3).map(|n| w[n] * piece.corners[n][1]).sum();
                }
            }
        }
    }
    // The pieces cover the map; a pixel that rounding left out takes its
    // neighbor's piece.
    for k in 0..owner.len() {
        if owner[k] == usize::MAX {
            let near = (0..owner.len())
                .map(|offset| (k + owner.len() - offset) % owner.len())
                .find(|&n| owner[n] != usize::MAX)
                .ok_or("the ground has no facets to draw")?;
            owner[k] = owner[near];
            heights[k] = heights[near];
        }
    }

    let light = {
        let l = [-1.0f64, 1.4, -1.0];
        let length = (l[0] * l[0] + l[1] * l[1] + l[2] * l[2]).sqrt();
        [l[0] / length, l[1] / length, l[2] / length]
    };
    // A river's water stands at least 0.6 deep in the preview.
    let finish = |color: Rgb, n: [f64; 3], y: f64, river: bool| {
        let lit = n[0] * light[0] + n[1] * light[1] + n[2] * light[2];
        let shade = (0.3 + 0.7 * lit / light[1]).clamp(0.35, 1.2);
        let mut rgb = color.map(|c| f64::from(c) * shade);
        let sea = water.filter(|level| y < *level).map(|level| level - y);
        let depth = if river {
            Some(sea.unwrap_or(0.0).max(0.6))
        } else {
            sea
        };
        if let Some(depth) = depth {
            let t = (depth / 2.5).min(1.0);
            let tint = [
                143.0 + (47.0 - 143.0) * t,
                216.0 + (111.0 - 216.0) * t,
                210.0 + (159.0 - 210.0) * t,
            ];
            let alpha = 0.55 + 0.35 * t;
            for k in 0..3 {
                rgb[k] += (tint[k] - rgb[k]) * alpha;
            }
            if depth < 0.06 {
                rgb = rgb.map(|c| c + (255.0 - c) * 0.5);
            }
        }
        rgb
    };
    let paint = style.paint.as_ref().filter(|_| style.by_pixel());
    let mut colors = Vec::with_capacity(width * height);
    for py in 0..height {
        for px in 0..width {
            let k = py * width + px;
            let piece = &pieces[owner[k]];
            let x = grid.origin[0] + (px as f64 + 0.5) / scale;
            let z = grid.origin[1] + (py as f64 + 0.5) / scale;
            let point = [x, heights[k], z];
            let color = paint
                .filter(|_| piece.paintable)
                .and_then(|paint| painted(paint, grid, x, z))
                .or_else(|| {
                    piece
                        .paintable
                        .then(|| style.material(grid, piece, point))
                        .flatten()
                })
                .unwrap_or_else(|| style.textured(piece, point));
            let river = rivers
                .iter()
                .any(|(points, half)| super::river::distance(points, x, z) < *half);
            colors.push(finish(color, piece.normal, heights[k], river));
        }
    }
    // Seen from above, a wall is a line along its top, fainter the lower
    // it stands.
    if let Some((shape, _)) = terrace {
        for wall in &walls {
            let [foot_p, foot_q, top_q, top_p] = wall.corners;
            let tall = (top_p[1] - foot_p[1]).max(top_q[1] - foot_q[1]);
            let alpha = (tall / shape.step).clamp(0.0, 1.0);
            let rgb = finish(wall_color(style, wall), wall.normal, wall.top, false);
            let (from, to) = (to_pixels(top_p), to_pixels(top_q));
            let steps = (to[0] - from[0])
                .abs()
                .max((to[1] - from[1]).abs())
                .ceil()
                .max(1.0);
            for step in 0..=steps as usize {
                let t = step as f64 / steps;
                let x = (from[0] + (to[0] - from[0]) * t).floor().max(0.0) as usize;
                let y = (from[1] + (to[1] - from[1]) * t).floor().max(0.0) as usize;
                let pixel = &mut colors[y.min(height - 1) * width + x.min(width - 1)];
                for k in 0..3 {
                    pixel[k] += (rgb[k] - pixel[k]) * alpha;
                }
            }
        }
    }
    let pixels: Vec<u8> = colors
        .iter()
        .flat_map(|rgb| rgb.map(|c| c.round().clamp(0.0, 255.0) as u8))
        .collect();
    let mut png_bytes = Vec::new();
    {
        let mut encoder = png::Encoder::new(&mut png_bytes, width as u32, height as u32);
        encoder.set_color(png::ColorType::Rgb);
        encoder.set_depth(png::BitDepth::Eight);
        encoder.set_compression(png::Compression::Default);
        encoder
            .write_header()
            .and_then(|mut writer| writer.write_image_data(&pixels))
            .map_err(|e| e.to_string())?;
    }
    Ok(png_bytes)
}

/// The preview's pixels per cell. With LDtk, the preview fills the LDtk
/// level, so the level's size must be a whole number of pixels per cell.
pub(super) fn pixels_per_cell(
    preview: &Preview,
    cells: [u32; 2],
    ldtk: Option<[u32; 2]>,
) -> Result<usize, String> {
    let Some([width, height]) = ldtk else {
        return Ok(preview.pixels_per_cell.unwrap_or(16).max(1) as usize);
    };
    // Suggest the nearest whole number of pixels per cell.
    let columns = cells[0].max(1);
    let per = preview
        .pixels_per_cell
        .unwrap_or((width + columns / 2) / columns);
    if per == 0 || width != cells[0] * per || height != cells[1] * per {
        let per = per.max(1);
        return Err(format!(
            "the preview fills the LDtk level, which is {width} x {height} pixels; for the {} x {} grid at {per} pixels per cell, set the level to {} x {} pixels",
            cells[0],
            cells[1],
            cells[0] * per,
            cells[1] * per
        ));
    }
    Ok(per as usize)
}

#[cfg(test)]
mod tests {
    use super::*;

    const SAND: Rgb = [230, 204, 153];
    const GRASS: Rgb = [102, 179, 77];
    const ROCK: Rgb = [128, 128, 128];
    const SNOW: Rgb = [255, 255, 255];
    const TRAIL: Rgb = [204, 153, 102];

    fn band(top: f64, color: Rgb, cliff: Option<Rgb>) -> CheckedBand {
        CheckedBand {
            top,
            color,
            cliff,
            speckle: None,
            patches: Vec::new(),
            texture: None,
            cliff_texture: None,
        }
    }

    fn style(cliff_degrees: f64, paint: Option<Paint>) -> Checked {
        Checked {
            bands: vec![
                band(1.0, SAND, None),
                band(4.0, GRASS, Some(ROCK)),
                band(f64::INFINITY, SNOW, None),
            ],
            cliff_degrees,
            paint,
            paint_edges: None,
            textures: Vec::new(),
            texels: None,
            wobble: None,
            materials: Vec::new(),
            material_map: None,
        }
    }

    /// Paint `columns` pixels wide and one tall, opaque where `opaque` says.
    fn trail(opaque: &[bool]) -> Paint {
        let rgba = opaque
            .iter()
            .flat_map(|&on| {
                if on {
                    [TRAIL[0], TRAIL[1], TRAIL[2], 255]
                } else {
                    [0, 0, 0, 0]
                }
            })
            .collect();
        Paint {
            path: None,
            image: Image {
                width: opaque.len(),
                height: 1,
                rgba,
            },
        }
    }

    fn decode(bytes: Vec<u8>) -> ((u32, u32), Vec<u8>) {
        let mut reader = png::Decoder::new(bytes.as_slice()).read_info().unwrap();
        let mut pixels = vec![0; reader.output_buffer_size()];
        let info = reader.next_frame(&mut pixels).unwrap();
        ((info.width, info.height), pixels)
    }

    fn colors(style: &Checked, grid: &Grid) -> Vec<Rgb> {
        let steep = style.cliff_degrees.to_radians().cos();
        let corner = |i: usize, j: usize| [i as f64, grid.rows[j][i], j as f64];
        let mut out = Vec::new();
        for j in 0..grid.cells[1] {
            for i in 0..grid.cells[0] {
                let (a, b, c, d) = (
                    corner(i, j),
                    corner(i + 1, j),
                    corner(i, j + 1),
                    corner(i + 1, j + 1),
                );
                let roll = |half| speckle(i, j, half);
                out.push(facet(style, grid, steep, roll(0), [a, b, c]).unwrap().color);
                out.push(facet(style, grid, steep, roll(1), [b, d, c]).unwrap().color);
            }
        }
        out
    }

    // The same strip and expectations as groundMesh's runtime fixture, so the
    // preview and the game color each facet alike.
    #[test]
    fn facets_take_the_colors_ground_mesh_gives_them() {
        let rows = vec![vec![0.0, 0.0, 0.0, 5.0], vec![0.0, 0.0, 2.0, 5.0]];
        let grid = Grid {
            cells: [3, 1],
            origin: [0.0, 0.0],
            spacing: 1.0,
            rows: &rows,
        };
        assert_eq!(
            colors(&style(45.0, None), &grid),
            [SAND, SAND, SAND, SAND, ROCK, SNOW]
        );
        assert_eq!(colors(&style(1.5f64.to_degrees(), None), &grid)[4], GRASS);
        let mut by_facet = style(45.0, Some(trail(&[true, false, true])));
        by_facet.paint_edges = Some("facet");
        assert_eq!(
            colors(&by_facet, &grid),
            [TRAIL, TRAIL, SAND, SAND, ROCK, TRAIL]
        );
        // By pixel, paint draws over the facets instead of recoloring them.
        by_facet.paint_edges = None;
        assert_eq!(
            colors(&by_facet, &grid),
            [SAND, SAND, SAND, SAND, ROCK, SNOW]
        );
    }

    // By pixel, the preview paints the quarter of a cell under one opaque
    // pixel of four, where by facet the cell's facets take the clear pixels
    // under their centers.
    #[test]
    fn the_preview_draws_paint_pixel_by_pixel() {
        let land = vec![vec![2.0; 2]; 2];
        let grid = Grid {
            cells: [1, 1],
            origin: [0.0, 0.0],
            spacing: 1.0,
            rows: &land,
        };
        let mut painted = style(45.0, Some(trail(&[true, false, false, false])));
        let (_, pixels) = decode(preview(&painted, &grid, None, None, &[], 8).unwrap());
        let row: Vec<&[u8]> = pixels.chunks(3).take(8).collect();
        assert!(row[..2].iter().all(|p| *p == TRAIL), "{row:?}");
        assert!(row[2..].iter().all(|p| *p == GRASS), "{row:?}");
        painted.paint_edges = Some("facet");
        let (_, pixels) = decode(preview(&painted, &grid, None, None, &[], 8).unwrap());
        assert!(pixels.chunks(3).all(|p| p == GRASS), "{pixels:?}");
    }

    // Terraced ground shows flat shelves with a line along the top of each
    // wall, here on the halfway lines at x = -2 and x = 2.
    #[test]
    fn the_preview_draws_terrace_walls() {
        let rows: Vec<Vec<f64>> = (0..2).map(|_| (0..9).map(f64::from).collect()).collect();
        let grid = Grid {
            cells: [8, 1],
            origin: [-4.0, -1.0],
            spacing: 1.0,
            rows: &rows,
        };
        let shape = Shape {
            step: 4.0,
            hardness: 1.0,
            base: 0.0,
        };
        let (vertical, graded) = (vec![1.0; 18], vec![0.0; 18]);
        let grass = Checked {
            bands: vec![band(f64::INFINITY, GRASS, None)],
            ..style(45.0, None)
        };
        let terrace = Some((&shape, [vertical.as_slice(), graded.as_slice()]));
        let ((width, _), pixels) = decode(preview(&grass, &grid, terrace, None, &[], 2).unwrap());
        assert_eq!(width, 16);
        let row: Vec<&[u8]> = pixels.chunks(3).take(16).collect();
        let walls: Vec<usize> = (0..16).filter(|&x| row[x] != GRASS).collect();
        assert_eq!(walls, [4, 12], "{row:?}");
    }

    // A slope with wobble and two patches, and the facets `groundMesh` gives
    // it in the Lua runtime: sand, grass, dry grass, its speckle and
    // flowers, one row of cells to a line. The preview must pick the same
    // facets.
    #[test]
    fn wobble_and_patches_pick_the_facets_ground_mesh_picks() {
        let rows: Vec<Vec<f64>> = (0..17)
            .map(|_| (0..17).map(|i| (f64::from(i) - 8.0) * 0.25).collect())
            .collect();
        let grid = Grid {
            cells: [16, 16],
            origin: [0.0, 0.0],
            spacing: 1.0,
            rows: &rows,
        };
        let style: Style = serde_json::from_value(serde_json::json!({
            "bands": [
                {"top": 0, "color": "#FF0000"},
                {"color": "#00FF00", "patches": [
                    {"color": "#0000FF", "share": 0.3, "size": 3,
                     "speckle": {"color": "#00FFFF", "share": 0.5}},
                    {"color": "#FFFF00", "share": 0.3, "size": 2},
                ]},
            ],
            "wobble": {"height": 1, "size": 4},
        }))
        .unwrap();
        let style = style.check(Path::new("."), &[]).unwrap();
        let letters: String = colors(&style, &grid)
            .iter()
            .map(|color| match color {
                [255, 0, 0] => 's',
                [0, 255, 0] => 'g',
                [0, 0, 255] => 'd',
                [255, 255, 0] => 'f',
                [0, 255, 255] => 'm',
                other => panic!("{other:?}"),
            })
            .collect();
        let runtime = [
            "ssssssssssssssgfffggdddmdmmfffff",
            "ssssssssssssssfffffffgdgmgmmgmgd",
            "sssssssssssssssmfffffggggggmmdmm",
            "ssssssssssssssssgggggggggggdddmd",
            "ssssssssssssssssgmgmggggggdmmmdm",
            "ssssssssssssssssmdmmmdmddmdmmmmd",
            "ssssssssssssssssdmdmdmmmdmmddmmd",
            "sssssssssssssssssfmffgggggdddmmm",
            "sssssssssssssssssgfgggggggggdmdf",
            "sssssssssssssssssgggggggggggggff",
            "sssssssssssssssssgggggggggggggff",
            "ssssssssssssssssggfffffmffffffgg",
            "ssssssssssssssssggfffffdmdffffgg",
            "ssssssssssssssssggffffmmddffffgg",
            "ssssssssssssssssgffffddmmmfffffg",
            "sssssssssssssssffffffdmmdmdffggg",
        ];
        assert_eq!(letters, runtime.concat());
    }

    #[test]
    fn wobble_and_patches_are_checked() {
        for (ground, message) in [
            (
                serde_json::json!({"bands": [{"color": "#00FF00"}], "wobble": {"height": -1, "size": 1}}),
                "ground.wobble.height must be a number of at least 0",
            ),
            (
                serde_json::json!({"bands": [{"color": "#00FF00"}], "wobble": {"height": 1, "size": 0}}),
                "ground.wobble.size must be a positive number",
            ),
            (
                serde_json::json!({"bands": [{"color": "#00FF00", "patches": [{"color": "#FFFFFF", "share": 2, "size": 1}]}]}),
                "ground.bands[1].patches[1].share must be from 0 to 1",
            ),
            (
                serde_json::json!({"bands": [{"color": "#00FF00", "patches": [{"color": "#FFFFFF", "share": 0.5, "size": -1}]}]}),
                "ground.bands[1].patches[1].size must be a positive number",
            ),
            (
                serde_json::json!({"bands": [{"color": "#00FF00", "patches": [{"color": "white", "share": 0.5, "size": 1}]}]}),
                "ground.bands[1].patches[1].color",
            ),
            (
                serde_json::json!({"bands": [{"color": "#00FF00", "patches": [{"color": "#FFFFFF", "share": 0.5, "size": 1, "speckle": {"color": "#000000", "share": 2}}]}]}),
                "ground.bands[1].patches[1].speckle.share must be from 0 to 1",
            ),
        ] {
            let style: Style = serde_json::from_value(ground).unwrap();
            let err = style.check(Path::new("."), &[]).err().unwrap();
            assert!(err.contains(message), "{err}");
        }
    }

    #[test]
    fn speckle_recolors_its_share_repeatably() {
        let rows = vec![vec![2.0; 41]; 41];
        let grid = Grid {
            cells: [40, 40],
            origin: [0.0, 0.0],
            spacing: 1.0,
            rows: &rows,
        };
        let speckled = Checked {
            bands: vec![CheckedBand {
                speckle: Some((ROCK, 0.35)),
                ..band(f64::INFINITY, GRASS, None)
            }],
            ..style(45.0, None)
        };
        let once = colors(&speckled, &grid);
        assert_eq!(once, colors(&speckled, &grid));
        let share = once.iter().filter(|c| **c == ROCK).count() as f64 / once.len() as f64;
        assert!((share - 0.35).abs() < 0.04, "{share}");
    }

    #[test]
    fn the_preview_shades_land_and_tints_water() {
        let land = vec![vec![2.0; 3]; 2];
        let grid = Grid {
            cells: [2, 1],
            origin: [0.0, 0.0],
            spacing: 1.0,
            rows: &land,
        };
        let (size, pixels) =
            decode(preview(&style(45.0, None), &grid, None, Some(0.0), &[], 4).unwrap());
        assert_eq!(size, (8, 4));
        // Flat ground facing straight up keeps its band's color.
        assert!(pixels.chunks(3).all(|p| p == GRASS), "{pixels:?}");
        let sea = vec![vec![-1.0; 3]; 2];
        let grid = Grid { rows: &sea, ..grid };
        let (_, pixels) =
            decode(preview(&style(45.0, None), &grid, None, Some(0.0), &[], 4).unwrap());
        assert!(
            pixels.chunks(3).all(|p| p[2] > p[0]),
            "water tints the seabed blue"
        );
    }

    #[test]
    fn the_preview_draws_rivers_as_water() {
        let land = vec![vec![2.0; 5]; 5];
        let grid = Grid {
            cells: [4, 4],
            origin: [0.0, 0.0],
            spacing: 1.0,
            rows: &land,
        };
        let river = [(vec![[0.0, 2.0], [4.0, 2.0]], 0.75)];
        let ((width, _), pixels) =
            decode(preview(&style(45.0, None), &grid, None, Some(0.0), &river, 4).unwrap());
        let pixel = |x: usize, y: usize| &pixels[(y * width as usize + x) * 3..][..3];
        // Rows 5 to 10 of 16 lie within 0.75 of z = 2; the land above the
        // sea keeps its color outside the band.
        for y in [5, 8, 10] {
            assert!(pixel(3, y)[2] > pixel(3, y)[0], "row {y} is water");
        }
        for y in [0, 4, 11, 15] {
            assert_eq!(pixel(3, y), GRASS, "row {y} is land");
        }
    }

    #[test]
    fn the_preview_fills_the_ldtk_level_or_names_its_size() {
        let preview = Preview::default();
        assert_eq!(pixels_per_cell(&preview, [44, 44], None), Ok(16));
        assert_eq!(
            pixels_per_cell(&preview, [44, 44], Some([704, 704])),
            Ok(16)
        );
        let err = pixels_per_cell(&preview, [44, 44], Some([700, 704])).unwrap_err();
        assert!(err.contains("set the level to 704 x 704 pixels"), "{err}");
        let fixed = Preview {
            pixels_per_cell: Some(8),
        };
        let err = pixels_per_cell(&fixed, [44, 44], Some([704, 704])).unwrap_err();
        assert!(
            err.contains("at 8 pixels per cell, set the level to 352 x 352 pixels"),
            "{err}"
        );
    }

    // A texture multiplies a piece's color, repeating every texture width
    // over texelsPerUnit. Gentle pieces take it from above; steep ones from
    // the side they face most, with the texture's top row at the top.
    /// A 5 x 3 grid of flat unit cells with a path down the middle column
    /// and a plaza cell beside it, painted as LDtk cells.
    fn path_and_plaza() -> Checked {
        let mut ground = style(45.0, None);
        ground.materials = vec![
            CheckedMaterial {
                name: "path".into(),
                color: TRAIL,
                texture: None,
                rim: Some(ROCK),
            },
            CheckedMaterial {
                name: "plaza".into(),
                color: SNOW,
                texture: None,
                rim: None,
            },
        ];
        let line = ground
            .paint_materials(MaterialCells {
                width: 5,
                cells: vec![0, 0, 1, 0, 0, 0, 0, 1, 2, 0, 0, 0, 1, 0, 0],
                values: BTreeMap::from([(1, "path".to_string()), (2, "plaza".to_string())]),
                source: "isle.ldtk [Isle] Ground".into(),
            })
            .unwrap();
        assert_eq!(
            line,
            "ground materials: isle.ldtk [Isle] Ground, 4 of 15 cells painted"
        );
        ground
    }

    #[test]
    fn materials_cut_the_map_as_the_daylight_shader_does() {
        let ground = path_and_plaza();
        let image = ground.material_map().unwrap().unwrap().1;
        assert_eq!((image.width, image.height), (5, 3));
        assert_eq!(&image.rgba[2 * 4..][..4], [255, 0, 0, 255], "path in red");
        assert_eq!(
            &image.rgba[8 * 4..][..4],
            [0, 255, 0, 255],
            "plaza in green"
        );
        assert_eq!(&image.rgba[0..4], [0, 0, 0, 255], "nothing elsewhere");
        let rows = vec![vec![0.0; 6]; 4];
        let grid = Grid {
            cells: [5, 3],
            origin: [0.0, 0.0],
            spacing: 1.0,
            rows: &rows,
        };
        let flat = Piece {
            corners: [[0.0; 3]; 3],
            color: GRASS,
            texture: None,
            normal: [0.0, 1.0, 0.0],
            paintable: true,
        };
        let at = |x: f64, z: f64| ground.material(&grid, &flat, [x, 0.0, z]);
        assert_eq!(at(2.5, 0.5), Some(TRAIL), "the middle of the path");
        assert_eq!(at(0.5, 1.5), None, "the bands away from it");
        assert_eq!(at(3.5, 1.5), Some(SNOW), "the plaza");
        // Where materials meet, the one that covers more wins: no gap, no
        // rim.
        assert_eq!(at(2.95, 1.5), Some(TRAIL));
        assert_eq!(at(3.05, 1.5), Some(SNOW));
        // Into the path from the bands: the rim, one or two texels of
        // eight to a unit, then the path.
        let across: Vec<_> = (0..64).map(|k| at(1.5 + k as f64 / 64.0, 0.5)).collect();
        let first = across.iter().position(Option::is_some).unwrap();
        let rim = across.iter().filter(|c| **c == Some(ROCK)).count();
        assert!((8..=16).contains(&rim), "{rim} samples of rim");
        assert!(across[first..first + rim].iter().all(|c| *c == Some(ROCK)));
        assert!(across[first + rim..].iter().all(|c| *c == Some(TRAIL)));
        assert!(across[..first].iter().all(Option::is_none));
        // The plaza has no rim.
        let plaza: Vec<_> = (0..64).map(|k| at(4.5 - k as f64 / 64.0, 1.5)).collect();
        assert!(plaza.iter().all(|c| c.is_none() || *c == Some(SNOW)));
    }

    #[test]
    fn materials_are_checked() {
        let mut ground = path_and_plaza();
        let cells = |values: &[(u32, &str)], cells: Vec<u32>| MaterialCells {
            width: 2,
            cells,
            values: values.iter().map(|(v, n)| (*v, n.to_string())).collect(),
            source: "isle.ldtk [Isle] Ground".into(),
        };
        let err = ground
            .paint_materials(cells(&[(1, "path")], vec![0, 1]))
            .err()
            .unwrap();
        assert!(
            err.contains("choose one source of ground materials"),
            "{err}"
        );
        ground.material_map = None;
        for (values, painted, message) in [
            (
                &[(1, "road")][..],
                vec![0, 1],
                "ldtk.materials.values maps 1 to \"road\", which ground.materials does not name",
            ),
            (
                &[(0, "path")][..],
                vec![0, 1],
                "ldtk.materials.values start at 1",
            ),
            (
                &[(1, "path")][..],
                vec![0, 1, 3, 1],
                "the cell at column 0, row 1 has IntGrid value 3, which ldtk.materials.values does not map",
            ),
        ] {
            let err = ground
                .paint_materials(cells(values, painted))
                .err()
                .unwrap();
            assert!(err.contains(message), "{err}");
        }
        let err = ground.material_map().err().unwrap();
        assert!(
            err.contains("ground.materials needs a materialMap image or an ldtk.materials layer")
        );
        let mut plain = style(45.0, None);
        let err = plain
            .paint_materials(cells(&[(1, "path")], vec![0, 1]))
            .err()
            .unwrap();
        assert!(
            err.contains("ldtk.materials needs ground.materials"),
            "{err}"
        );
        let path = serde_json::json!({"name": "path", "color": "#FFFFFF"});
        for (ground, message) in [
            (
                serde_json::json!({"bands": [{"color": "#00FF00"}], "materials": [path, path, path, path]}),
                "ground.materials lists at most three materials",
            ),
            (
                serde_json::json!({"bands": [{"color": "#00FF00"}], "materials": [path, path]}),
                "ground.materials[2].name: another material is also named \"path\"",
            ),
            (
                serde_json::json!({"bands": [{"color": "#00FF00"}], "materials": [{"name": "a path", "color": "#FFFFFF"}]}),
                "ground.materials[1].name must be a name like",
            ),
            (
                serde_json::json!({"bands": [{"color": "#00FF00"}], "materials": [{"name": "path", "color": "#FFFFFF", "rim": "brown"}]}),
                "ground.materials[1].rim",
            ),
            (
                serde_json::json!({"bands": [{"color": "#00FF00"}], "materialMap": "materials.png"}),
                "ground.materialMap needs ground.materials",
            ),
        ] {
            let style: Style = serde_json::from_value(ground).unwrap();
            let err = style.check(Path::new("."), &[]).err().unwrap();
            assert!(err.contains(message), "{err}");
        }
    }

    #[test]
    fn textures_lie_as_the_daylight_shader_lays_them() {
        // Two by two: white, half gray on the top row; black, white below.
        let rgba = [
            [255, 255, 255, 255],
            [128, 128, 128, 255],
            [0, 0, 0, 255],
            [255, 255, 255, 255],
        ]
        .concat();
        let mut ground = style(45.0, None);
        ground.textures.push(Texture {
            path: PathBuf::new(),
            name: "checks.png".into(),
            image: Image {
                width: 2,
                height: 2,
                rgba,
            },
        });
        ground.texels = Some(2.0);
        let piece = |normal: [f64; 3]| Piece {
            corners: [[0.0; 3]; 3],
            color: [200, 100, 50],
            texture: Some(0),
            normal,
            paintable: true,
        };
        let flat = piece([0.0, 1.0, 0.0]);
        assert_eq!(ground.textured(&flat, [0.25, 9.0, 0.25]), [200, 100, 50]);
        assert_eq!(ground.textured(&flat, [0.75, 9.0, 0.25]), [100, 50, 25]);
        assert_eq!(ground.textured(&flat, [0.25, 9.0, 0.75]), [0, 0, 0]);
        assert_eq!(
            ground.textured(&flat, [-0.25, 9.0, 1.25]),
            [100, 50, 25],
            "the texture repeats in both directions"
        );
        // Facing +X, the texture runs along Z and down Y.
        let east = piece([0.9, 0.3, 0.3]);
        assert_eq!(ground.textured(&east, [5.0, -0.25, 0.75]), [100, 50, 25]);
        assert_eq!(ground.textured(&east, [5.0, -0.75, 0.25]), [0, 0, 0]);
        // Facing +Z, along X.
        let south = piece([0.3, 0.3, 0.9]);
        assert_eq!(ground.textured(&south, [0.25, 0.25, 5.0]), [0, 0, 0]);
        assert_eq!(ground.textured(&south, [0.75, 0.25, 5.0]), [200, 100, 50]);
        let plain = Piece {
            texture: None,
            ..piece([0.0, 1.0, 0.0])
        };
        assert_eq!(ground.textured(&plain, [0.75, 9.0, 0.25]), [200, 100, 50]);
    }
}
