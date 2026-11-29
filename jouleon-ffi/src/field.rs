//! Mapping between the 2D field DTOs of [`crate::api`] and `jouleon-fem2d`: template DTO →
//! solver template, `FieldMap` / `RacPoint` → DTOs.
//!
//! No physics: every value is computed by `jouleon-fem2d`. The only derived data are the
//! region outlines of a field map (mesh edges whose two sides lie in different regions, plus
//! boundary edges), a topological selection of existing mesh edges for drawing.

use std::collections::HashMap;

use jouleon_fem2d::templates::{self, EddyCurrentModel, RacPoint};
use jouleon_fem2d::{FieldMap, FieldQuantity};

use crate::api::{
    EddyTemplateDto, EddyTemplateKind, ElectrostaticResultDto, ElectrostaticTemplateDto,
    ElectrostaticTemplateKind, FieldMapDto, FieldQuantityDto, RacPointDto, RacSweepDto,
};

fn need<T: Copy>(v: Option<T>, template: &str, name: &str) -> Result<T, String> {
    v.ok_or_else(|| format!("{template} needs {name}"))
}

/// Errors if a dimension that the template does not use is set.
fn unused(template: &str, fields: &[(&str, bool)]) -> Result<(), String> {
    match fields.iter().find(|(_, set)| *set) {
        Some((name, _)) => Err(format!("{template} does not use {name}; leave it empty")),
        None => Ok(()),
    }
}

/// The `jouleon-fem2d` eddy-current template of `t`.
pub(crate) fn eddy_model(t: &EddyTemplateDto) -> Result<EddyCurrentModel, String> {
    let fem = |e: jouleon_core::Error| e.to_string();
    let (s, mu, fine) = (t.sigma, t.mu_r, t.fineness);
    let set = |o: Option<f64>| o.is_some();
    match t.kind {
        EddyTemplateKind::RoundWire => {
            let n = "round wire";
            unused(
                n,
                &[
                    ("r_inner", set(t.r_inner)),
                    ("r_outer", set(t.r_outer)),
                    ("distance", set(t.distance)),
                    ("layers", t.layers.is_some()),
                    ("thickness", set(t.thickness)),
                    ("gap", set(t.gap)),
                    ("width", set(t.width)),
                ],
            )?;
            templates::round_wire(
                need(t.radius, n, "radius in m")?,
                need(t.r_return, n, "r_return in m")?,
                s,
                mu,
                fine,
            )
            .map_err(fem)
        }
        EddyTemplateKind::Tube => {
            let n = "tube";
            unused(
                n,
                &[
                    ("radius", set(t.radius)),
                    ("distance", set(t.distance)),
                    ("layers", t.layers.is_some()),
                    ("thickness", set(t.thickness)),
                    ("gap", set(t.gap)),
                    ("width", set(t.width)),
                ],
            )?;
            templates::tube(
                need(t.r_inner, n, "r_inner in m")?,
                need(t.r_outer, n, "r_outer in m")?,
                need(t.r_return, n, "r_return in m")?,
                s,
                mu,
                fine,
            )
            .map_err(fem)
        }
        EddyTemplateKind::TwoWire => {
            let n = "two wire";
            unused(
                n,
                &[
                    ("r_return", set(t.r_return)),
                    ("r_inner", set(t.r_inner)),
                    ("r_outer", set(t.r_outer)),
                    ("layers", t.layers.is_some()),
                    ("thickness", set(t.thickness)),
                    ("gap", set(t.gap)),
                    ("width", set(t.width)),
                ],
            )?;
            templates::two_wire(
                need(t.radius, n, "radius in m")?,
                need(t.distance, n, "distance in m")?,
                s,
                mu,
                fine,
            )
            .map_err(fem)
        }
        EddyTemplateKind::FoilWinding => {
            let n = "foil winding";
            unused(
                n,
                &[
                    ("radius", set(t.radius)),
                    ("r_return", set(t.r_return)),
                    ("r_inner", set(t.r_inner)),
                    ("r_outer", set(t.r_outer)),
                    ("distance", set(t.distance)),
                ],
            )?;
            let layers = need(t.layers, n, "layers")?;
            templates::foil_winding(
                usize::try_from(layers).unwrap_or(usize::MAX),
                need(t.thickness, n, "thickness in m")?,
                need(t.gap, n, "gap in m")?,
                need(t.width, n, "width in m")?,
                s,
                mu,
                fine,
            )
            .map_err(fem)
        }
        EddyTemplateKind::Busbar => {
            let n = "busbar";
            unused(
                n,
                &[
                    ("radius", set(t.radius)),
                    ("r_inner", set(t.r_inner)),
                    ("r_outer", set(t.r_outer)),
                    ("distance", set(t.distance)),
                    ("layers", t.layers.is_some()),
                    ("gap", set(t.gap)),
                ],
            )?;
            templates::busbar(
                need(t.width, n, "width in m")?,
                need(t.thickness, n, "thickness in m")?,
                need(t.r_return, n, "r_return in m")?,
                s,
                mu,
                fine,
            )
            .map_err(fem)
        }
    }
}

pub(crate) fn quantity_to_fem(q: FieldQuantityDto) -> FieldQuantity {
    match q {
        FieldQuantityDto::CurrentDensity => FieldQuantity::CurrentDensity,
        FieldQuantityDto::LossDensity => FieldQuantity::LossDensity,
        FieldQuantityDto::FluxDensity => FieldQuantity::FluxDensity,
        FieldQuantityDto::VectorPotential => FieldQuantity::VectorPotential,
        FieldQuantityDto::ElectricField => FieldQuantity::ElectricField,
        FieldQuantityDto::Potential => FieldQuantity::Potential,
    }
}

