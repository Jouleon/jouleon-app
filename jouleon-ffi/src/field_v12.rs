//! Mapping of the V12-APP-01 field calls of [`crate::api`]: heat conduction (F6) templates,
//! transient (F5) templates, free-geometry models and Gmsh meshes.
//!
//! No physics: the DTOs become the inputs of `jouleon-fem2d` / `jouleon-core` (templates,
//! problem structs that reference the template's own mesh, materials and boundaries), the
//! solvers compute every value, and their results are copied into DTOs. The only arithmetic
//! is bookkeeping: the number of time steps of the fixed grid (as `jouleon-core` rounds it),
//! the sample times k·h at which the prescribed current is evaluated by
//! `jouleon_core::circuit::Waveform::value`, and triangle counts.

use jouleon_core::circuit::{
    Circuit, CoupledDevice, InitialCondition, IntegrationMethod, NodeId, TransientOptions, Waveform,
};
use jouleon_fem2d::custom::{BuiltModel, CustomModel};
use jouleon_fem2d::eddy::{
    eddy_field_map, eddy_vector_potential, solve_eddy_current_observed, DirichletBoundary,
    EddyConductor, EddyCurrentProblem,
};
use jouleon_fem2d::electrostatics::{capacitance_matrix, potential, ElectrostaticProblem};
use jouleon_fem2d::field_map::{electrostatic_field_map, magnetostatic_field_map};
use jouleon_fem2d::magnetostatics::{inductance_matrix, vector_potential};
use jouleon_fem2d::templates::thermal::CONDUCTOR;
use jouleon_fem2d::templates::{self, BusbarOnPlate, ThermalModel, TransientModel};
use jouleon_fem2d::thermal::{
    eddy_heat_source, solve_electro_thermal_observed, solve_thermal_observed, thermal_field_maps,
    ConductorMaterial, ElectroThermalOptions, ElectroThermalProblem, ThermalCondition,
    ThermalProblem, ThermalSolution,
};
use jouleon_fem2d::transient::{run_current_driven_observed, FieldCircuitDevice};
use jouleon_fem2d::{FieldMap, FieldMaps, FieldQuantity, MaterialId, NodalField, RegionId};

use crate::api::{
    CustomCheckDto, CustomShapeRegionDto, CustomSolveDto, CustomSolveKind, CustomSolveResultDto,
    FieldQuantityDto, FieldTransientRun, FieldTransientSummaryDto, GmshBoundaryDto, GmshPreviewDto,
    GmshRegionDto, GmshRegionRole, GmshRegionSetupDto, SignalInfo, SignalKind,
    ThermalBoundaryHeatDto, ThermalBoundaryKindDto, ThermalResultDto, ThermalSourceDto,
    ThermalSourceKind, ThermalTemplateDto, ThermalTemplateKind, TransientDriveDto,
    TransientDriveKind, TransientLimitsDto, TransientTemplateDto, TransientTemplateKind,
};
use crate::field::{fem_error, field_maps, quantity_from_fem, quantity_to_fem};
use crate::run::FieldRunState;

fn need<T: Copy>(v: Option<T>, what: &str, name: &str) -> Result<T, String> {
    v.ok_or_else(|| format!("{what} needs {name}"))
}

/// Errors if a value that `what` does not use is set.
fn unused(what: &str, fields: &[(&str, bool)]) -> Result<(), String> {
    match fields.iter().find(|(_, set)| *set) {
        Some((name, _)) => Err(format!("{what} does not use {name}; leave it empty")),
        None => Ok(()),
    }
}

fn count(n: usize) -> u32 {
    u32::try_from(n).unwrap_or(u32::MAX)
}

// ---------------------------------------------------------------------------------------------
// Heat conduction (F6)
// ---------------------------------------------------------------------------------------------

