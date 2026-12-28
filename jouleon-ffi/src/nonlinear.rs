//! Inductors that saturate and capacitors whose capacitance depends on the voltage: the characteristic of
//! a schematic symbol as DTO for its editor, and its curve for the preview.
//!
//! This module is a `rust_input` of `flutter_rust_bridge` (see `app/flutter_rust_bridge.yaml`); the
//! generated Dart code lives in `app/lib/src/rust/nonlinear.dart`. Pure mapping onto
//! `jouleon_io::schematic::{Saturation, CapacitorBias}`; `jouleon-core` calculates the curves.

use jouleon_core::losses::AirGap;
use jouleon_io::schematic::{inductor_from_core, CapacitorBias, Saturation, SymbolData};

use crate::schematic::{
    from_symbol, to_symbol, SchematicParamDto, SchematicSymbolDto, SchematicSymbolKind,
};

/// Kind of the data of a [`CharacteristicDto`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CharacteristicKind {
    /// Inductor: data sheet values `i_sat`, `drop`, `l_min`.
    SoftKnee,
    /// Inductor: incremental inductance dψ/di (`y` in H) over the current (`x` in A).
    IncrementalInductance,
    /// Inductor: apparent inductance ψ/i (`y` in H) over the current (`x` in A).
    ApparentInductance,
    /// Inductor: flux linkage (`y` in Wb) over the current (`x` in A).
    Flux,
    /// Inductor: core, turns and air gap (`core`).
    Core,
    /// Capacitor: C(V)/C (`y`, dimensionless) over the voltage (`x` in V).
    Derating,
    /// Capacitor: incremental capacitance dq/dv (`y` in F) over the voltage (`x` in V).
    IncrementalCapacitance,
    /// Capacitor: charge (`y` in C) over the voltage (`x` in V).
    Charge,
}

/// Library core with turns and air gap.
#[derive(Debug, Clone, PartialEq)]
pub struct InductorCoreDto {
    /// Library id of the core shape.
    pub core: String,
    /// Library id of the core material.
    pub material: String,
    /// Turns (≥ 1).
    pub turns: u32,
    /// Total length of the air gap in m (≥ 0).
    pub gap: f64,
    /// Count the fringing field of the gap (not for a toroid).
    pub fringing: bool,
    /// Core temperature in °C, for the saturation flux density.
    pub t_core: f64,
    /// End of the characteristic in A, above the highest current of the run.
    pub i_max: f64,
}

/// Characteristic of an inductor or capacitor symbol.
#[derive(Debug, Clone, PartialEq)]
pub struct CharacteristicDto {
    /// Which data is given.
    pub kind: CharacteristicKind,
    /// `SoftKnee`: saturation current in A.
    pub i_sat: Option<f64>,
    /// `SoftKnee`: relative drop of the inductance at `i_sat`, dimensionless.
    pub drop: Option<f64>,
    /// `SoftKnee`: inductance of the saturated coil in H.
    pub l_min: Option<f64>,
    /// Curves: current in A or voltage in V, strictly increasing.
    pub x: Vec<f64>,
    /// Curves: one value per `x`, unit see [`CharacteristicKind`].
    pub y: Vec<f64>,
    /// `Core`: the core. `None` when read from a symbol: a project stores the cross-section and the
    /// path length, not the ids.
    pub core: Option<InductorCoreDto>,
    /// `Core`, read from a symbol: turns.
    pub turns: Option<u32>,
    /// `Core`, read from a symbol: air gap in m.
    pub gap: Option<f64>,
}

/// The curve of a characteristic for a plot.
#[derive(Debug, Clone, PartialEq)]
pub struct CharacteristicCurveDto {
    /// Current in A or voltage in V, from 0.
    pub x: Vec<f64>,
    /// Incremental inductance in H or capacitance in F: the slope of `y`.
    pub incremental: Vec<f64>,
    /// Flux linkage in Wb or charge in C.
    pub y: Vec<f64>,
}