fn quantity_from_fem(q: FieldQuantity) -> FieldQuantityDto {
    match q {
        FieldQuantity::CurrentDensity => FieldQuantityDto::CurrentDensity,
        FieldQuantity::LossDensity => FieldQuantityDto::LossDensity,
        FieldQuantity::FluxDensity => FieldQuantityDto::FluxDensity,
        FieldQuantity::VectorPotential => FieldQuantityDto::VectorPotential,
        FieldQuantity::ElectricField => FieldQuantityDto::ElectricField,
        FieldQuantity::Potential => FieldQuantityDto::Potential,
    }
}

/// Mesh edges to draw as region outlines: every edge whose triangles lie in different
/// regions, and every edge with only one triangle (outer boundary, holes). Segments as
/// x0, y0, x1, y1 (m), in triangle order (deterministic).
pub(crate) fn outlines(map: &FieldMap) -> Vec<f64> {
    // Edge (low, high vertex index) → (first triangle's region, triangles seen).
    let mut edges: HashMap<(u32, u32), (u32, u32, bool)> = HashMap::new();
    let mut order = Vec::new();
    for (t, tri) in map.triangles.iter().enumerate() {
        let region = map.region_of_triangle[t].0;
        for k in 0..3 {
            let (a, b) = (tri[k], tri[(k + 1) % 3]);
            let key = (a.min(b), a.max(b));
            match edges.get_mut(&key) {
                Some(e) => {
                    e.1 += 1;
                    if e.0 != region {
                        e.2 = true;
                    }
                }
                None => {
                    edges.insert(key, (region, 1, false));
                    order.push(key);
                }
            }
        }
    }
    let mut out = Vec::new();
    for key in order {
        let (_, n, differs) = edges[&key];
        if n == 1 || differs {
            let (p, q) = (map.nodes[key.0 as usize], map.nodes[key.1 as usize]);
            out.extend([p.x, p.y, q.x, q.y]);
        }
    }
    out
}

/// `FieldMap` → DTO; `solved` is the triangle count of the fine mesh before decimation.
pub(crate) fn field_map(map: &FieldMap, solved: usize) -> FieldMapDto {
    FieldMapDto {
        quantity: quantity_from_fem(map.quantity),
        symbol: map.quantity.symbol().to_string(),
        unit: map.unit.clone(),
        xs: map.nodes.iter().map(|p| p.x).collect(),
        ys: map.nodes.iter().map(|p| p.y).collect(),
        triangles: map.triangles.iter().flatten().copied().collect(),
        values: map.values.clone(),
        regions: map.region_of_triangle.iter().map(|r| r.0).collect(),
        min: map.min,
        max: map.max,
        outlines: outlines(map),
        triangles_solved: u32::try_from(solved).unwrap_or(u32::MAX),
    }
}

/// Sweep points of `rac_sweep` called with f = 0 first → DTO (the f = 0 point is R_dc).
pub(crate) fn rac(points: &[RacPoint]) -> RacSweepDto {
    RacSweepDto {
        r_dc_ohm_per_m: points.first().map_or(0.0, |p| p.r_ac_ohm_per_m),
        points: points
            .iter()
            .skip(1)
            .map(|p| RacPointDto {
                f_hz: p.f_hz,
                r_ac_ohm_per_m: p.r_ac_ohm_per_m,
                l_ac_h_per_m: p.l_ac_h_per_m,
                f_r: p.f_r,
                delta_skin_m: p.delta_skin_m.is_finite().then_some(p.delta_skin_m),
            })
            .collect(),
    }
}

/// [`crate::api::field2d_electrostatic`].
pub(crate) fn electrostatic(
    t: &ElectrostaticTemplateDto,
    quantity: FieldQuantityDto,
    voltage: f64,
    refinement: u32,
    max_triangles: usize,
) -> Result<ElectrostaticResultDto, String> {
    let fem = |e: jouleon_core::Error| e.to_string();
    match t.kind {
        ElectrostaticTemplateKind::Coax => {
            let n = "coax";
            unused(
                n,
                &[("width", t.width.is_some()), ("height", t.height.is_some())],
            )?;
            let model = templates::coax_capacitance(
                need(t.r_inner, n, "r_inner in m")?,
                need(t.r_outer, n, "r_outer in m")?,
                t.eps_r,
                t.fineness,
            )
            .map_err(fem)?;
            let c = model.solve_refined(refinement).map_err(fem)?;
            let full = model
                .field_map(refinement, &[voltage], quantity_to_fem(quantity), None)
                .map_err(fem)?;
            let solved = full.triangles.len();
            let map = full.decimate(max_triangles).map_err(fem)?;
            Ok(ElectrostaticResultDto {
                c_f_per_m: c.c[0][0],
                eps_eff: None,
                z0_ohm: None,
                field_map: Some(field_map(&map, solved)),
            })
        }
        ElectrostaticTemplateKind::Microstrip => {
            let n = "microstrip";
            unused(
                n,
                &[
                    ("r_inner", t.r_inner.is_some()),
                    ("r_outer", t.r_outer.is_some()),
                ],
            )?;
            let model = templates::microstrip(
                need(t.width, n, "width in m")?,
                need(t.height, n, "height in m")?,
                0.0,
                t.eps_r,
                t.fineness,
            )
            .map_err(fem)?;
            let r = model.solve_refined(refinement).map_err(fem)?;
            Ok(ElectrostaticResultDto {
                c_f_per_m: r.c_f_per_m,
                eps_eff: Some(r.eps_eff),
                z0_ohm: Some(r.z0_ohm),
                field_map: None,
            })
        }
    }
}