/// Largest refinement level of the thermal templates
/// (`jouleon_fem2d::templates::thermal::MAX_THERMAL_REFINEMENT`).
fn thermal_model(t: &ThermalTemplateDto) -> Result<ThermalModel, String> {
    let set = |o: Option<f64>| o.is_some();
    match t.kind {
        ThermalTemplateKind::InsulatedRoundWire => {
            let n = "insulated round wire";
            unused(
                n,
                &[
                    ("width", set(t.width)),
                    ("thickness", set(t.thickness)),
                    ("insulation_thickness", set(t.insulation_thickness)),
                    ("plate_width", set(t.plate_width)),
                    ("plate_thickness", set(t.plate_thickness)),
                    ("lambda_bar", set(t.lambda_bar)),
                    ("lambda_plate", set(t.lambda_plate)),
                    ("t_sink_c", set(t.t_sink_c)),
                ],
            )?;
            templates::insulated_round_wire(
                need(t.r_wire, n, "r_wire in m")?,
                need(t.r_insulation, n, "r_insulation in m")?,
                need(t.lambda_wire, n, "lambda_wire in W/(m·K)")?,
                t.lambda_insulation,
                t.h,
                t.t_amb_c,
                t.fineness,
            )
            .map_err(fem_error)
        }
        ThermalTemplateKind::BusbarOnPlate => {
            let n = "busbar on plate";
            unused(
                n,
                &[
                    ("r_wire", set(t.r_wire)),
                    ("r_insulation", set(t.r_insulation)),
                    ("lambda_wire", set(t.lambda_wire)),
                ],
            )?;
            templates::busbar_on_plate(
                &BusbarOnPlate {
                    width: need(t.width, n, "width in m")?,
                    thickness: need(t.thickness, n, "thickness in m")?,
                    insulation_thickness: need(
                        t.insulation_thickness,
                        n,
                        "insulation_thickness in m",
                    )?,
                    plate_width: need(t.plate_width, n, "plate_width in m")?,
                    plate_thickness: need(t.plate_thickness, n, "plate_thickness in m")?,
                    lambda_bar: need(t.lambda_bar, n, "lambda_bar in W/(m·K)")?,
                    lambda_insulation: t.lambda_insulation,
                    lambda_plate: need(t.lambda_plate, n, "lambda_plate in W/(m·K)")?,
                    h: t.h,
                    t_amb_c: t.t_amb_c,
                    t_sink_c: need(t.t_sink_c, n, "t_sink_c in °C")?,
                },
                t.fineness,
            )
            .map_err(fem_error)
        }
    }
}