fn empty(kind: CharacteristicKind) -> CharacteristicDto {
    CharacteristicDto {
        kind,
        i_sat: None,
        drop: None,
        l_min: None,
        x: Vec::new(),
        y: Vec::new(),
        core: None,
        turns: None,
        gap: None,
    }
}

/// The JSON of a characteristic as stored in the project (`params.saturation` or `params.bias`).
pub(crate) fn json_of(data: &SymbolData) -> Option<String> {
    let json = match data {
        SymbolData::Inductor {
            saturation: Some(s),
            ..
        } => serde_json::to_string(s),
        SymbolData::Capacitor { bias: Some(b), .. } => serde_json::to_string(b),
        _ => return None,
    };
    json.ok()
}

/// The characteristic of `text` ([`json_of`]).
pub(crate) fn from_json<T: serde::de::DeserializeOwned>(
    name: &str,
    text: Option<&String>,
) -> Result<Option<T>, String> {
    text.map(|t| serde_json::from_str(t).map_err(|e| format!("{name}: characteristic: {e}")))
        .transpose()
}

/// The characteristic of `symbol`; `None` for a part with a constant value.
#[flutter_rust_bridge::frb(sync)]
pub fn symbol_characteristic(symbol: SchematicSymbolDto) -> Option<CharacteristicDto> {
    use CharacteristicKind as K;
    let table = |kind, x: Vec<f64>, y: Vec<f64>| CharacteristicDto {
        x,
        y,
        ..empty(kind)
    };
    Some(match to_symbol(&symbol).ok()?.data {
        SymbolData::Inductor { saturation, .. } => match saturation? {
            Saturation::SoftKnee { i_sat, drop, l_min } => CharacteristicDto {
                i_sat: Some(i_sat),
                drop: Some(drop),
                l_min: Some(l_min),
                ..empty(K::SoftKnee)
            },
            Saturation::Incremental { i, l } => table(K::IncrementalInductance, i, l),
            Saturation::Apparent { i, l } => table(K::ApparentInductance, i, l),
            Saturation::Flux { i, psi } => table(K::Flux, i, psi),
            Saturation::Core { path, turns, .. } => CharacteristicDto {
                turns: Some(turns),
                gap: Some(path.l_g),
                ..empty(K::Core)
            },
        },
        SymbolData::Capacitor { bias, .. } => match bias? {
            CapacitorBias::Derating { v, ratio } => table(K::Derating, v, ratio),
            CapacitorBias::Incremental { v, c } => table(K::IncrementalCapacitance, v, c),
            CapacitorBias::Charge { v, q } => table(K::Charge, v, q),
        },
        _ => return None,
    })
}

