//! Rivers along a level's paths, for `Scene3D.heightmap` to fit and carve.
use serde::Deserialize;
use std::collections::BTreeMap;
use std::fmt::Write as _;

/// A river in the manifest: the level path it follows and its channel.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Rule {
    /// The level path, by default the river's own name.
    path: Option<String>,
    width: f64,
    depth: Option<f64>,
    bank: Option<f64>,
    /// The height of the water it runs into; by default the level's water.
    outlet: Option<f64>,
}

pub(super) struct River {
    name: String,
    path: String,
    points: Vec<[f64; 2]>,
    width: f64,
    depth: Option<f64>,
    bank: Option<f64>,
    outlet: Option<f64>,
}

/// Check each river and find its path. Rivers need a PNG height map,
/// since only `Scene3D.heightmap` carves them.
pub(super) fn check(
    rules: BTreeMap<String, Rule>,
    paths: &BTreeMap<String, Vec<[f64; 2]>>,
    water: Option<f64>,
    height_map: bool,
) -> Result<Vec<River>, String> {
    if !rules.is_empty() && !height_map {
        return Err("rivers need a PNG heightMap, which Scene3D.heightmap carves".into());
    }
    let mut rivers = Vec::new();
    for (name, rule) in rules {
        if !super::key(&name) {
            return Err(format!("invalid river name {name:?}"));
        }
        let path = rule.path.unwrap_or_else(|| name.clone());
        let points = paths.get(&path).ok_or_else(|| {
            format!("river {name:?} follows path {path:?}, which ldtk.paths does not define")
        })?;
        let positive = |value: f64| value.is_finite() && value > 0.0;
        if !positive(rule.width) {
            return Err(format!("river {name:?} width must be positive"));
        }
        if rule.depth.is_some_and(|depth| !positive(depth)) {
            return Err(format!("river {name:?} depth must be positive"));
        }
        if rule
            .bank
            .is_some_and(|bank| !bank.is_finite() || bank < 0.0)
        {
            return Err(format!("river {name:?} bank must not be negative"));
        }
        if rule.outlet.is_some_and(|outlet| !outlet.is_finite()) {
            return Err(format!("river {name:?} outlet must be a finite height"));
        }
        rivers.push(River {
            name,
            path,
            points: points.clone(),
            width: rule.width,
            depth: rule.depth,
            bank: rule.bank,
            outlet: rule.outlet.or(water),
        });
    }
    Ok(rivers)
}

pub(super) fn describe(rivers: &[River], report: &mut String) {
    for river in rivers {
        write!(
            report,
            "River {}: path {}, {} wide",
            river.name, river.path, river.width
        )
        .unwrap();
        if let Some(outlet) = river.outlet {
            write!(report, ", runs into water at {outlet}").unwrap();
        }
        report.push('\n');
    }
}

/// The rivers as settings for `Scene3D.heightmap`. A function serves them,
/// as `path` serves paths, so after a hot reload the game reads the new
/// ones: a reload keeps the values already in the module's table.
pub(super) fn write_module(rivers: &[River], module: &mut String) {
    module.push_str("type River = { points: { { x: number, z: number } }, width: number, depth: number?, bank: number?, outlet: number? }\n");
    module.push_str("local riverSettings: { [string]: River } = {\n");
    for river in rivers {
        writeln!(module, "  {} = {{", super::field_name(&river.name)).unwrap();
        module.push_str("    points = {\n");
        for [x, z] in &river.points {
            writeln!(module, "      {{ x = {x}, z = {z} }},").unwrap();
        }
        module.push_str("    },\n");
        writeln!(module, "    width = {},", river.width).unwrap();
        for (field, value) in [
            ("depth", river.depth),
            ("bank", river.bank),
            ("outlet", river.outlet),
        ] {
            if let Some(value) = value {
                writeln!(module, "    {field} = {value},").unwrap();
            }
        }
        module.push_str("  },\n");
    }
    module.push_str(
        "}\nlocal function rivers(_): { [string]: River }\n  return riverSettings\nend\n",
    );
}

/// Each river's middle as the runtime smooths it, and half the width of its
/// water, which the runtime widens to at least three quarters of a cell.
pub(super) fn bands(rivers: &[River], spacing: f64) -> Vec<(Vec<[f64; 2]>, f64)> {
    rivers
        .iter()
        .map(|river| {
            let mut points = river.points.clone();
            for _ in 0..2 {
                let mut cut = vec![points[0]];
                for pair in points.windows(2) {
                    let [a, b] = [pair[0], pair[1]];
                    cut.push([0.75 * a[0] + 0.25 * b[0], 0.75 * a[1] + 0.25 * b[1]]);
                    cut.push([0.25 * a[0] + 0.75 * b[0], 0.25 * a[1] + 0.75 * b[1]]);
                }
                cut.push(points[points.len() - 1]);
                points = cut;
            }
            (points, (river.width / 2.0).max(0.75 * spacing))
        })
        .collect()
}