/// [`crate::api::field2d_thermal_controlled`].
pub(crate) fn thermal(
    t: &ThermalTemplateDto,
    source: &ThermalSourceDto,
    refinement: u32,
    max_triangles: usize,
    iso_lines: usize,
    state: &FieldRunState,
) -> Result<ThermalResultDto, String> {
    let model = thermal_model(t)?;
    let mesh = model.mesh(refinement).map_err(fem_error)?;
    let set = |o: Option<f64>| o.is_some();
    // The F3 problem of the losses: the thermal model's own mesh and conductor, μ_r = 1 and
    // A = 0 on the whole domain boundary, as `ThermalModel::solve_electro_thermal_dc` builds
    // it (at f > 0 the boundary acts as a closed return around the model).
    let mu_r: Vec<(MaterialId, f64)> = model.lambda.iter().map(|&(m, _)| (m, 1.0)).collect();
    let all: Vec<RegionId> = model.geometry.regions.iter().map(|r| r.id).collect();
    let dirichlet = DirichletBoundary::Regions(all);
    let conductors = [EddyConductor {
        regions: model.conductor_regions.clone(),
        positive: true,
    }];
    let (solution, r_ohm, sigma_used, iterations): (ThermalSolution, _, _, _) = match source.kind {
        ThermalSourceKind::Uniform => {
            let n = "a uniform heat source";
            unused(
                n,
                &[
                    ("current_rms", set(source.current_rms)),
                    ("f_hz", set(source.f_hz)),
                    ("sigma", set(source.sigma)),
                    ("alpha", set(source.alpha)),
                ],
            )?;
            let q = [(CONDUCTOR, need(source.q_w_per_m3, n, "q in W/m^3")?)];
            let s = solve_thermal_observed(
                &ThermalProblem {
                    mesh: &mesh,
                    lambda: &model.lambda,
                    q: &q,
                    q_triangle: None,
                    boundaries: &model.boundaries,
                },
                &mut |p| state.observe(p),
            )
            .map_err(fem_error)?;
            (s, None, None, None)
        }
        ThermalSourceKind::Losses => {
            let n = "the loss source";
            unused(
                n,
                &[
                    ("q_w_per_m3", set(source.q_w_per_m3)),
                    ("alpha", set(source.alpha)),
                ],
            )?;
            let sigma = [(CONDUCTOR, need(source.sigma, n, "sigma in S/m")?)];
            let eddy = EddyCurrentProblem {
                mesh: &mesh,
                mu_r: &mu_r,
                sigma: &sigma,
                conductors: &conductors,
                dirichlet: &dirichlet,
                frequency: need(source.f_hz, n, "f in Hz")?,
            };
            let e = solve_eddy_current_observed(&eddy, &mut |p| state.observe_part(p, 0, 2))
                .map_err(fem_error)?;
            let heat = eddy_heat_source(&eddy, &e, need(source.current_rms, n, "I_rms in A")?)
                .map_err(fem_error)?;
            let s = solve_thermal_observed(
                &ThermalProblem {
                    mesh: &mesh,
                    lambda: &model.lambda,
                    q: &[],
                    q_triangle: Some(&heat),
                    boundaries: &model.boundaries,
                },
                &mut |p| state.observe_part(p, 1, 2),
            )
            .map_err(fem_error)?;
            (s, Some(e.r_ohm_per_m), None, None)
        }
        ThermalSourceKind::ElectroThermal => {
            let n = "the electro-thermal source";
            unused(n, &[("q_w_per_m3", set(source.q_w_per_m3))])?;
            let materials = [ConductorMaterial {
                material: CONDUCTOR,
                sigma_20: need(source.sigma, n, "sigma_20 in S/m")?,
                alpha: need(source.alpha, n, "alpha in 1/K")?,
            }];
            let s = solve_electro_thermal_observed(
                &ElectroThermalProblem {
                    mesh: &mesh,
                    lambda: &model.lambda,
                    q: &[],
                    boundaries: &model.boundaries,
                    mu_r: &mu_r,
                    conductor_materials: &materials,
                    conductors: &conductors,
                    dirichlet: &dirichlet,
                    frequency: need(source.f_hz, n, "f in Hz")?,
                    current_rms: need(source.current_rms, n, "I_rms in A")?,
                },
                &ElectroThermalOptions::default(),
                &mut |p| state.observe(p),
            )
            .map_err(fem_error)?;
            (
                s.thermal,
                Some(s.r_ohm_per_m),
                s.sigma_s_per_m.first().copied(),
                Some(count(s.iterations)),
            )
        }
    };
    let conductor_t_c = model
        .conductor_regions
        .first()
        .and_then(|&r| solution.region_mean(r))
        .ok_or("the conductor has no triangles")?;
    let boundaries = model
        .boundaries
        .iter()
        .zip(&solution.boundary_heat_w_per_m)
        .map(|(b, &heat)| match b.condition {
            ThermalCondition::FixedTemperature { t_c } => ThermalBoundaryHeatDto {
                kind: ThermalBoundaryKindDto::FixedTemperature,
                t_c,
                h: None,
                heat_w_per_m: heat,
            },
            ThermalCondition::Convection { h, t_amb_c } => ThermalBoundaryHeatDto {
                kind: ThermalBoundaryKindDto::Convection,
                t_c: t_amb_c,
                h: Some(h),
                heat_w_per_m: heat,
            },
        })
        .collect();
    let maps = thermal_field_maps(&mesh, &solution, refinement).map_err(fem_error)?;
    let solved = maps.map.triangles.len();
    Ok(ThermalResultDto {
        t_max_c: solution.t_max_c,
        t_min_c: solution.t_min_c,
        conductor_t_c,
        source_w_per_m: solution.source_w_per_m,
        energy_balance_error_w_per_m: solution.energy_balance_error_w_per_m,
        boundaries,
        r_ohm_per_m: r_ohm,
        sigma_s_per_m: sigma_used,
        iterations,
        maps: field_maps(maps, solved, max_triangles, iso_lines)?,
    })
}