/// `symbol` with `characteristic`; `None` makes its value constant again. With a core the inductance of
/// the symbol becomes that of the core. Errors: a characteristic that does not fit the symbol, and the
/// errors of `jouleon-core`, e.g. for a flux that does not increase.
#[flutter_rust_bridge::frb(sync)]
pub fn symbol_with_characteristic(
    symbol: SchematicSymbolDto,
    characteristic: Option<CharacteristicDto>,
) -> Result<SchematicSymbolDto, String> {
    use CharacteristicKind as K;
    let mut s = to_symbol(&symbol)?;
    let need = |v: Option<f64>, what: &str| v.ok_or_else(|| format!("{what} is missing"));
    match (&mut s.data, characteristic) {
        (SymbolData::Inductor { saturation, .. }, None) => *saturation = None,
        (SymbolData::Capacitor { bias, .. }, None) => *bias = None,
        (SymbolData::Inductor { l, saturation, .. }, Some(d)) => {
            *saturation = Some(match d.kind {
                K::SoftKnee => Saturation::SoftKnee {
                    i_sat: need(d.i_sat, "the saturation current")?,
                    drop: need(d.drop, "the drop of the inductance")?,
                    l_min: need(d.l_min, "the saturated inductance")?,
                },
                K::IncrementalInductance => Saturation::Incremental { i: d.x, l: d.y },
                K::ApparentInductance => Saturation::Apparent { i: d.x, l: d.y },
                K::Flux => Saturation::Flux { i: d.x, psi: d.y },
                K::Core => {
                    let c = d.core.ok_or("the core is missing")?;
                    let gap = AirGap {
                        l_g: c.gap,
                        fringing: c.fringing,
                    };
                    let r =
                        inductor_from_core(&c.core, &c.material, c.turns, &gap, c.t_core, c.i_max)
                            .map_err(|e| e.to_string())?;
                    *l = r.l;
                    r.saturation
                }
                _ => return Err("this characteristic belongs to a capacitor".into()),
            });
        }
        (SymbolData::Capacitor { bias, .. }, Some(d)) => {
            *bias = Some(match d.kind {
                K::Derating => CapacitorBias::Derating { v: d.x, ratio: d.y },
                K::IncrementalCapacitance => CapacitorBias::Incremental { v: d.x, c: d.y },
                K::Charge => CapacitorBias::Charge { v: d.x, q: d.y },
                _ => return Err("this characteristic belongs to an inductor".into()),
            });
        }
        _ => return Err("only an inductor or a capacitor has a characteristic".into()),
    }
    s.data.characteristic().map_err(|e| e.to_string())?;
    // Keep the starting values of the editor that the symbol does not store.
    let mut out = from_symbol(&s);
    let known = |p: &SchematicParamDto| out.params.iter().any(|q| q.key == p.key);
    let rest: Vec<_> = (symbol.params.iter())
        .filter(|p| !known(p))
        .cloned()
        .collect();
    out.params.extend(rest);
    Ok(out)
}

/// The curve of the characteristic of `symbol` at `points` (≥ 2) even steps from 0 to the end of its
/// data; `None` for a part with a constant value. Errors: as [`symbol_with_characteristic`].
#[flutter_rust_bridge::frb(sync)]
pub fn symbol_characteristic_curve(
    symbol: SchematicSymbolDto,
    points: u32,
) -> Result<Option<CharacteristicCurveDto>, String> {
    let s = to_symbol(&symbol)?;
    let Some(c) = s.data.characteristic().map_err(|e| e.to_string())? else {
        return Ok(None);
    };
    let end = c.x.last().copied().unwrap_or(0.0);
    let n = points.max(2);
    let x: Vec<f64> = (0..n)
        .map(|k| end * f64::from(k) / f64::from(n - 1))
        .collect();
    Ok(Some(CharacteristicCurveDto {
        incremental: x.iter().map(|&x| c.incremental(x)).collect(),
        y: x.iter().map(|&x| c.value(x)).collect(),
        x,
    }))
}

