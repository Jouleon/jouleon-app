//! Field probe of the 2D field results (v2.14.0): φ or A_z, E or B and the region at points of
//! a solved field, read through `jouleon_fem2d::probe`.
//!
//! A [`FieldProbeSession`] is opened from the same inputs as the field map it belongs to (the
//! template, the free-geometry model or the Gmsh mesh with its setup): it solves the field
//! once more with `jouleon-fem2d` and keeps the full (not decimated) mesh and the nodal
//! solution on the Rust side, so every later [`FieldProbeSession::probe`] only locates the
//! point and recovers the gradient. The microstrip template keeps no solution (its mesh and
//! potential are internal to `jouleon-fem2d`); its session solves again per probe call
//! (`MicrostripModel::probe`).
//!
//! No physics here: the solves, the interpolation and the gradient recovery are those of
//! `jouleon-fem2d`; this module only builds the solver input and copies the results.

use std::collections::HashMap;

use jouleon_fem2d::custom::BuiltModel;
use jouleon_fem2d::eddy::{solve_eddy_current_observed, EddyCurrentSolution};
use jouleon_fem2d::electrostatics::{axisymmetric_potential, potential, ElectrostaticProblem};
use jouleon_fem2d::magnetostatics::{vector_potential, MagnetostaticProblem};
use jouleon_fem2d::nonlinear::{solve_nonlinear, NewtonOptions};
use jouleon_fem2d::probe::{
    probe_eddy, probe_electrostatic, probe_electrostatic_axisymmetric, probe_magnetostatic,
    ElectricProbe, HarmonicMagneticProbe, MagneticProbe,
};
use jouleon_fem2d::templates::{self, MicrostripModel};
use jouleon_fem2d::{mesh_geometry, MaterialId, Mesh, ModelKind, Point2, RegionId};

use crate::api::{
    CustomSolveDto, CustomSolveKind, EddyTemplateDto, ElectrostaticTemplateDto,
    ElectrostaticTemplateKind, FieldControl, GmshMaterialDto, GmshRegionSetupDto, GmshSolveKind,
};
use crate::field::fem_error;
use crate::field_v12::{
    custom_built, gmsh_coils, gmsh_electrostatic_setup, gmsh_import, gmsh_materials, region_name,
};

/// What the values of a [`FieldProbeDto`] are.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FieldProbeKind {
    /// Planar magnetostatics (F2, also the L(I) solve at its largest current): A_z in Wb/m,
    /// B = (B_x, B_y) in T.
    Magnetostatic,
    /// Planar eddy currents (F3): peak phasors Â_z in Wb/m and B̂ = (B̂_x, B̂_y) in T, phase
    /// relative to the loop current; `*_im` hold the imaginary parts.
    EddyCurrent,
    /// Planar electrostatics (F4): φ in V, E = (E_x, E_y) in V/m.
    Electrostatic,
    /// Axisymmetric electrostatics (F4, x = r, y = z): φ in V, E = (E_r, E_z) in V/m.
    ElectrostaticAxisymmetric,
}

/// Field values at one point (from `jouleon_fem2d::probe`).
#[derive(Debug, Clone, PartialEq)]
pub struct FieldProbeDto {
    /// x coordinate of the point in m (axisymmetric: r).
    pub x: f64,
    /// y coordinate of the point in m (axisymmetric: z).
    pub y: f64,
    /// What the values are; fixes the units below.
    pub kind: FieldProbeKind,
    /// Region id of the triangle the values come from (on an edge between regions: one side).
    pub region: u32,
    /// Name of the region: the shape of a free-geometry model or the physical group of a Gmsh
    /// mesh; `None` for the templates.
    pub region_name: Option<String>,
    /// Material of the region (free-geometry models only; `None` elsewhere or for a void).
    pub material: Option<String>,
    /// Potential: A_z in Wb/m (magnetic; eddy current: Re Â_z, peak) or φ in V (electric).
    pub potential: f64,
    /// Im Â_z in Wb/m (eddy current only).
    pub potential_im: Option<f64>,
    /// First field component: B_x in T (eddy current: Re B̂_x, peak), E_x or E_r in V/m.
    pub field_x: f64,
    /// Second field component: B_y in T (eddy current: Re B̂_y, peak), E_y or E_z in V/m.
    pub field_y: f64,
    /// Im B̂_x in T (eddy current only).
    pub field_x_im: Option<f64>,
    /// Im B̂_y in T (eddy current only).
    pub field_y_im: Option<f64>,
    /// Field magnitude |B| in T (eddy current: (|B̂_x|² + |B̂_y|²)^½, peak) or |E| in V/m.
    pub field_abs: f64,
}