// ---------------------------------------------------------------------------------------------
// Transient magnetodynamics (F5)
// ---------------------------------------------------------------------------------------------

/// Largest refinement level of a transient run.
const MAX_TRANSIENT_REFINEMENT: u32 = 3;

fn transient_model(t: &TransientTemplateDto) -> Result<TransientModel, String> {
    let set = |o: Option<f64>| o.is_some();
    match t.kind {
        TransientTemplateKind::StrandedCoaxLoop => {
            let n = "stranded coax loop";
            unused(
                n,
                &[
                    ("radius", set(t.radius)),
                    ("r_return", set(t.r_return)),
                    ("sigma", set(t.sigma)),
                    ("mu_r", set(t.mu_r)),
                    ("f_mesh", set(t.f_mesh)),
                ],
            )?;
            templates::stranded_coax_loop(
                need(t.r_inner, n, "r_inner in m")?,
                need(t.r_outer_inner, n, "r_outer_inner in m")?,
                need(t.r_outer_outer, n, "r_outer_outer in m")?,
                need(t.turns, n, "turns")?,
                need(t.r_dc, n, "r_dc in Ω")?,
                t.length_z,
                t.fineness,
            )
            .map_err(fem_error)
        }
        TransientTemplateKind::SolidRoundWire => {
            let n = "solid round wire";
            unused(
                n,
                &[
                    ("r_inner", set(t.r_inner)),
                    ("r_outer_inner", set(t.r_outer_inner)),
                    ("r_outer_outer", set(t.r_outer_outer)),
                    ("turns", set(t.turns)),
                    ("r_dc", set(t.r_dc)),
                ],
            )?;
            templates::solid_round_wire(
                need(t.radius, n, "radius in m")?,
                need(t.r_return, n, "r_return in m")?,
                need(t.sigma, n, "sigma in S/m")?,
                need(t.mu_r, n, "mu_r")?,
                need(t.f_mesh, n, "f_mesh in Hz")?,
                t.length_z,
                t.fineness,
            )
            .map_err(fem_error)
        }
    }
}

/// Number of fixed steps to `t_stop`, rounded up as `jouleon_core::circuit::TransientOptions`
/// does (round-off tolerance 1e-12).
fn step_count(t_stop: f64, h: f64) -> Result<usize, String> {
    if !(t_stop > 0.0 && t_stop.is_finite()) {
        return Err(format!("t_stop must be finite and > 0 s, got {t_stop}"));
    }
    if !(h > 0.0 && h.is_finite()) {
        return Err(format!("h must be finite and > 0 s, got {h}"));
    }
    let n = ((t_stop / h) * (1.0 - 1e-12)).ceil().max(1.0);
    if n > u32::MAX as f64 {
        return Err(format!("t_stop / h = {n} steps is too many"));
    }
    Ok(n as usize)
}

