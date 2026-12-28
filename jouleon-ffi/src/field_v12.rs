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
use jouleon_fem2d::eddy::{eddy_field_map, eddy_vector_potential, solve_eddy_current_observed};
use jouleon_fem2d::electrostatics::{
    axisymmetric_capacitance_matrix, axisymmetric_potential, capacitance_matrix, potential,
    ElectrostaticProblem,
};
use jouleon_fem2d::field_map::{electrostatic_field_map, magnetostatic_field_map};
use jouleon_fem2d::magnetostatics::{inductance_matrix, vector_potential};
use jouleon_fem2d::templates::{self, BusbarOnPlate, ThermalModel, TransientModel};
use jouleon_fem2d::thermal::{
    thermal_field_maps, ElectroThermalOptions, ThermalCondition, ThermalSolution,
};
use jouleon_fem2d::transient::FieldCircuitDevice;
use jouleon_fem2d::{FieldMap, FieldMaps, FieldQuantity, MaterialId, NodalField};

use jouleon_fem2d::axisymmetric::{
    axisymmetric_field_maps, axisymmetric_flux_function, axisymmetric_inductance_matrix,
    AxisymmetricProblem,
};
use jouleon_fem2d::magnetostatics::{Coil, CoilPart, MagnetostaticProblem};
use jouleon_fem2d::nonlinear::{inductance_curve, inductance_curve_axisymmetric, NewtonOptions};
use jouleon_fem2d::thermal::{
    heat_flux_field_map, solve_thermal_axisymmetric_observed, solve_thermal_observed,
    ThermalBoundary, ThermalProblem,
};
use jouleon_fem2d::transient::drive as drive_device;
use jouleon_fem2d::{Mesh, ModelKind, RegionId};
use jouleon_io::field::solve_all;