/// An F4 problem with owned data (`ElectrostaticProblem` borrows).
struct OwnedElectrostatic {
    mesh: Mesh,
    eps_r: Vec<(MaterialId, f64)>,
    conductors: Vec<Vec<RegionId>>,
    ground: Vec<RegionId>,
}

impl OwnedElectrostatic {
    fn problem(&self) -> ElectrostaticProblem<'_> {
        ElectrostaticProblem {
            mesh: &self.mesh,
            eps_r: &self.eps_r,
            conductors: &self.conductors,
            ground: &self.ground,
        }
    }

    fn of(p: &ElectrostaticProblem<'_>) -> Self {
        OwnedElectrostatic {
            mesh: p.mesh.clone(),
            eps_r: p.eps_r.to_vec(),
            conductors: p.conductors.to_vec(),
            ground: p.ground.to_vec(),
        }
    }
}

/// The solved field a session probes.
enum Solution {
    Magnetostatic {
        mesh: Mesh,
        a: Vec<f64>,
    },
    Eddy {
        mesh: Mesh,
        /// Â per vertex for 1 A (Wb/m, peak).
        solution: Box<EddyCurrentSolution>,
        current_peak: f64,
    },
    Electrostatic {
        problem: OwnedElectrostatic,
        phi: Vec<f64>,
        axisymmetric: bool,
    },
    Microstrip {
        model: Box<MicrostripModel>,
        refinement: u32,
        voltage: f64,
    },
}

/// A solved 2D field that can be probed at points (see the module documentation). Opaque in
/// Dart; open one per shown field result and dispose it with the result.
#[flutter_rust_bridge::frb(opaque)]
pub struct FieldProbeSession {
    solution: Solution,
    /// Region id → (region name, material name).
    names: HashMap<u32, (Option<String>, Option<String>)>,
}

impl FieldProbeSession {
    /// What the values of [`FieldProbeSession::probe`] are.
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn kind(&self) -> FieldProbeKind {
        match &self.solution {
            Solution::Magnetostatic { .. } => FieldProbeKind::Magnetostatic,
            Solution::Eddy { .. } => FieldProbeKind::EddyCurrent,
            Solution::Electrostatic {
                axisymmetric: true, ..
            } => FieldProbeKind::ElectrostaticAxisymmetric,
            Solution::Electrostatic { .. } | Solution::Microstrip { .. } => {
                FieldProbeKind::Electrostatic
            }
        }
    }

    /// Field values at the point (`x`, `y`) in m (axisymmetric: r, z), from
    /// `jouleon_fem2d::probe` on the full solved mesh. Errors: a point outside the mesh
    /// (the core's text), a non-finite coordinate. Async on the Dart side.
    pub fn probe(&self, x: f64, y: f64) -> Result<FieldProbeDto, String> {
        if !(x.is_finite() && y.is_finite()) {
            return Err(format!("probe point must be finite, got ({x}, {y}) m"));
        }
        let pts = [Point2::new(x, y)];
        let kind = self.kind();
        let mut dto = match &self.solution {
            Solution::Magnetostatic { mesh, a } => magnetic(first(
                probe_magnetostatic(mesh, a, &pts).map_err(fem_error)?,
            )?),
            Solution::Eddy {
                mesh,
                solution,
                current_peak,
            } => harmonic(first(
                probe_eddy(mesh, &solution.a, *current_peak, &pts).map_err(fem_error)?,
            )?),
            Solution::Electrostatic {
                problem,
                phi,
                axisymmetric,
            } => {
                let p = problem.problem();
                let r = if *axisymmetric {
                    probe_electrostatic_axisymmetric(&p, phi, &pts)
                } else {
                    probe_electrostatic(&p, phi, &pts)
                };
                electric(first(r.map_err(fem_error)?)?, kind)
            }
            Solution::Microstrip {
                model,
                refinement,
                voltage,
            } => electric(
                first(
                    model
                        .probe(*refinement, *voltage, &pts)
                        .map_err(fem_error)?,
                )?,
                kind,
            ),
        };
        if let Some((name, material)) = self.names.get(&dto.region) {
            dto.region_name = name.clone();
            dto.material = material.clone();
        }
        Ok(dto)
    }
}