/// [`crate::api::field2d_transient_controlled`].
pub(crate) fn transient(
    t: &TransientTemplateDto,
    drive: &TransientDriveDto,
    refinement: u32,
    limits: TransientLimitsDto,
    state: &FieldRunState,
) -> Result<FieldTransientRun, String> {
    if refinement > MAX_TRANSIENT_REFINEMENT {
        return Err(format!(
            "refinement must be 0 ... {MAX_TRANSIENT_REFINEMENT}, got {refinement}"
        ));
    }
    let steps = step_count(drive.t_stop, drive.h)?;
    if steps > limits.max_steps as usize {
        return Err(format!(
            "the run needs {steps} time steps, more than the limit of {} on this device; \
             raise h or lower t_stop (large F5 runs are desktop only)",
            limits.max_steps
        ));
    }
    let model = transient_model(t)?;
    let mesh = model.mesh(refinement).map_err(fem_error)?;
    if mesh.triangles.len() > limits.max_triangles as usize {
        return Err(format!(
            "the model has {} mesh triangles, more than the limit of {} on this device; \
             lower the fineness or the refinement (large F5 runs are desktop only)",
            mesh.triangles.len(),
            limits.max_triangles
        ));
    }
    let problem = model.problem(&mesh);
    let h = drive.h;
    let set = |o: Option<f64>| o.is_some();
    let rec = match drive.kind {
        TransientDriveKind::CurrentSine | TransientDriveKind::CurrentStep => {
            let wf = if drive.kind == TransientDriveKind::CurrentSine {
                unused(
                    "a current sine",
                    &[("r_series_ohm", set(drive.r_series_ohm))],
                )?;
                Waveform::Sine {
                    offset: 0.0,
                    amplitude: drive.amplitude,
                    f: need(drive.f_hz, "a current sine", "f in Hz")?,
                    phase: 0.0,
                }
            } else {
                unused(
                    "a current step",
                    &[
                        ("f_hz", set(drive.f_hz)),
                        ("r_series_ohm", set(drive.r_series_ohm)),
                    ],
                )?;
                Waveform::Dc {
                    value: drive.amplitude,
                }
            };
            wf.validate("drive").map_err(fem_error)?;
            let currents: Vec<Vec<f64>> =
                (1..=steps).map(|k| vec![wf.value(k as f64 * h)]).collect();
            run_current_driven_observed(&problem, h, &currents, 0.0, &mut |p| state.observe(p))
                .map_err(fem_error)?
        }
        TransientDriveKind::VoltageStep => {
            let n = "a voltage step";
            unused(n, &[("f_hz", set(drive.f_hz))])?;
            let r = need(drive.r_series_ohm, n, "R in Ω")?;
            if !(r > 0.0 && r.is_finite()) {
                return Err(format!("R must be finite and > 0 Ω, got {r}"));
            }
            let mut circuit = Circuit::new();
            let n_in = circuit.add_node("in");
            let n_dev = circuit.add_node("device");
            circuit.voltage_source(
                "V1",
                n_in,
                NodeId::GROUND,
                Waveform::Dc {
                    value: drive.amplitude,
                },
            );
            circuit.resistor("R1", n_in, n_dev, r);
            let opts = TransientOptions {
                t_stop: drive.t_stop,
                h,
                method: IntegrationMethod::Trapezoidal,
                initial: InitialCondition::Elements,
            };
            let mut observer = |p| state.observe(p);
            let mut dev = FieldCircuitDevice::with_observer(&problem, 0.0, &mut observer, steps)
                .map_err(fem_error)?;
            {
                let mut devs = [CoupledDevice {
                    name: "field".into(),
                    ports: vec![(n_dev, NodeId::GROUND)],
                    device: &mut dev,
                }];
                circuit
                    .transient_coupled(&opts, &mut devs)
                    .map_err(fem_error)?;
            }
            dev.finish().map_err(fem_error)?;
            dev.result()
        }
    };
    let i = rec.currents_a.first().cloned().unwrap_or_default();
    let v = rec.voltages_v.first().cloned().unwrap_or_default();
    let last = |s: &[f64]| s.last().copied().unwrap_or(0.0);
    let summary = FieldTransientSummaryDto {
        steps: count(rec.times_s.len().saturating_sub(1)),
        vertices: count(rec.vertices),
        triangles: count(rec.triangles),
        i_end_a: last(&i),
        v_end_v: last(&v),
        p_end_w: last(&rec.p_ohm_w),
        w_mag_end_j: last(&rec.w_mag_j),
        w_num_end_j: last(&rec.w_num_j),
    };
    let signal = |name: &str, unit: &str, kind| SignalInfo {
        name: name.into(),
        unit: unit.into(),
        kind,
    };
    Ok(FieldTransientRun {
        signals: vec![
            signal("i(t)", "A", SignalKind::PortCurrent),
            signal("v(t)", "V", SignalKind::PortVoltage),
            signal("P(t)", "W", SignalKind::Power),
            signal("W_mag(t)", "J", SignalKind::Energy),
        ],
        data: vec![i, v, rec.p_ohm_w, rec.w_mag_j],
        times: rec.times_s,
        summary,
    })
}