use crate::api::{
    CustomCheckDto, CustomShapeRegionDto, CustomSolveDto, CustomSolveKind, CustomSolveResultDto,
    DxfImportDto, DxfShapeDto, FieldQuantityDto, FieldTransientRun, FieldTransientSummaryDto,
    GmshBoundaryDto, GmshBoundaryRole, GmshBoundarySetupDto, GmshMaterialDto, GmshPreviewDto,
    GmshRegionDto, GmshRegionRole, GmshRegionSetupDto, GmshSolveKind, InductanceCurveDto,
    NamedHeatFlowDto, SignalInfo, SignalKind, ThermalBoundaryHeatDto, ThermalBoundaryKindDto,
    ThermalResultDto, ThermalSourceDto, ThermalSourceKind, ThermalTemplateDto, ThermalTemplateKind,
    TransientDriveDto, TransientDriveKind, TransientLimitsDto, TransientTemplateDto,
    TransientTemplateKind,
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
    // The source setups (uniform q, F3 losses, electro-thermal fixed point) are fem2d helpers
    // of the template (`ThermalModel::solve_*_observed`); this only checks which inputs are set.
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
            let s = model
                .solve_uniform_observed(
                    &mesh,
                    need(source.q_w_per_m3, n, "q in W/m^3")?,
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
            let s = model
                .solve_losses_observed(
                    &mesh,
                    need(source.sigma, n, "sigma in S/m")?,
                    need(source.f_hz, n, "f in Hz")?,
                    need(source.current_rms, n, "I_rms in A")?,
                    &mut |p| state.observe(p),
                )
                .map_err(fem_error)?;
            (s.thermal, Some(s.r_ohm_per_m), None, None)
        }
        ThermalSourceKind::ElectroThermal => {
            let n = "the electro-thermal source";
            unused(n, &[("q_w_per_m3", set(source.q_w_per_m3))])?;
            let s = model
                .solve_electro_thermal_observed(
                    &mesh,
                    need(source.sigma, n, "sigma_20 in S/m")?,
                    need(source.alpha, n, "alpha in 1/K")?,
                    need(source.f_hz, n, "f in Hz")?,
                    need(source.current_rms, n, "I_rms in A")?,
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

/// Number of time steps of `drive`, checked against `limits`.
fn check_steps(drive: &TransientDriveDto, limits: TransientLimitsDto) -> Result<usize, String> {
    let steps = step_count(drive.t_stop, drive.h)?;
    if steps > limits.max_steps as usize {
        return Err(format!(
            "the run needs {steps} time steps, more than the limit of {} on this device; \
             raise h or lower t_stop (large F5 runs are desktop only)",
            limits.max_steps
        ));
    }
    Ok(steps)
}

fn check_triangles(triangles: usize, limits: TransientLimitsDto) -> Result<(), String> {
    if triangles > limits.max_triangles as usize {
        return Err(format!(
            "the model has {triangles} mesh triangles, more than the limit of {} on this \
             device; lower the fineness or the refinement (large F5 runs are desktop only)",
            limits.max_triangles
        ));
    }
    Ok(())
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
    let steps = check_steps(drive, limits)?;
    let model = transient_model(t)?;
    let mesh = model.mesh(refinement).map_err(fem_error)?;
    check_triangles(mesh.triangles.len(), limits)?;
    let problem = model.problem(&mesh);
    let mut observer = |p| state.observe(p);
    let dev = FieldCircuitDevice::with_observer(&problem, 0.0, &mut observer, steps)
        .map_err(fem_error)?;
    run_device(dev, drive, steps, &|r| format!("region {}", r.0))
}

/// Runs the field device `dev` (with its observer for `steps` steps) under the excitation
/// `drive`: prescribed currents ([`jouleon_fem2d::transient::drive`]) or the voltage step
/// through a series resistor (`Circuit::transient_coupled`), and copies the waveforms.
/// `ring_name` names the closed ring of a mesh region (axisymmetric models), whose current
/// becomes an extra signal `I(<name>)`.
fn run_device(
    mut dev: FieldCircuitDevice<'_>,
    drive: &TransientDriveDto,
    steps: usize,
    ring_name: &dyn Fn(jouleon_fem2d::RegionId) -> String,
) -> Result<FieldTransientRun, String> {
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
            let r = drive_device(&mut dev, h, &currents).map_err(fem_error)?;
            dev.finish().map_err(fem_error)?;
            r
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
    let mut signals = vec![
        signal("i(t)", "A", SignalKind::PortCurrent),
        signal("v(t)", "V", SignalKind::PortVoltage),
        signal("P(t)", "W", SignalKind::Power),
        signal("W_mag(t)", "J", SignalKind::Energy),
    ];
    let mut data = vec![i, v, rec.p_ohm_w, rec.w_mag_j];
    // Closed rings of an axisymmetric model: current along +φ in A.
    for (r, ir) in rec.ring_regions.iter().zip(rec.ring_currents_a) {
        signals.push(signal(
            &format!("I({})", ring_name(*r)),
            "A",
            SignalKind::ElementCurrent,
        ));
        data.push(ir);
    }
    Ok(FieldTransientRun {
        signals,
        data,
        times: rec.times_s,
        summary,
    })
}

// ---------------------------------------------------------------------------------------------
// Free geometry (custom models) and Gmsh meshes
// ---------------------------------------------------------------------------------------------

pub(crate) fn custom_built(json: &str) -> Result<BuiltModel, String> {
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

/// F4 on `mesh`: capacitance matrix, potential at `voltages` and its maps. `axisymmetric`:
/// the mesh is the r–z half plane and the matrix holds the whole-body C in F (otherwise C' in
/// F/m); the map of |E| = |∇φ| is the same in both cases.
fn electrostatic_maps(
    problem: &ElectrostaticProblem<'_>,
    voltages: &[f64],
    quantity: FieldQuantityDto,
    levels: u32,
    axisymmetric: bool,
    state: &FieldRunState,
) -> Result<(Vec<f64>, FieldMaps), String> {
    let q = quantity_for(
        quantity,
        [FieldQuantityDto::ElectricField, FieldQuantityDto::Potential],
        "electrostatics",
    )?;
    state.report_step(0, 2)?;
    let c = if axisymmetric {
        axisymmetric_capacitance_matrix(problem)
    } else {
        capacitance_matrix(problem)
    }
    .map_err(fem_error)?;
    state.report_step(1, 2)?;
    let phi = if axisymmetric {
        axisymmetric_potential(problem, voltages)
    } else {
        potential(problem, voltages)
    }
    .map_err(fem_error)?;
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
        axisymmetric: false,
        inductance_curves: Vec::new(),
        t_max_c: None,
        t_min_c: None,
        source_w: None,
        boundary_heat: Vec::new(),
        maps,
    }
}

/// Largest number of currents of an L(I) table (as the AI tool `field2d_extract_rl`).
const MAX_BH_CURRENTS: usize = 64;

/// F2 inductance matrix and maps of a planar or axisymmetric magnetostatic problem.
fn magnetostatic_maps(
    planar: Option<&MagnetostaticProblem<'_>>,
    axi: Option<&AxisymmetricProblem<'_>>,
    current: f64,
    quantity: FieldQuantityDto,
    levels: u32,
    state: &FieldRunState,
) -> Result<(Vec<f64>, FieldMaps), String> {
    state.report_step(0, 2)?;
    let out = match (planar, axi) {
        (Some(p), _) => {
            let q = quantity_for(
                quantity,
                [
                    FieldQuantityDto::FluxDensity,
                    FieldQuantityDto::VectorPotential,
                ],
                "planar magnetostatics",
            )?;
            let l = inductance_matrix(p).map_err(fem_error)?;
            state.report_step(1, 2)?;
            let a = vector_potential(p, &vec![current; p.coils.len()]).map_err(fem_error)?;
            let map = magnetostatic_field_map(p.mesh, &a, q, levels).map_err(fem_error)?;
            let nodal = NodalField::new(p.mesh, FieldQuantity::VectorPotential, a, levels)
                .map_err(fem_error)?;
            (
                l.l.into_iter().flatten().collect(),
                FieldMaps { map, nodal },
            )
        }
        (None, Some(p)) => {
            let q = quantity_for(
                quantity,
                [
                    FieldQuantityDto::FluxDensity,
                    FieldQuantityDto::MagneticFlux,
                ],
                "axisymmetric magnetostatics",
            )?;
            let l = axisymmetric_inductance_matrix(p).map_err(fem_error)?;
            state.report_step(1, 2)?;
            let psi =
                axisymmetric_flux_function(p, &vec![current; p.coils.len()]).map_err(fem_error)?;
            let maps = axisymmetric_field_maps(p.mesh, &psi, q, levels).map_err(fem_error)?;
            (l.l_h.into_iter().flatten().collect(), maps)
        }
        (None, None) => return Err("no magnetostatic problem".into()),
    };
    state.report_step(2, 2)?;
    Ok(out)
}

/// F6 on `mesh` (planar or axisymmetric) with the map `quantity` and the heat flow per named
/// boundary.
#[allow(clippy::too_many_arguments)]
fn thermal_result(
    problem: &ThermalProblem<'_>,
    names: &[String],
    axisymmetric: bool,
    quantity: FieldQuantityDto,
    levels: u32,
    max_triangles: usize,
    iso_lines: usize,
    state: &FieldRunState,
) -> Result<CustomSolveResultDto, String> {
    let q = quantity_for(
        quantity,
        [
            FieldQuantityDto::Temperature,
            FieldQuantityDto::HeatFluxDensity,
        ],
        "heat conduction",
    )?;
    let mut observer = |pr| state.observe(pr);
    let s = if axisymmetric {
        solve_thermal_axisymmetric_observed(problem, &mut observer)
    } else {
        solve_thermal_observed(problem, &mut observer)
    }
    .map_err(fem_error)?;
    let mesh = problem.mesh;
    let mut maps = thermal_field_maps(mesh, &s, levels).map_err(fem_error)?;
    if q == FieldQuantity::HeatFluxDensity {
        maps.map = heat_flux_field_map(mesh, problem.lambda, &s, levels).map_err(fem_error)?;
    }
    Ok(CustomSolveResultDto {
        axisymmetric,
        t_max_c: Some(s.t_max_c),
        t_min_c: Some(s.t_min_c),
        source_w: Some(s.source_w_per_m),
        boundary_heat: names
            .iter()
            .zip(&s.boundary_heat_w_per_m)
            .map(|(n, &h)| NamedHeatFlowDto {
                name: n.clone(),
                heat_w: h,
            })
            .collect(),
        ..empty_result(field_maps(
            maps,
            mesh.triangles.len(),
            max_triangles,
            iso_lines,
        )?)
    })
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
    let axisymmetric = matches!(b.kind(), ModelKind::Axisymmetric);
    if solve.kind != CustomSolveKind::InductanceCurve && !solve.bh_currents.is_empty() {
        return Err("only the L(I) solve uses bh_currents; leave it empty".into());
    }
    match solve.kind {
        CustomSolveKind::Magnetostatic => {
            let (l, maps) = if axisymmetric {
                let p = b.axisymmetric_problem().map_err(fem_error)?;
                magnetostatic_maps(
                    None,
                    Some(&p),
                    solve.current_peak,
                    solve.quantity,
                    levels,
                    state,
                )?
            } else {
                let p = b.magnetostatic_problem().map_err(fem_error)?;
                magnetostatic_maps(
                    Some(&p),
                    None,
                    solve.current_peak,
                    solve.quantity,
                    levels,
                    state,
                )?
            };
            let maps = field_maps(maps, solved, max_triangles, iso_lines)?;
            Ok(CustomSolveResultDto {
                coil_names: b.coil_names().to_vec(),
                l_h_per_m: l,
                axisymmetric,
                ..empty_result(maps)
            })
        }
        CustomSolveKind::InductanceCurve => {
            let currents = &solve.bh_currents;
            if currents.is_empty() || currents.len() > MAX_BH_CURRENTS {
                return Err(format!(
                    "the L(I) table needs 1 to {MAX_BH_CURRENTS} currents, got {}",
                    currents.len()
                ));
            }
            if let Some(i) = currents.iter().find(|i| !i.is_finite()) {
                return Err(format!("the L(I) currents must be finite, got {i} A"));
            }
            if solve.quantity != FieldQuantityDto::FluxDensity {
                return Err("the L(I) solve has only the FluxDensity map".into());
            }
            let opts = NewtonOptions::default();
            let names = b.coil_names().to_vec();
            let n = names.len();
            let last = *currents.last().unwrap_or(&0.0);
            let coils: Vec<usize> = (0..n).collect();
            // The curves are n of n + 1 steps, the field map is the last one.
            let mut observer =
                |p: jouleon_io::field::SweepProgress| state.observe_count(p.done, n + 1);
            let cancelled = || fem_error(jouleon_core::Error::Cancelled);
            let curves: Vec<_>;
            let (map_solution, maps);
            if axisymmetric {
                let p = b.axisymmetric_nonlinear_problem().map_err(fem_error)?;
                curves = solve_all(
                    &coils,
                    |&k, _| inductance_curve_axisymmetric(&p, k, currents, &opts),
                    &mut observer,
                )
                .ok_or_else(cancelled)?
                .into_iter()
                .collect::<Result<_, _>>()
                .map_err(fem_error)?;
                map_solution = jouleon_fem2d::nonlinear::solve_nonlinear_axisymmetric(
                    &p,
                    &vec![last; n],
                    &opts,
                )
                .map_err(fem_error)?;
                maps = axisymmetric_field_maps(
                    mesh,
                    &map_solution.a_wb_per_m,
                    FieldQuantity::FluxDensity,
                    levels,
                )
                .map_err(fem_error)?;
            } else {
                let p = b.nonlinear_magnetostatic_problem().map_err(fem_error)?;
                curves = solve_all(
                    &coils,
                    |&k, _| inductance_curve(&p, k, currents, &opts),
                    &mut observer,
                )
                .ok_or_else(cancelled)?
                .into_iter()
                .collect::<Result<_, _>>()
                .map_err(fem_error)?;
                map_solution = jouleon_fem2d::nonlinear::solve_nonlinear(&p, &vec![last; n], &opts)
                    .map_err(fem_error)?;
                let map = magnetostatic_field_map(
                    mesh,
                    &map_solution.a_wb_per_m,
                    FieldQuantity::FluxDensity,
                    levels,
                )
                .map_err(fem_error)?;
                let nodal = NodalField::new(
                    mesh,
                    FieldQuantity::VectorPotential,
                    map_solution.a_wb_per_m.clone(),
                    levels,
                )
                .map_err(fem_error)?;
                maps = FieldMaps { map, nodal };
            }
            state.report_step(n + 1, n + 1)?;
            Ok(CustomSolveResultDto {
                coil_names: names.clone(),
                axisymmetric,
                inductance_curves: names
                    .into_iter()
                    .zip(curves)
                    .map(|(coil, c)| InductanceCurveDto {
                        coil,
                        current_a: c.points.iter().map(|p| p.current_a).collect(),
                        flux_linkage_wb_per_m: c
                            .points
                            .iter()
                            .map(|p| p.flux_linkage_wb_per_m)
                            .collect(),
                        l_apparent_h_per_m: c.points.iter().map(|p| p.l_apparent_h_per_m).collect(),
                        l_differential_h_per_m: c
                            .points
                            .iter()
                            .map(|p| p.l_differential_h_per_m)
                            .collect(),
                        newton_iterations: count(c.newton_iterations),
                    })
                    .collect(),
                ..empty_result(field_maps(maps, solved, max_triangles, iso_lines)?)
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
        CustomSolveKind::Thermal => {
            let th = if axisymmetric {
                b.thermal_axisymmetric()
            } else {
                b.thermal()
            }
            .map_err(fem_error)?;
            thermal_result(
                &th.problem(mesh, None),
                &th.boundary_names,
                axisymmetric,
                solve.quantity,
                levels,
                max_triangles,
                iso_lines,
                state,
            )
        }
        CustomSolveKind::Electrostatic => {
            let p = if axisymmetric {
                b.axisymmetric_electrostatic_problem()
            } else {
                b.electrostatic_problem()
            }
            .map_err(fem_error)?;
            let (c, maps) = electrostatic_maps(
                &p,
                b.electrode_voltages(),
                solve.quantity,
                levels,
                axisymmetric,
                state,
            )?;
            Ok(CustomSolveResultDto {
                electrode_names: electrode_names(b.model()),
                c_f_per_m: c,
                axisymmetric,
                ..empty_result(field_maps(maps, solved, max_triangles, iso_lines)?)
            })
        }
    }
}

/// [`crate::api::field2d_custom_transient_controlled`].
pub(crate) fn custom_transient(
    json: &str,
    coil: Option<String>,
    r_dc: f64,
    drive: &TransientDriveDto,
    limits: TransientLimitsDto,
    state: &FieldRunState,
) -> Result<FieldTransientRun, String> {
    let steps = check_steps(drive, limits)?;
    let b = custom_built(json)?;
    check_triangles(b.mesh().triangles.len(), limits)?;
    let coil = match coil {
        Some(c) => c,
        None => b
            .coil_names()
            .first()
            .cloned()
            .ok_or("the model has no conductors (F5 needs a coil)")?,
    };
    let windings = [(coil, r_dc)];
    let mut observer = |p| state.observe(p);
    let dev = if matches!(b.kind(), ModelKind::Axisymmetric) {
        let tr = b.transient_axisymmetric(&windings).map_err(fem_error)?;
        // The device borrows the problem only while it is built (it copies the matrices).
        FieldCircuitDevice::new_axisymmetric(&tr.problem(b.mesh()), &tr.bh, 0.0)
    } else {
        let tr = b.transient(&windings).map_err(fem_error)?;
        FieldCircuitDevice::new_nonlinear(&tr.problem(b.mesh()), &tr.bh, 0.0)
    }
    .map_err(fem_error)?
    .observe(&mut observer, steps);
    let ring_name = |r: jouleon_fem2d::RegionId| {
        b.shape_regions()
            .iter()
            .find(|(_, id)| *id == Some(r))
            .map_or_else(|| format!("region {}", r.0), |(n, _)| n.clone())
    };
    run_device(dev, drive, steps, &ring_name)
}

/// DXF import: [`crate::api::field2d_dxf_import`].
pub(crate) fn dxf_import(text: &str, scale: f64) -> Result<DxfImportDto, String> {
    let opts = jouleon_fem2d::dxf::DxfOptions {
        scale,
        ..Default::default()
    };
    let imp = jouleon_fem2d::dxf::parse_dxf(text, &opts).map_err(fem_error)?;
    Ok(DxfImportDto {
        shapes: imp
            .shapes
            .into_iter()
            .map(|s| {
                Ok(DxfShapeDto {
                    layer: s.layer,
                    geometry_json: serde_json::to_string(&s.geometry)
                        .map_err(|e| format!("shape JSON: {e}"))?,
                })
            })
            .collect::<Result<Vec<_>, String>>()?,
        insunits: imp.insunits,
        suggested_scale: imp.suggested_scale,
        open_chains: count(imp.open_chains),
        skipped: imp
            .skipped_entities
            .into_iter()
            .map(|(t, n)| format!("{t}: {n}"))
            .collect(),
    })
}

pub(crate) fn gmsh_import(
    text: &str,
    scale: f64,
) -> Result<jouleon_fem2d::gmsh::GmshImport, String> {
    jouleon_fem2d::gmsh::parse_msh(text, scale).map_err(fem_error)
}

pub(crate) fn region_name(r: &jouleon_fem2d::gmsh::GmshRegion) -> String {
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

/// The F4 setup of an imported mesh: ε_r per dielectric region (the importer uses the region
/// id as the material tag), the electrodes with their voltages (V) and names, the ground.
pub(crate) struct GmshElectrostatic {
    pub eps_r: Vec<(MaterialId, f64)>,
    pub conductors: Vec<Vec<RegionId>>,
    pub voltages: Vec<f64>,
    pub names: Vec<String>,
    pub ground: Vec<RegionId>,
}

/// The F4 roles of `setup` on the regions of `imp` (each region needs one).
pub(crate) fn gmsh_electrostatic_setup(
    imp: &jouleon_fem2d::gmsh::GmshImport,
    setup: &[GmshRegionSetupDto],
) -> Result<GmshElectrostatic, String> {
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
    Ok(GmshElectrostatic {
        eps_r,
        conductors,
        voltages,
        names,
        ground,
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
    let es = gmsh_electrostatic_setup(&imp, setup)?;
    let problem = ElectrostaticProblem {
        mesh: &imp.mesh,
        eps_r: &es.eps_r,
        conductors: &es.conductors,
        ground: &es.ground,
    };
    let (c, maps) = electrostatic_maps(&problem, &es.voltages, quantity, 0, false, state)?;
    let solved = imp.mesh.triangles.len();
    Ok(CustomSolveResultDto {
        electrode_names: es.names,
        c_f_per_m: c,
        ..empty_result(field_maps(maps, solved, max_triangles, iso_lines)?)
    })
}

/// Inputs of [`gmsh_solve`] (the arguments of [`crate::api::field2d_gmsh_solve_controlled`]).
pub(crate) struct GmshSolve<'a> {
    pub text: &'a str,
    pub scale: f64,
    pub axisymmetric: bool,
    pub kind: GmshSolveKind,
    pub regions: &'a [GmshMaterialDto],
    pub boundaries: &'a [GmshBoundarySetupDto],
    pub current_peak: f64,
    pub quantity: FieldQuantityDto,
}

/// The material entry of every region of `imp` (each needs exactly one).
pub(crate) fn gmsh_materials<'a>(
    imp: &jouleon_fem2d::gmsh::GmshImport,
    setup: &'a [GmshMaterialDto],
) -> Result<Vec<(RegionId, &'a GmshMaterialDto)>, String> {
    if let Some(s) = setup
        .iter()
        .find(|s| !imp.regions.iter().any(|r| r.id.0 == s.id))
    {
        return Err(format!("the mesh has no region {}", s.id));
    }
    imp.regions
        .iter()
        .map(|r| {
            setup
                .iter()
                .find(|s| s.id == r.id.0)
                .map(|s| (r.id, s))
                .ok_or_else(|| format!("region '{}' has no material", region_name(r)))
        })
        .collect()
}

/// The F2 setup of an imported mesh: μ_r per region, the coils (regions with the same coil
/// name in one coil, in first-seen order) and A = 0 on the outer boundary of every region.
pub(crate) struct GmshCoils {
    pub mu_r: Vec<(MaterialId, f64)>,
    pub names: Vec<String>,
    pub coils: Vec<Coil>,
    pub dirichlet: Vec<RegionId>,
}

/// [`GmshCoils`] of the region materials of [`gmsh_materials`].
pub(crate) fn gmsh_coils(materials: &[(RegionId, &GmshMaterialDto)]) -> Result<GmshCoils, String> {
    let mu_r: Vec<(MaterialId, f64)> = materials
        .iter()
        .map(|(r, m)| (MaterialId(r.0), m.mu_r))
        .collect();
    let mut names: Vec<String> = Vec::new();
    let mut coils: Vec<Coil> = Vec::new();
    for (r, m) in materials {
        let Some(name) = &m.coil else { continue };
        let part = CoilPart {
            regions: vec![*r],
            turns: m.turns,
            positive: m.positive,
        };
        match names.iter().position(|n| n == name) {
            Some(k) => coils[k].parts.push(part),
            None => {
                names.push(name.clone());
                coils.push(Coil { parts: vec![part] });
            }
        }
    }
    if coils.is_empty() {
        return Err("F2 needs at least one region with a coil".into());
    }
    // A = 0 on the whole outer boundary of the mesh (axisymmetric: the axis is A = 0 in
    // addition).
    let dirichlet: Vec<RegionId> = materials.iter().map(|(r, _)| *r).collect();
    Ok(GmshCoils {
        mu_r,
        names,
        coils,
        dirichlet,
    })
}

/// [`crate::api::field2d_gmsh_solve_controlled`]. The importer uses the region id as the
/// material tag of its triangles, so every per-material table is keyed by the region id.
pub(crate) fn gmsh_solve(
    g: &GmshSolve<'_>,
    max_triangles: usize,
    iso_lines: usize,
    state: &FieldRunState,
) -> Result<CustomSolveResultDto, String> {
    let mut imp = gmsh_import(g.text, g.scale)?;
    if g.axisymmetric {
        imp.snap_to_axis().map_err(fem_error)?;
    }
    let materials = gmsh_materials(&imp, g.regions)?;
    let mesh: &Mesh = &imp.mesh;
    let solved = mesh.triangles.len();
    match g.kind {
        GmshSolveKind::Magnetostatic => {
            if !g.boundaries.is_empty() {
                return Err(
                    "a magnetostatic solve has A = 0 on the outer boundary; leave the boundary \
                     conditions empty"
                        .into(),
                );
            }
            let GmshCoils {
                mu_r,
                names,
                coils,
                dirichlet,
            } = gmsh_coils(&materials)?;
            let (l, maps) = if g.axisymmetric {
                let p = AxisymmetricProblem {
                    mesh,
                    mu_r: &mu_r,
                    coils: &coils,
                    dirichlet: &dirichlet,
                };
                magnetostatic_maps(None, Some(&p), g.current_peak, g.quantity, 0, state)?
            } else {
                let p = MagnetostaticProblem {
                    mesh,
                    mu_r: &mu_r,
                    coils: &coils,
                    dirichlet: &dirichlet,
                };
                magnetostatic_maps(Some(&p), None, g.current_peak, g.quantity, 0, state)?
            };
            Ok(CustomSolveResultDto {
                coil_names: names,
                l_h_per_m: l,
                axisymmetric: g.axisymmetric,
                ..empty_result(field_maps(maps, solved, max_triangles, iso_lines)?)
            })
        }
        GmshSolveKind::Thermal => {
            let lambda: Vec<(MaterialId, f64)> = materials
                .iter()
                .map(|(r, m)| (MaterialId(r.0), m.lambda))
                .collect();
            let q: Vec<(MaterialId, f64)> = materials
                .iter()
                .filter(|(_, m)| m.q_w_per_m3 != 0.0)
                .map(|(r, m)| (MaterialId(r.0), m.q_w_per_m3))
                .collect();
            let mut boundaries = Vec::new();
            let mut names = Vec::new();
            for s in g.boundaries {
                let b = imp
                    .boundaries
                    .iter()
                    .find(|b| b.tag == s.tag)
                    .ok_or_else(|| format!("the mesh has no boundary group {}", s.tag))?;
                let condition = match s.role {
                    GmshBoundaryRole::Adiabatic => continue,
                    GmshBoundaryRole::FixedTemperature => {
                        ThermalCondition::FixedTemperature { t_c: s.t_c }
                    }
                    GmshBoundaryRole::Convection => ThermalCondition::Convection {
                        h: s.h,
                        t_amb_c: s.t_c,
                    },
                };
                boundaries.push(ThermalBoundary {
                    selection: b.thermal_selection(),
                    condition,
                });
                names.push(
                    b.name
                        .clone()
                        .unwrap_or_else(|| format!("boundary {}", b.tag)),
                );
            }
            let problem = ThermalProblem {
                mesh,
                lambda: &lambda,
                q: &q,
                q_triangle: None,
                boundaries: &boundaries,
            };
            thermal_result(
                &problem,
                &names,
                g.axisymmetric,
                g.quantity,
                0,
                max_triangles,
                iso_lines,
                state,
            )
        }
    }
}
