//! Stray field on the 2D field pages: flux density over the distance and the voltage induced in a loop.
//!
//! This module is a `rust_input` of `flutter_rust_bridge` (see `app/flutter_rust_bridge.yaml`). Pure
//! mapping onto `jouleon_fem2d::stray`; no physics here.

use jouleon_fem2d::custom::CustomModel;
use jouleon_fem2d::stray::{BelowFrom, StrayField, VictimLoop};
use jouleon_fem2d::Point2;

use crate::api::EddyTemplateDto;

/// The conductors and their current.
#[derive(Debug, Clone, PartialEq)]
pub struct StraySourceDto {
    /// A template; `None`: `model_json`.
    pub template: Option<EddyTemplateDto>,
    /// A free model (JSON of `jouleon_fem2d::custom::CustomModel`).
    pub model_json: Option<String>,
    /// Coil of the free model that carries the current; `None`: the first one.
    pub coil: Option<String>,
    /// Frequency in Hz, ≥ 0.
    pub frequency: f64,
    /// Peak value of the current in A.
    pub current_peak: f64,
    /// Refinements of the mesh of the template, count; a free model brings its own.
    pub refinement: u32,
}

/// A line and a victim in the field. In an axisymmetric model x is r and y is z.
#[derive(Debug, Clone, PartialEq)]
pub struct StrayRequestDto {
    /// Start of the line in m.
    pub from_x: f64,
    /// Start of the line in m.
    pub from_y: f64,
    /// End of the line in m.
    pub to_x: f64,
    /// End of the line in m.
    pub to_y: f64,
    /// Points on the line, count.
    pub points: u32,
    /// Peak flux density in T for which the distance is wanted.
    pub b_limit: Option<f64>,
    /// The loop in which a voltage is induced.
    pub victim: Option<StrayVictimDto>,
}

/// A loop of two conductors along z; in an axisymmetric model the circle through the first point.
#[derive(Debug, Clone, PartialEq)]
pub struct StrayVictimDto {
    /// First conductor in m.
    pub go_x: f64,
    /// First conductor in m.
    pub go_y: f64,
    /// Second conductor in m; not used in an axisymmetric model.
    pub back_x: f64,
    /// Second conductor in m; not used in an axisymmetric model.
    pub back_y: f64,
    /// Length along z in m; not used in an axisymmetric model.
    pub length: f64,
    /// Turns, count.
    pub turns: f64,
}

/// What the field induces in the victim; peak values.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct StrayInducedDto {
    /// Flux linkage in Wb.
    pub flux_linkage: f64,
    /// Mutual inductance in H.
    pub mutual: f64,
    /// Voltage in V.
    pub voltage: f64,
}

/// Result of [`field2d_stray`]; peak values.
#[derive(Debug, Clone, PartialEq)]
pub struct StrayResultDto {
    /// The model is a body of revolution.
    pub axisymmetric: bool,
    /// Distances from the start of the line in m.
    pub distance: Vec<f64>,
    /// Flux density in T at these distances.
    pub b: Vec<f64>,
    /// Distance in m from which on the flux density stays below the limit; `None` without a limit, or if
    /// it is above at the end of the line.
    pub below_from: Option<f64>,
    /// `None` without a victim.
    pub induced: Option<StrayInducedDto>,
}

fn field(s: &StraySourceDto) -> Result<StrayField, String> {
    match (&s.template, &s.model_json) {
        (Some(t), None) => crate::field::eddy_model(t)?
            .stray_field(s.frequency, s.refinement, s.current_peak)
            .map_err(|e| e.to_string()),
        (None, Some(json)) => {
            let model: CustomModel =
                serde_json::from_str(json).map_err(|e| format!("model: {e}"))?;
            let built = model.build().map_err(|e| e.to_string())?;
            built
                .stray_field(s.coil.as_deref(), s.frequency, s.current_peak)
                .map_err(|e| e.to_string())
        }
        _ => Err("stray field: give a template or a model".into()),
    }
}