// ---------------------------------------------------------------------------------------------
// Free geometry (custom models) and Gmsh meshes
// ---------------------------------------------------------------------------------------------

fn custom_built(json: &str) -> Result<BuiltModel, String> {
    let model: CustomModel = serde_json::from_str(json).map_err(|e| format!("model JSON: {e}"))?;
    model.build().map_err(fem_error)
}

fn electrode_names(model: &CustomModel) -> Vec<String> {
    model
        .electrodes
        .iter()
        .filter(|e| !e.ground)
        .map(|e| e.name.clone())
        .collect()
}

/// [`crate::api::field2d_custom_check`].
pub(crate) fn custom_check(json: &str) -> Result<CustomCheckDto, String> {
    let b = custom_built(json)?;
    Ok(CustomCheckDto {
        vertices: count(b.mesh().vertices.len()),
        triangles: count(b.mesh().triangles.len()),
        shapes: b
            .shape_regions()
            .iter()
            .map(|(name, r)| CustomShapeRegionDto {
                shape: name.clone(),
                region: r.map(|r| r.0),
            })
            .collect(),
        coils: b.coil_names().to_vec(),
        electrodes: electrode_names(b.model()),
        planar: matches!(b.kind(), jouleon_fem2d::ModelKind::Planar { .. }),
    })
}

fn quantity_for(
    q: FieldQuantityDto,
    allowed: [FieldQuantityDto; 2],
    what: &str,
) -> Result<FieldQuantity, String> {
    if allowed.contains(&q) {
        Ok(quantity_to_fem(q))
    } else {
        Err(format!(
            "{what} has no field map of {:?} (use {:?} or {:?})",
            quantity_from_fem(quantity_to_fem(q)),
            allowed[0],
            allowed[1]
        ))
    }
}

/// F4 on `mesh`: capacitance matrix, potential at `voltages` and its maps.
fn electrostatic_maps(
    problem: &ElectrostaticProblem<'_>,
    voltages: &[f64],
    quantity: FieldQuantityDto,
    levels: u32,
    state: &FieldRunState,
) -> Result<(Vec<f64>, FieldMaps), String> {
    let q = quantity_for(
        quantity,
        [FieldQuantityDto::ElectricField, FieldQuantityDto::Potential],
        "electrostatics",
    )?;
    state.report_step(0, 2)?;
    let c = capacitance_matrix(problem).map_err(fem_error)?;
    state.report_step(1, 2)?;
    let phi = potential(problem, voltages).map_err(fem_error)?;
    let map = electrostatic_field_map(problem.mesh, &phi, q, levels).map_err(fem_error)?;
    let nodal =
        NodalField::new(problem.mesh, FieldQuantity::Potential, phi, levels).map_err(fem_error)?;
    state.report_step(2, 2)?;
    Ok((
        c.c.into_iter().flatten().collect(),
        FieldMaps { map, nodal },
    ))
}

fn empty_result(maps: crate::api::FieldMapsDto) -> CustomSolveResultDto {
    CustomSolveResultDto {
        coil_names: Vec::new(),
        l_h_per_m: Vec::new(),
        r_ohm_per_m: None,
        l_ac_h_per_m: None,
        electrode_names: Vec::new(),
        c_f_per_m: Vec::new(),
        maps,
    }
}