fn first<T>(v: Vec<T>) -> Result<T, String> {
    v.into_iter()
        .next()
        .ok_or_else(|| "the probe returned no value".to_string())
}

fn magnetic(p: MagneticProbe) -> FieldProbeDto {
    FieldProbeDto {
        x: p.point.x,
        y: p.point.y,
        kind: FieldProbeKind::Magnetostatic,
        region: p.region.0,
        region_name: None,
        material: None,
        potential: p.a_wb_per_m,
        potential_im: None,
        field_x: p.b_t[0],
        field_y: p.b_t[1],
        field_x_im: None,
        field_y_im: None,
        field_abs: p.b_abs_t,
    }
}

fn harmonic(p: HarmonicMagneticProbe) -> FieldProbeDto {
    FieldProbeDto {
        x: p.point.x,
        y: p.point.y,
        kind: FieldProbeKind::EddyCurrent,
        region: p.region.0,
        region_name: None,
        material: None,
        potential: p.a_wb_per_m.re,
        potential_im: Some(p.a_wb_per_m.im),
        field_x: p.b_t[0].re,
        field_y: p.b_t[1].re,
        field_x_im: Some(p.b_t[0].im),
        field_y_im: Some(p.b_t[1].im),
        field_abs: p.b_abs_t,
    }
}

fn electric(p: ElectricProbe, kind: FieldProbeKind) -> FieldProbeDto {
    FieldProbeDto {
        x: p.point.x,
        y: p.point.y,
        kind,
        region: p.region.0,
        region_name: None,
        material: None,
        potential: p.phi_v,
        potential_im: None,
        field_x: p.e_v_per_m[0],
        field_y: p.e_v_per_m[1],
        field_x_im: None,
        field_y_im: None,
        field_abs: p.e_abs_v_per_m,
    }
}

fn session(solution: Solution) -> FieldProbeSession {
    FieldProbeSession {
        solution,
        names: HashMap::new(),
    }
}

/// Fails with the stable "cancelled by the caller" text once `control` is cancelled.
fn check(control: &FieldControl) -> Result<(), String> {
    if control.state.is_cancelled() {
        Err(fem_error(jouleon_core::Error::Cancelled))
    } else {
        Ok(())
    }
}

/// Probe session of an eddy-current template: the field of
/// `crate::api::field2d_eddy_field_map_controlled` with the same `template`, `f` (Hz),
/// `current_peak` (A, peak) and `refinement` (`EddyCurrentModel::mesh` and `solve_full`).
/// Cancellable through `control`. Async on the Dart side.
pub fn field2d_probe_eddy_template(
    template: EddyTemplateDto,
    f: f64,
    current_peak: f64,
    refinement: u32,
    control: &FieldControl,
) -> Result<FieldProbeSession, String> {
    if !current_peak.is_finite() {
        return Err(format!("current must be finite, got {current_peak} A"));
    }
    let model = crate::field::eddy_model(&template)?;
    check(control)?;
    let mesh = model.mesh(f, refinement).map_err(fem_error)?;
    check(control)?;
    let s = model.solve_full(f, refinement).map_err(fem_error)?;
    check(control)?;
    Ok(session(Solution::Eddy {
        mesh,
        solution: Box::new(s),
        current_peak,
    }))
}