/// Flux density along a line and the voltage induced in a victim (`jouleon_fem2d::stray`). Async on the
/// Dart side. Errors: a point outside the model, values out of range, the solver's errors.
pub fn field2d_stray(
    source: StraySourceDto,
    request: StrayRequestDto,
) -> Result<StrayResultDto, String> {
    let field = field(&source)?;
    let r = request;
    let (from, to) = (Point2::new(r.from_x, r.from_y), Point2::new(r.to_x, r.to_y));
    let n = r.points as usize;
    let err = |e: jouleon_core::Error| e.to_string();
    let line = field.along(from, to, n).map_err(err)?;
    let below = r.b_limit.map(|b| field.below_from(from, to, b, n.max(500)));
    let induced = r.victim.map(|v| {
        let go = Point2::new(v.go_x, v.go_y);
        if field.is_axisymmetric() {
            return field.induced_coaxial(go, v.turns);
        }
        field.induced(&VictimLoop {
            go,
            back: Point2::new(v.back_x, v.back_y),
            length: v.length,
            turns: v.turns,
        })
    });
    Ok(StrayResultDto {
        axisymmetric: field.is_axisymmetric(),
        distance: line.iter().map(|p| p.distance).collect(),
        b: line.iter().map(|p| p.field.b_abs_t).collect(),
        below_from: match below.transpose().map_err(err)? {
            Some(BelowFrom::Start) => Some(0.0),
            Some(BelowFrom::Distance(d)) => Some(d),
            Some(BelowFrom::Beyond) | None => None,
        },
        induced: induced.transpose().map_err(err)?.map(|i| StrayInducedDto {
            flux_linkage: i.flux_linkage.norm(),
            mutual: i.mutual.re,
            voltage: i.voltage.norm(),
        }),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::EddyTemplateKind;

    /// μ0 in H/m (CODATA 2018).
    const MU0: f64 = 1.256_637_062_12e-6;

    /// Two wires 10 mm apart with 10 A: |B| on their line is μ0·I/(2π)·(1/(x − d/2) − 1/(x + d/2)).
    #[test]
    fn stray_field_of_two_wires() {
        let source = StraySourceDto {
            template: Some(EddyTemplateDto {
                kind: EddyTemplateKind::TwoWire,
                radius: Some(1e-3),
                r_return: None,
                r_inner: None,
                r_outer: None,
                distance: Some(10e-3),
                layers: None,
                thickness: None,
                gap: None,
                width: None,
                sigma: 5.8e7,
                mu_r: 1.0,
                fineness: 0.5,
            }),
            model_json: None,
            coil: None,
            frequency: 0.0,
            current_peak: 10.0,
            refinement: 0,
        };
        let b = |x: f64| MU0 * 10.0 / std::f64::consts::TAU * (1.0 / (x - 5e-3) - 1.0 / (x + 5e-3));
        let request = StrayRequestDto {
            from_x: 10e-3,
            from_y: 0.0,
            to_x: 50e-3,
            to_y: 0.0,
            points: 41,
            b_limit: Some(b(30e-3)),
            victim: Some(StrayVictimDto {
                go_x: 20e-3,
                go_y: 0.0,
                back_x: 22e-3,
                back_y: 0.0,
                length: 0.1,
                turns: 1.0,
            }),
        };
        let r = field2d_stray(source.clone(), request.clone()).unwrap();
        assert!(!r.axisymmetric);
        for (d, got) in r.distance.iter().zip(&r.b) {
            assert!((got / b(10e-3 + d) - 1.0).abs() < 0.03, "{d}: {got}");
        }
        assert!((r.below_from.unwrap() / 20e-3 - 1.0).abs() < 0.03);
        let i = r.induced.unwrap();
        // The field in the middle of the narrow loop times its area.
        assert!((i.flux_linkage / (b(21e-3) * 2e-3 * 0.1) - 1.0).abs() < 0.03);
        assert_eq!(i.voltage, 0.0);

        let far = StrayRequestDto {
            to_x: 10.0,
            ..request
        };
        assert!(field2d_stray(source.clone(), far.clone()).is_err());
        let none = StraySourceDto {
            template: None,
            ..source
        };
        assert!(field2d_stray(none, far).is_err());
    }
}