/// [`crate::api::field2d_custom_solve_controlled`].
pub(crate) fn custom_solve(
    json: &str,
    solve: &CustomSolveDto,
    max_triangles: usize,
    iso_lines: usize,
    state: &FieldRunState,
) -> Result<CustomSolveResultDto, String> {
    let b = custom_built(json)?;
    let mesh = b.mesh();
    let levels = b.model().mesh.refinements;
    let solved = mesh.triangles.len();
    match solve.kind {
        CustomSolveKind::Magnetostatic => {
            let q = quantity_for(
                solve.quantity,
                [
                    FieldQuantityDto::FluxDensity,
                    FieldQuantityDto::VectorPotential,
                ],
                "magnetostatics",
            )?;
            let p = b.magnetostatic_problem().map_err(fem_error)?;
            state.report_step(0, 2)?;
            let l = inductance_matrix(&p).map_err(fem_error)?;
            state.report_step(1, 2)?;
            let a = vector_potential(&p, &vec![solve.current_peak; b.coils().len()])
                .map_err(fem_error)?;
            let map = magnetostatic_field_map(mesh, &a, q, levels).map_err(fem_error)?;
            let nodal = NodalField::new(mesh, FieldQuantity::VectorPotential, a, levels)
                .map_err(fem_error)?;
            state.report_step(2, 2)?;
            let maps = field_maps(FieldMaps { map, nodal }, solved, max_triangles, iso_lines)?;
            Ok(CustomSolveResultDto {
                coil_names: b.coil_names().to_vec(),
                l_h_per_m: l.l.into_iter().flatten().collect(),
                ..empty_result(maps)
            })
        }
        CustomSolveKind::EddyCurrent => {
            let q = quantity_for(
                solve.quantity,
                [
                    FieldQuantityDto::CurrentDensity,
                    FieldQuantityDto::LossDensity,
                ],
                "eddy currents",
            )?;
            let coil = match &solve.coil {
                Some(c) => c.clone(),
                None => b
                    .coil_names()
                    .first()
                    .cloned()
                    .ok_or("the model has no conductors")?,
            };
            let f = need(solve.f_hz, "an eddy-current solve", "f in Hz")?;
            let p = b.eddy_problem(&coil, f).map_err(fem_error)?;
            let s =
                solve_eddy_current_observed(&p, &mut |pr| state.observe(pr)).map_err(fem_error)?;
            let map = eddy_field_map(&p, &s, q, solve.current_peak, levels).map_err(fem_error)?;
            let nodal =
                eddy_vector_potential(&p, &s, solve.current_peak, levels).map_err(fem_error)?;
            let maps = field_maps(FieldMaps { map, nodal }, solved, max_triangles, iso_lines)?;
            Ok(CustomSolveResultDto {
                coil_names: vec![coil],
                r_ohm_per_m: Some(s.r_ohm_per_m),
                l_ac_h_per_m: Some(s.l_h_per_m),
                ..empty_result(maps)
            })
        }
        CustomSolveKind::Electrostatic => {
            let p = b.electrostatic_problem().map_err(fem_error)?;
            let (c, maps) =
                electrostatic_maps(&p, b.electrode_voltages(), solve.quantity, levels, state)?;
            Ok(CustomSolveResultDto {
                electrode_names: electrode_names(b.model()),
                c_f_per_m: c,
                ..empty_result(field_maps(maps, solved, max_triangles, iso_lines)?)
            })
        }
    }
}

fn gmsh_import(text: &str, scale: f64) -> Result<jouleon_fem2d::gmsh::GmshImport, String> {
    jouleon_fem2d::gmsh::parse_msh(text, scale).map_err(fem_error)
}

fn region_name(r: &jouleon_fem2d::gmsh::GmshRegion) -> String {
    r.name
        .clone()
        .unwrap_or_else(|| format!("region {}", r.id.0))
}