/// Probe session of an electrostatic template: the field of
/// `crate::api::field2d_electrostatic_controlled` with the conductor at `voltage` (V) on level
/// `refinement`. Coax: solved once (the template's mesh refined as
/// `CapacitanceModel::field_map`); microstrip: solved per probe call (`MicrostripModel::probe`,
/// half model x ≥ 0). Async on the Dart side.
pub fn field2d_probe_electrostatic_template(
    template: ElectrostaticTemplateDto,
    voltage: f64,
    refinement: u32,
    control: &FieldControl,
) -> Result<FieldProbeSession, String> {
    if !voltage.is_finite() {
        return Err(format!("voltage must be finite, got {voltage} V"));
    }
    let need =
        |v: Option<f64>, name: &str| v.ok_or_else(|| format!("{:?} needs {name}", template.kind));
    check(control)?;
    match template.kind {
        ElectrostaticTemplateKind::Coax => {
            let model = templates::coax_capacitance(
                need(template.r_inner, "r_inner in m")?,
                need(template.r_outer, "r_outer in m")?,
                template.eps_r,
                template.fineness,
            )
            .map_err(fem_error)?;
            let mesh = mesh_geometry(&model.geometry, &model.mesh_options).map_err(fem_error)?;
            let mesh = templates::refine_uniform_on_circles(&mesh, &model.circles, refinement)
                .map_err(fem_error)?;
            check(control)?;
            let problem = OwnedElectrostatic {
                mesh,
                eps_r: model.eps_r.clone(),
                conductors: model.conductors.clone(),
                ground: model.ground.clone(),
            };
            let phi = potential(&problem.problem(), &[voltage]).map_err(fem_error)?;
            check(control)?;
            Ok(session(Solution::Electrostatic {
                problem,
                phi,
                axisymmetric: false,
            }))
        }
        ElectrostaticTemplateKind::Microstrip => {
            let model = templates::microstrip(
                need(template.width, "width in m")?,
                need(template.height, "height in m")?,
                0.0,
                template.eps_r,
                template.fineness,
            )
            .map_err(fem_error)?;
            Ok(session(Solution::Microstrip {
                model: Box::new(model),
                refinement,
                voltage,
            }))
        }
    }
}

/// Region names (shape) and materials of a free-geometry model.
fn custom_names(b: &BuiltModel) -> HashMap<u32, (Option<String>, Option<String>)> {
    b.shape_regions()
        .iter()
        .filter_map(|(name, r)| {
            let material = b
                .model()
                .shapes
                .iter()
                .find(|s| &s.name == name)
                .and_then(|s| s.material.clone());
            r.map(|r| (r.0, (Some(name.clone()), material)))
        })
        .collect()
}

/// Probe session of a free-geometry model: the field of
/// `crate::api::field2d_custom_solve_controlled` with the same `model_json` and `solve`.
/// Supported: planar F2 (A_z for `current_peak` in every coil), planar L(I) (the non-linear
/// solution at the largest current of `bh_currents`, as its map), F3 (planar) and F4 (planar
/// and axisymmetric). Axisymmetric F2/L(I) and F6 have no probe in `jouleon-fem2d` and give an
/// error. Cancellable through `control`. Async on the Dart side.
pub fn field2d_probe_custom(
    model_json: String,
    solve: CustomSolveDto,
    control: &FieldControl,
) -> Result<FieldProbeSession, String> {
    let b = custom_built(&model_json)?;
    let axisymmetric = matches!(b.kind(), ModelKind::Axisymmetric);
    check(control)?;
    let unsupported = |what: &str| Err(format!("the field probe does not support {what}"));
    let solution = match solve.kind {
        CustomSolveKind::Magnetostatic if axisymmetric => {
            return unsupported("axisymmetric magnetostatics")
        }
        CustomSolveKind::InductanceCurve if axisymmetric => {
            return unsupported("the axisymmetric L(I) solve")
        }
        CustomSolveKind::Thermal => return unsupported("heat conduction"),
        CustomSolveKind::Magnetostatic => {
            let p = b.magnetostatic_problem().map_err(fem_error)?;
            let a = vector_potential(&p, &vec![solve.current_peak; p.coils.len()])
                .map_err(fem_error)?;
            Solution::Magnetostatic {
                mesh: b.mesh().clone(),
                a,
            }
        }
        CustomSolveKind::InductanceCurve => {
            let last = *solve
                .bh_currents
                .last()
                .ok_or("the L(I) solve needs at least one current")?;
            let p = b.nonlinear_magnetostatic_problem().map_err(fem_error)?;
            let n = b.coil_names().len();
            let s = solve_nonlinear(&p, &vec![last; n], &NewtonOptions::default())
                .map_err(fem_error)?;
            Solution::Magnetostatic {
                mesh: b.mesh().clone(),
                a: s.a_wb_per_m,
            }
        }
        CustomSolveKind::EddyCurrent => {
            let coil = match &solve.coil {
                Some(c) => c.clone(),
                None => b
                    .coil_names()
                    .first()
                    .cloned()
                    .ok_or("the model has no conductors")?,
            };
            let f = solve.f_hz.ok_or("an eddy-current solve needs f in Hz")?;
            let p = b.eddy_problem(&coil, f).map_err(fem_error)?;
            let s = solve_eddy_current_observed(&p, &mut |pr| control.state.observe(pr))
                .map_err(fem_error)?;
            Solution::Eddy {
                mesh: b.mesh().clone(),
                solution: Box::new(s),
                current_peak: solve.current_peak,
            }
        }
        CustomSolveKind::Electrostatic => {
            let p = if axisymmetric {
                b.axisymmetric_electrostatic_problem()
            } else {
                b.electrostatic_problem()
            }
            .map_err(fem_error)?;
            let phi = if axisymmetric {
                axisymmetric_potential(&p, b.electrode_voltages())
            } else {
                potential(&p, b.electrode_voltages())
            }
            .map_err(fem_error)?;
            Solution::Electrostatic {
                problem: OwnedElectrostatic::of(&p),
                phi,
                axisymmetric,
            }
        }
    };
    check(control)?;
    Ok(FieldProbeSession {
        solution,
        names: custom_names(&b),
    })
}