/// The kinds of characteristic that fit a symbol kind, in the order of the editor; empty for a part
/// without one.
#[flutter_rust_bridge::frb(sync)]
pub fn characteristic_kinds(kind: SchematicSymbolKind) -> Vec<CharacteristicKind> {
    use CharacteristicKind as K;
    match kind {
        SchematicSymbolKind::Inductor => vec![
            K::SoftKnee,
            K::IncrementalInductance,
            K::ApparentInductance,
            K::Flux,
            K::Core,
        ],
        SchematicSymbolKind::Capacitor => {
            vec![K::Derating, K::IncrementalCapacitance, K::Charge]
        }
        _ => Vec::new(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::schematic::schematic_new_symbol;

    fn new(kind: SchematicSymbolKind) -> SchematicSymbolDto {
        schematic_new_symbol(kind, 0, 0, Vec::new())
    }

    #[test]
    fn every_kind_goes_through_the_symbol() {
        let l = new(SchematicSymbolKind::Inductor);
        let c = new(SchematicSymbolKind::Capacitor);
        assert_eq!(symbol_characteristic(l.clone()), None);
        let table = |kind, x: &[f64], y: &[f64]| CharacteristicDto {
            x: x.to_vec(),
            y: y.to_vec(),
            ..empty(kind)
        };
        let knee = CharacteristicDto {
            i_sat: Some(5.0),
            drop: Some(0.3),
            l_min: Some(1e-6),
            ..empty(CharacteristicKind::SoftKnee)
        };
        use CharacteristicKind as K;
        for (s, d) in [
            (&l, knee),
            (
                &l,
                table(K::IncrementalInductance, &[0.0, 5.0], &[1e-5, 5e-6]),
            ),
            (&l, table(K::ApparentInductance, &[1.0, 5.0], &[1e-5, 9e-6])),
            (&l, table(K::Flux, &[0.0, 5.0], &[0.0, 5e-5])),
            (&c, table(K::Derating, &[0.0, 5.0], &[1.0, 0.5])),
            (
                &c,
                table(K::IncrementalCapacitance, &[0.0, 5.0], &[1e-6, 5e-7]),
            ),
            (&c, table(K::Charge, &[0.0, 5.0], &[0.0, 5e-6])),
        ] {
            assert!(characteristic_kinds(s.kind).contains(&d.kind));
            let set = symbol_with_characteristic(s.clone(), Some(d.clone())).unwrap();
            assert_eq!(symbol_characteristic(set.clone()), Some(d));
            let curve = symbol_characteristic_curve(set.clone(), 11)
                .unwrap()
                .unwrap();
            assert_eq!((curve.x.len(), curve.x[0]), (11, 0.0));
            assert!(curve.y[0].abs() < 1e-18, "{}", curve.y[0]);
            assert_eq!(symbol_with_characteristic(set, None).unwrap(), *s);
        }
        assert_eq!(symbol_characteristic_curve(l, 11).unwrap(), None);
    }

    /// L = µ0·µr·N²·A_e/l_e without a gap.
    #[test]
    fn a_core_sets_the_inductance() {
        let core = InductorCoreDto {
            core: "example-toroid".into(),
            material: "example-ferrite".into(),
            turns: 20,
            gap: 0.0,
            fringing: false,
            t_core: 25.0,
            i_max: 10.0,
        };
        let d = CharacteristicDto {
            core: Some(core),
            ..empty(CharacteristicKind::Core)
        };
        let s = symbol_with_characteristic(new(SchematicSymbolKind::Inductor), Some(d)).unwrap();
        let g = jouleon_library::find_magnetic_core("example-toroid").unwrap();
        let g = g.core_geometry().unwrap();
        let m = jouleon_library::find_magnetic_material("example-ferrite").unwrap();
        let mu = 4e-7 * std::f64::consts::PI * m.design_material().unwrap().mu_r;
        let l = s.params.iter().find(|p| p.key == "l").unwrap().value;
        let want = 400.0 * mu * g.a_e / g.l_e;
        assert!((l / want - 1.0).abs() < 1e-6, "{l} {want}");
        let read = symbol_characteristic(s).unwrap();
        assert_eq!(
            (read.turns, read.gap, read.core),
            (Some(20), Some(0.0), None)
        );
    }

    #[test]
    fn wrong_data_is_an_error() {
        let l = new(SchematicSymbolKind::Inductor);
        let of = |kind| Some(empty(kind));
        let e = |s: &SchematicSymbolDto, d| symbol_with_characteristic(s.clone(), d).unwrap_err();
        assert!(e(&l, of(CharacteristicKind::Derating)).contains("belongs to a capacitor"));
        assert!(e(&l, of(CharacteristicKind::SoftKnee)).contains("saturation current is missing"));
        assert!(e(&l, of(CharacteristicKind::Core)).contains("core is missing"));
        assert!(!e(&l, of(CharacteristicKind::Flux)).is_empty());
        let r = new(SchematicSymbolKind::Resistor);
        assert!(e(&r, None).contains("only an inductor or a capacitor"));
        assert!(characteristic_kinds(r.kind).is_empty());
    }
}