/// [`crate::api::field2d_gmsh_preview`].
pub(crate) fn gmsh_preview(
    text: &str,
    scale: f64,
    max_triangles: usize,
) -> Result<GmshPreviewDto, String> {
    let imp = gmsh_import(text, scale)?;
    let mesh = &imp.mesh;
    // A display map whose value is the region id; only its (decimated) geometry is used.
    let ids: Vec<f64> = mesh.triangle_regions.iter().map(|r| r.0 as f64).collect();
    let display = FieldMap::new(mesh, FieldQuantity::Potential, ids, 0)
        .and_then(|m| m.decimate(max_triangles))
        .map_err(fem_error)?;
    Ok(GmshPreviewDto {
        version: match imp.version {
            jouleon_fem2d::gmsh::GmshVersion::V2_2 => "2.2".into(),
            jouleon_fem2d::gmsh::GmshVersion::V4_1 => "4.1".into(),
        },
        vertices: count(mesh.vertices.len()),
        triangles: count(mesh.triangles.len()),
        regions: imp
            .regions
            .iter()
            .map(|r| GmshRegionDto {
                id: r.id.0,
                name: r.name.clone(),
                triangles: count(mesh.triangle_regions.iter().filter(|&&t| t == r.id).count()),
            })
            .collect(),
        boundaries: imp
            .boundaries
            .iter()
            .map(|b| GmshBoundaryDto {
                tag: b.tag,
                name: b.name.clone(),
                edges: count(b.edges.len()),
            })
            .collect(),
        skipped_elements: count(imp.skipped_elements.iter().map(|&(_, n)| n).sum()),
        xs: display.nodes.iter().map(|p| p.x).collect(),
        ys: display.nodes.iter().map(|p| p.y).collect(),
        mesh_triangles: display.triangles.iter().flatten().copied().collect(),
        mesh_regions: display.region_of_triangle.iter().map(|r| r.0).collect(),
        outlines: crate::field::outlines(&display),
    })
}

/// [`crate::api::field2d_gmsh_electrostatic_controlled`].
pub(crate) fn gmsh_electrostatic(
    text: &str,
    scale: f64,
    setup: &[GmshRegionSetupDto],
    quantity: FieldQuantityDto,
    max_triangles: usize,
    iso_lines: usize,
    state: &FieldRunState,
) -> Result<CustomSolveResultDto, String> {
    let imp = gmsh_import(text, scale)?;
    let mut eps_r = Vec::new();
    let (mut conductors, mut voltages, mut names, mut ground) =
        (Vec::new(), Vec::new(), Vec::new(), Vec::new());
    for r in &imp.regions {
        let s = setup
            .iter()
            .find(|s| s.id == r.id.0)
            .ok_or_else(|| format!("region '{}' has no role", region_name(r)))?;
        match s.role {
            // The importer uses the region id as the material tag of its triangles.
            GmshRegionRole::Dielectric => eps_r.push((MaterialId(r.id.0), s.eps_r)),
            GmshRegionRole::Electrode => {
                conductors.push(vec![r.id]);
                voltages.push(s.voltage);
                names.push(region_name(r));
            }
            GmshRegionRole::Ground => ground.push(r.id),
        }
    }
    if let Some(s) = setup
        .iter()
        .find(|s| !imp.regions.iter().any(|r| r.id.0 == s.id))
    {
        return Err(format!("the mesh has no region {}", s.id));
    }
    if conductors.is_empty() {
        return Err("F4 needs at least one electrode that is not ground".into());
    }
    if ground.is_empty() {
        return Err("F4 needs at least one ground electrode".into());
    }
    let problem = ElectrostaticProblem {
        mesh: &imp.mesh,
        eps_r: &eps_r,
        conductors: &conductors,
        ground: &ground,
    };
    let (c, maps) = electrostatic_maps(&problem, &voltages, quantity, 0, state)?;
    let solved = imp.mesh.triangles.len();
    Ok(CustomSolveResultDto {
        electrode_names: names,
        c_f_per_m: c,
        ..empty_result(field_maps(maps, solved, max_triangles, iso_lines)?)
    })
}