/// Distance on X/Z from a point to a polyline.
pub(super) fn distance(points: &[[f64; 2]], x: f64, z: f64) -> f64 {
    points
        .windows(2)
        .map(|pair| {
            let [a, b] = [pair[0], pair[1]];
            let (ex, ez) = (b[0] - a[0], b[1] - a[1]);
            let length = ex * ex + ez * ez;
            let t = if length > 0.0 {
                (((x - a[0]) * ex + (z - a[1]) * ez) / length).clamp(0.0, 1.0)
            } else {
                0.0
            };
            (x - a[0] - ex * t).hypot(z - a[1] - ez * t)
        })
        .fold(f64::INFINITY, f64::min)
}

#[cfg(test)]
mod tests {
    use super::{bands, check, distance, write_module, Rule};
    use std::collections::BTreeMap;

    fn rule(path: Option<&str>, width: f64) -> Rule {
        Rule {
            path: path.map(str::to_owned),
            width,
            depth: None,
            bank: None,
            outlet: None,
        }
    }

    #[test]
    fn rivers_follow_paths_and_run_into_the_level_water() {
        let paths = BTreeMap::from([
            ("stream".to_owned(), vec![[0.0, 0.0], [4.0, 0.0]]),
            ("creek".to_owned(), vec![[0.0, 2.0], [0.0, 6.0]]),
        ]);
        let mut rules = BTreeMap::from([
            ("stream".to_owned(), rule(None, 1.5)),
            ("brook".to_owned(), rule(Some("creek"), 2.0)),
        ]);
        rules.get_mut("brook").unwrap().depth = Some(0.4);
        rules.get_mut("brook").unwrap().outlet = Some(1.0);
        let rivers = check(rules, &paths, Some(0.0), true).unwrap();
        let mut module = String::new();
        write_module(&rivers, &mut module);
        assert!(
            module.contains("  brook = {\n    points = {\n      { x = 0, z = 2 },\n      { x = 0, z = 6 },\n    },\n    width = 2,\n    depth = 0.4,\n    outlet = 1,\n  },"),
            "{module}"
        );
        assert!(
            module.contains("  stream = {\n    points = {\n      { x = 0, z = 0 },\n      { x = 4, z = 0 },\n    },\n    width = 1.5,\n    outlet = 0,\n  },"),
            "{module}"
        );
        let mut report = String::new();
        super::describe(&rivers, &mut report);
        assert!(report.contains("River brook: path creek, 2 wide, runs into water at 1\n"));

        // The preview draws each river as the runtime smooths and widens it.
        let drawn = bands(&rivers, 4.0);
        let (points, half) = &drawn[1];
        assert_eq!(
            *half, 3.0,
            "the runtime widens the bed to three quarters of a cell"
        );
        assert_eq!(points[0], [0.0, 0.0]);
        assert_eq!(points[points.len() - 1], [4.0, 0.0]);
        assert_eq!(distance(points, 2.0, 1.5), 1.5);
        assert_eq!(
            distance(points, -1.0, 0.0),
            1.0,
            "past an end, the distance to it"
        );
    }

    #[test]
    fn rivers_reject_missing_paths_and_bad_channels() {
        let paths = BTreeMap::from([("stream".to_owned(), vec![[0.0, 0.0], [4.0, 0.0]])]);
        let fails = |rule: Rule, height_map: bool, text: &str| {
            let rules = BTreeMap::from([("stream".to_owned(), rule)]);
            let error = check(rules, &paths, None, height_map)
                .err()
                .unwrap_or_default();
            assert!(error.contains(text), "{error}");
        };
        fails(rule(None, 1.0), false, "rivers need a PNG heightMap");
        fails(
            rule(Some("road"), 1.0),
            true,
            "follows path \"road\", which ldtk.paths does not define",
        );
        fails(rule(None, 0.0), true, "width must be positive");
        let mut deep = rule(None, 1.0);
        deep.depth = Some(-1.0);
        fails(deep, true, "depth must be positive");
        let mut banked = rule(None, 1.0);
        banked.bank = Some(-0.5);
        fails(banked, true, "bank must not be negative");
        let mut outlet = rule(None, 1.0);
        outlet.outlet = Some(f64::NAN);
        fails(outlet, true, "outlet must be a finite height");
        let rules = BTreeMap::from([("bad name".to_owned(), rule(None, 1.0))]);
        assert!(check(rules, &paths, None, true)
            .err()
            .unwrap_or_default()
            .contains("invalid river name"));
    }
}