/// Region names of an imported Gmsh mesh.
fn gmsh_names(
    imp: &jouleon_fem2d::gmsh::GmshImport,
) -> HashMap<u32, (Option<String>, Option<String>)> {
    imp.regions
        .iter()
        .map(|r| (r.id.0, (Some(region_name(r)), None)))
        .collect()
}

/// Probe session of the F4 solve of an imported Gmsh mesh: the field of
/// `crate::api::field2d_gmsh_electrostatic_controlled` with the same `text`, `scale` (m per
/// file unit) and `regions`. Async on the Dart side.
pub fn field2d_probe_gmsh_electrostatic(
    text: String,
    scale: f64,
    regions: Vec<GmshRegionSetupDto>,
    control: &FieldControl,
) -> Result<FieldProbeSession, String> {
    let imp = gmsh_import(&text, scale)?;
    let es = gmsh_electrostatic_setup(&imp, &regions)?;
    check(control)?;
    let problem = OwnedElectrostatic {
        mesh: imp.mesh.clone(),
        eps_r: es.eps_r,
        conductors: es.conductors,
        ground: es.ground,
    };
    let phi = potential(&problem.problem(), &es.voltages).map_err(fem_error)?;
    check(control)?;
    Ok(FieldProbeSession {
        solution: Solution::Electrostatic {
            problem,
            phi,
            axisymmetric: false,
        },
        names: gmsh_names(&imp),
    })
}

/// Probe session of the F2 solve of an imported Gmsh mesh: the field of
/// `crate::api::field2d_gmsh_solve_controlled` (kind Magnetostatic, planar) with the same
/// `text`, `scale`, `regions` and `current_peak` (A in every coil). Axisymmetric meshes and
/// F6 have no probe in `jouleon-fem2d` and give an error. Async on the Dart side.
pub fn field2d_probe_gmsh(
    text: String,
    scale: f64,
    axisymmetric: bool,
    kind: GmshSolveKind,
    regions: Vec<GmshMaterialDto>,
    current_peak: f64,
    control: &FieldControl,
) -> Result<FieldProbeSession, String> {
    match kind {
        GmshSolveKind::Thermal => {
            return Err("the field probe does not support heat conduction".into())
        }
        GmshSolveKind::Magnetostatic if axisymmetric => {
            return Err("the field probe does not support axisymmetric magnetostatics".into())
        }
        GmshSolveKind::Magnetostatic => {}
    }
    let imp = gmsh_import(&text, scale)?;
    let materials = gmsh_materials(&imp, &regions)?;
    let c = gmsh_coils(&materials)?;
    check(control)?;
    let p = MagnetostaticProblem {
        mesh: &imp.mesh,
        mu_r: &c.mu_r,
        coils: &c.coils,
        dirichlet: &c.dirichlet,
    };
    let a = vector_potential(&p, &vec![current_peak; c.coils.len()]).map_err(fem_error)?;
    check(control)?;
    Ok(FieldProbeSession {
        names: gmsh_names(&imp),
        solution: Solution::Magnetostatic { mesh: imp.mesh, a },
    })
}
