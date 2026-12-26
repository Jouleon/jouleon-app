//! Magnetics designer API (V20-APP-02): the `study.inductor.design` inputs of project format
//! version 8 as DTOs, the core library and the designer calls of `jouleon_io`
//! (`evaluate_magnetics_design`, `propose_magnetics_design`).
//!
//! This module is a `rust_input` of `flutter_rust_bridge` (see `app/flutter_rust_bridge.yaml`);
//! the generated Dart code lives in `app/lib/src/rust/magnetics.dart`. Pure data mapping: the
//! reluctance model, losses and the proposal search are `jouleon-core`.

use jouleon_core::losses::{
    BsatPoint, Conductor, DesignCandidate, DesignProposal, DesignTarget, MagneticDesignResult,
    PermeabilityBias, SteinmetzTemperature,
};
use jouleon_io::{InductorDesign, ProjectParameter};

use crate::api::{AcFactorKind, ProjectFileDto, ThermalReferenceDto};

/// Variant of a [`ConductorDto`] (mirrors `jouleon_core::losses::Conductor`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ConductorKind {
    /// Solid round wire: `d`, `d_outer`.
    Round,
    /// Foil, one turn per layer: `thickness`, `width`, `insulation`.
    Foil,
    /// Litz wire: `strands`, `d_strand`, `d_outer`.
    Litz,
}

/// Conductor of every turn. Exactly the fields of `kind` are set (all lengths in m).
#[derive(Debug, Clone, PartialEq)]
pub struct ConductorDto {
    /// Which variant.
    pub kind: ConductorKind,
    /// Bare wire diameter in m (round).
    pub d: Option<f64>,
    /// Outer diameter with insulation / serving in m (round, litz).
    pub d_outer: Option<f64>,
    /// Foil thickness in m (foil).
    pub thickness: Option<f64>,
    /// Foil width in m (foil).
    pub width: Option<f64>,
    /// Interlayer insulation thickness in m (foil).
    pub insulation: Option<f64>,
    /// Number of strands (litz, ≥ 1).
    pub strands: Option<u32>,
    /// Bare strand diameter in m (litz).
    pub d_strand: Option<f64>,
}

/// Saturation flux density at one temperature.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct BsatPointDto {
    /// Core temperature in °C.
    pub t: f64,
    /// Saturation flux density in T (> 0).
    pub b_sat: f64,
}

/// Magnetics design inputs of the filter inductor (mirrors `jouleon_io::InductorDesign`, file
/// key `study.inductor.design`, format version 8).
#[derive(Debug, Clone, PartialEq)]
pub struct InductorDesignDto {
    /// Library id of the core shape (see [`list_magnetic_cores`]).
    pub core: String,
    /// Total air gap in m (≥ 0).
    pub gap: f64,
    /// `true`: McLyman's fringing factor is applied.
    pub fringing: bool,
    /// Conductor of every turn.
    pub conductor: ConductorDto,
    /// Number of layers (≥ 1); `None`: from the window.
    pub layers: Option<u32>,
    /// Dowell porosity (dimensionless, (0, 1]); `None`: from the layout.
    pub porosity: Option<f64>,
    /// Conductor resistivity at 20 °C in Ω·m; `None`: copper.
    pub rho_20: Option<f64>,
    /// Initial relative permeability (≥ 1); overrides the library material, required for an
    /// own (Steinmetz) material.
    pub mu_r: Option<f64>,
    /// Saturation flux density table; overrides the library material, required for an own
    /// (Steinmetz) material.
    pub b_sat: Option<Vec<BsatPointDto>>,
    /// Permeability roll-off with the DC field strength (format version 12); overrides the
    /// library material's. `None`: the material's (a linear core for an own material).
    pub mu_bias: Option<PermeabilityBiasDto>,
    /// Core-loss temperature factor c_T(T) (format version 12); overrides the material's.
    pub steinmetz_t: Option<SteinmetzTemperatureDto>,
}

/// Core-loss temperature factor `c_T(T) = ct0 − ct1·T + ct2·T²` with T in °C (mirrors
/// `jouleon_core::losses::SteinmetzTemperature`).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SteinmetzTemperatureDto {
    /// Constant term ct0, dimensionless (finite).
    pub ct0: f64,
    /// Linear coefficient ct1 in 1/°C (subtracted; finite).
    pub ct1: f64,
    /// Quadratic coefficient ct2 in 1/°C² (finite).
    pub ct2: f64,
}

pub(crate) fn steinmetz_t_to_io(d: &SteinmetzTemperatureDto) -> SteinmetzTemperature {
    SteinmetzTemperature {
        ct0: d.ct0,
        ct1: d.ct1,
        ct2: d.ct2,
    }
}

pub(crate) fn steinmetz_t_from_io(s: &SteinmetzTemperature) -> SteinmetzTemperatureDto {
    SteinmetzTemperatureDto {
        ct0: s.ct0,
        ct1: s.ct1,
        ct2: s.ct2,
    }
}

/// Variant of a [`PermeabilityBiasDto`] (mirrors `jouleon_core::losses::PermeabilityBias`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PermeabilityBiasKind {
    /// `μ_Δ/μ_r = 1 / (1 + (|H|/h_half)^exponent)`: `h_half`, `exponent`.
    Rolloff,
    /// Tabulated μ_Δ/μ_r over H: `h`, `ratio`.
    Table,
}

/// Drop of the incremental permeability with the DC field strength. Exactly the fields of
/// `kind` are set (the vectors are empty for [`PermeabilityBiasKind::Rolloff`]).
#[derive(Debug, Clone, PartialEq)]
pub struct PermeabilityBiasDto {
    /// Which variant.
    pub kind: PermeabilityBiasKind,
    /// Roll-off: field strength where μ has dropped to half, in A/m (> 0).
    pub h_half: Option<f64>,
    /// Roll-off: exponent, dimensionless (> 0).
    pub exponent: Option<f64>,
    /// Table: field strengths in A/m (starting at 0, increasing).
    pub h: Vec<f64>,
    /// Table: μ_Δ/μ_r at `h`, dimensionless (first 1, non-increasing).
    pub ratio: Vec<f64>,
}

fn mu_bias_to_io(d: &PermeabilityBiasDto) -> Result<PermeabilityBias, String> {
    let tables_empty = d.h.is_empty() && d.ratio.is_empty();
    match (d.kind, d.h_half, d.exponent) {
        (PermeabilityBiasKind::Rolloff, Some(h_half), Some(exponent)) if tables_empty => {
            Ok(PermeabilityBias::Rolloff { h_half, exponent })
        }
        (PermeabilityBiasKind::Table, None, None) => Ok(PermeabilityBias::Table {
            h: d.h.clone(),
            ratio: d.ratio.clone(),
        }),
        (k, ..) => Err(format!(
            "study.inductor.design.mu_bias: kind is {k:?}, so exactly the matching fields must \
             be set"
        )),
    }
}

fn mu_bias_from_io(b: &PermeabilityBias) -> PermeabilityBiasDto {
    match b {
        PermeabilityBias::Rolloff { h_half, exponent } => PermeabilityBiasDto {
            kind: PermeabilityBiasKind::Rolloff,
            h_half: Some(*h_half),
            exponent: Some(*exponent),
            h: vec![],
            ratio: vec![],
        },
        PermeabilityBias::Table { h, ratio } => PermeabilityBiasDto {
            kind: PermeabilityBiasKind::Table,
            h_half: None,
            exponent: None,
            h: h.clone(),
            ratio: ratio.clone(),
        },
    }
}

fn conductor_to_io(c: &ConductorDto) -> Result<Conductor, String> {
    conductor_to_io_at(c, "study.inductor.design.conductor")
}

/// DTO → `jouleon_core::losses::Conductor`; `path` names the field in error messages.
pub(crate) fn conductor_to_io_at(c: &ConductorDto, path: &str) -> Result<Conductor, String> {
    let need = |v: Option<f64>, name: &str| v.ok_or_else(|| format!("{path}: {name} is missing"));
    Ok(match c.kind {
        ConductorKind::Round => Conductor::Round {
            d: need(c.d, "d")?,
            d_outer: need(c.d_outer, "d_outer")?,
        },
        ConductorKind::Foil => Conductor::Foil {
            thickness: need(c.thickness, "thickness")?,
            width: need(c.width, "width")?,
            insulation: need(c.insulation, "insulation")?,
        },
        ConductorKind::Litz => Conductor::Litz {
            strands: c
                .strands
                .ok_or_else(|| format!("{path}: strands is missing"))?,
            d_strand: need(c.d_strand, "d_strand")?,
            d_outer: need(c.d_outer, "d_outer")?,
        },
    })
}

pub(crate) fn conductor_from_io(c: &Conductor) -> ConductorDto {
    let empty = |kind| ConductorDto {
        kind,
        d: None,
        d_outer: None,
        thickness: None,
        width: None,
        insulation: None,
        strands: None,
        d_strand: None,
    };
    match *c {
        Conductor::Round { d, d_outer } => ConductorDto {
            d: Some(d),
            d_outer: Some(d_outer),
            ..empty(ConductorKind::Round)
        },
        Conductor::Foil {
            thickness,
            width,
            insulation,
        } => ConductorDto {
            thickness: Some(thickness),
            width: Some(width),
            insulation: Some(insulation),
            ..empty(ConductorKind::Foil)
        },
        Conductor::Litz {
            strands,
            d_strand,
            d_outer,
        } => ConductorDto {
            strands: Some(strands),
            d_strand: Some(d_strand),
            d_outer: Some(d_outer),
            ..empty(ConductorKind::Litz)
        },
    }
}

/// DTO → `jouleon_io::InductorDesign`.
pub(crate) fn design_to_io(d: &InductorDesignDto) -> Result<InductorDesign, String> {
    Ok(InductorDesign {
        core: d.core.clone(),
        gap: d.gap,
        fringing: d.fringing,
        conductor: conductor_to_io(&d.conductor)?,
        layers: d.layers,
        porosity: d.porosity,
        rho_20: d.rho_20,
        mu_r: d.mu_r,
        b_sat: d.b_sat.as_ref().map(|v| {
            v.iter()
                .map(|p| BsatPoint {
                    t: p.t,
                    b_sat: p.b_sat,
                })
                .collect()
        }),
        mu_bias: d.mu_bias.as_ref().map(mu_bias_to_io).transpose()?,
        steinmetz_t: d.steinmetz_t.as_ref().map(steinmetz_t_to_io),
    })
}

/// `jouleon_io::InductorDesign` → DTO (lossless).
pub(crate) fn design_from_io(d: &InductorDesign) -> InductorDesignDto {
    InductorDesignDto {
        core: d.core.clone(),
        gap: d.gap,
        fringing: d.fringing,
        conductor: conductor_from_io(&d.conductor),
        layers: d.layers,
        porosity: d.porosity,
        rho_20: d.rho_20,
        mu_r: d.mu_r,
        b_sat: d.b_sat.as_ref().map(|v| {
            v.iter()
                .map(|p| BsatPointDto {
                    t: p.t,
                    b_sat: p.b_sat,
                })
                .collect()
        }),
        mu_bias: d.mu_bias.as_ref().map(mu_bias_from_io),
        steinmetz_t: d.steinmetz_t.as_ref().map(steinmetz_t_from_io),
    }
}

/// A core shape of the built-in library (`jouleon_library::builtin_magnetic_cores`).
#[derive(Debug, Clone, PartialEq)]
pub struct MagneticCoreInfo {
    /// Library id, e.g. `example-ee-core`.
    pub id: String,
    /// Human readable description.
    pub description: String,
    /// Shape family, e.g. `EE`, `toroid`.
    pub shape: String,
    /// Effective cross-section A_e in m².
    pub a_e: f64,
    /// Effective magnetic path length l_e in m.
    pub l_e: f64,
    /// Effective volume V_e in m³.
    pub v_e: f64,
    /// Window area A_w in m².
    pub a_w: f64,
    /// Window height h_w in m.
    pub h_w: f64,
    /// Mean length per turn in m.
    pub mlt: f64,
    /// Surface area in m².
    pub a_surface: f64,
    /// `true` for a generic example core (no real part).
    pub is_example: bool,
    /// Default of the fringing switch for this shape (`MagneticCore::fringing_by_default`):
    /// `false` for a toroid, `true` otherwise. The editor sets it when the core changes.
    pub fringing_by_default: bool,
}

/// Core shapes of the built-in library.
#[flutter_rust_bridge::frb(sync)]
pub fn list_magnetic_cores() -> Vec<MagneticCoreInfo> {
    jouleon_library::builtin_magnetic_cores()
        .into_iter()
        .map(|c| MagneticCoreInfo {
            is_example: c.is_example(),
            fringing_by_default: c.fringing_by_default(),
            id: c.id,
            description: c.description,
            shape: c.shape,
            a_e: c.geometry.a_e,
            l_e: c.geometry.l_e,
            v_e: c.geometry.v_e,
            a_w: c.geometry.a_w,
            h_w: c.geometry.h_w,
            mlt: c.geometry.mlt,
            a_surface: c.geometry.a_surface,
        })
        .collect()
}

/// Default design inputs for the editor: the first library core, no gap, fringing as the
/// core's default (off for a toroid, `MagneticCore::fringing_by_default`) and a
/// round 1 mm wire with 1.1 mm outer diameter (generic example values).
#[flutter_rust_bridge::frb(sync)]
pub fn inductor_design_new() -> InductorDesignDto {
    let (core, fringing) = jouleon_library::builtin_magnetic_cores()
        .into_iter()
        .map(|c| {
            let f = c.fringing_by_default();
            (c.id, f)
        })
        .next()
        .unwrap_or_default();
    InductorDesignDto {
        core,
        gap: 0.0,
        fringing,
        conductor: conductor_from_io(&Conductor::Round {
            d: 1e-3,
            d_outer: 1.1e-3,
        }),
        layers: None,
        porosity: None,
        rho_20: None,
        mu_r: None,
        b_sat: None,
        mu_bias: None,
        steinmetz_t: None,
    }
}

/// Result of the designer (from `jouleon_core::losses::MagneticDesignResult`; SI, °C).
#[derive(Debug, Clone, PartialEq)]
pub struct MagneticsResultDto {
    /// Inductance at zero current in H (reluctance model with the initial μ_r).
    pub l: f64,
    /// Incremental inductance at the mean current in H (equals `l` for a linear core).
    pub l_dc: f64,
    /// Secant inductance over the current swing in H (the inductance that sets the ripple).
    pub l_secant: f64,
    /// Core field strength at the mean current in A/m.
    pub h_dc: f64,
    /// μ_Δ/μ_r at the peak current, dimensionless (1 for a linear core).
    pub mu_ratio_peak: f64,
    /// Core-loss factor of the DC bias k_bias(H_dc), dimensionless (1 without a table).
    pub k_bias: f64,
    /// Core-loss temperature factor c_T at the component temperature, dimensionless.
    pub c_t: f64,
    /// Inductance factor A_L in H.
    pub a_l: f64,
    /// Fringing factor, dimensionless.
    pub fringing_factor: f64,
    /// Peak current in A.
    pub i_peak: f64,
    /// RMS current in A.
    pub i_rms: f64,
    /// Peak flux density in T.
    pub b_peak: f64,
    /// DC flux density in T.
    pub b_dc: f64,
    /// AC flux amplitude in T.
    pub b_ac: f64,
    /// Saturation flux density at the component temperature in T.
    pub b_sat: f64,
    /// Saturation margin 1 − B̂/B_sat, dimensionless (< 0: saturated).
    pub saturation_margin: f64,
    /// Core loss in W.
    pub p_core: f64,
    /// Winding loss in W.
    pub p_winding: f64,
    /// Total loss in W.
    pub p_total: f64,
    /// `true` when the F_R table was clamped.
    pub winding_extrapolated: bool,
    /// DC resistance at the component temperature in Ω.
    pub r_dc: f64,
    /// F_R at the fundamental frequency, dimensionless.
    pub f_r_fundamental: f64,
    /// RMS current density in A/m².
    pub j_rms: f64,
    /// Temperature rise above ambient in K.
    pub delta_t: f64,
    /// Component temperature in °C.
    pub t: f64,
    /// Number of layers.
    pub layers: u32,
    /// Turns per layer.
    pub turns_per_layer: u32,
    /// Copper fill factor, dimensionless.
    pub fill_cu: f64,
    /// Gross fill factor with insulation, dimensionless.
    pub fill_outer: f64,
    /// Validity warnings, display text (`jouleon_io::design_warning_message`): B̂ above
    /// B_sat, DC bias, Steinmetz fit range, B_sat table, permeability drop, McLyman ΔT range.
    /// The values are computed anyway.
    pub warnings: Vec<String>,
}

fn result_dto(r: &MagneticDesignResult) -> MagneticsResultDto {
    MagneticsResultDto {
        l: r.reluctance.l,
        l_dc: r.l_dc,
        l_secant: r.l_secant,
        h_dc: r.h_dc,
        mu_ratio_peak: r.mu_ratio_peak,
        k_bias: r.k_bias,
        c_t: r.c_t,
        a_l: r.reluctance.a_l,
        fringing_factor: r.reluctance.fringing_factor,
        i_peak: r.i_peak,
        i_rms: r.i_rms,
        b_peak: r.b_peak,
        b_dc: r.b_dc,
        b_ac: r.b_ac,
        b_sat: r.b_sat,
        saturation_margin: r.saturation_margin,
        p_core: r.p_core,
        p_winding: r.p_winding,
        p_total: r.p_total,
        winding_extrapolated: r.winding_extrapolated,
        r_dc: r.r_dc,
        f_r_fundamental: r.f_r_fundamental,
        j_rms: r.j_rms,
        delta_t: r.delta_t,
        t: r.t,
        layers: r.layout.layers,
        turns_per_layer: r.layout.turns_per_layer,
        fill_cu: r.layout.fill_cu,
        fill_outer: r.layout.fill_outer,
        warnings: r
            .warnings
            .iter()
            .map(jouleon_io::design_warning_message)
            .collect(),
    }
}

/// Evaluates the design of the filter inductor of `file` (`jouleon_io::evaluate_magnetics_design`).
/// Async on the Dart side (an F_R from the field solver is solved again).
///
/// # Errors
///
/// No inductor with design inputs, unknown core or material, and the core's errors.
pub fn magnetics_evaluate(file: ProjectFileDto) -> Result<MagneticsResultDto, String> {
    let doc = crate::sim::to_document(&file)?;
    jouleon_io::evaluate_magnetics_design(&doc)
        .map(|r| result_dto(&r))
        .map_err(|e| e.to_string())
}

/// Requirements of a design proposal (mirrors `jouleon_core::losses::DesignTarget`).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct DesignTargetDto {
    /// Target inductance in H (> 0).
    pub l_target: f64,
    /// Saturation factor k: B̂ < k·B_sat, dimensionless (0, 1].
    pub k_sat: f64,
    /// Gross fill limit, dimensionless (0, 1].
    pub fill_limit: f64,
    /// Largest number of turns tried (≥ 1).
    pub n_max: u32,
    /// `true`: solve the gap for L = L_target; `false`: ungapped core.
    pub gapped: bool,
    /// Ambient temperature in °C.
    pub t_ambient: f64,
    /// Highest allowed component temperature in °C (`DesignLimits::t_max`); hotter
    /// candidates are rejected. `None`: no limit.
    pub t_max: Option<f64>,
}

/// One feasible design of a proposal.
#[derive(Debug, Clone, PartialEq)]
pub struct DesignCandidateDto {
    /// Number of turns.
    pub turns: u32,
    /// Air gap in m.
    pub gap: f64,
    /// Evaluation of the design.
    pub result: MagneticsResultDto,
}

/// Result of [`magnetics_propose`].
#[derive(Debug, Clone, PartialEq)]
pub struct DesignProposalDto {
    /// Smallest number of turns meeting all requirements, `None` if none does.
    pub smallest_turns: Option<u32>,
    /// Feasible designs sorted by total loss (ascending).
    pub candidates: Vec<DesignCandidateDto>,
}

fn candidate_dto(c: &DesignCandidate) -> DesignCandidateDto {
    DesignCandidateDto {
        turns: c.turns,
        gap: c.l_g,
        result: result_dto(&c.result),
    }
}

fn proposal_dto(p: &DesignProposal) -> DesignProposalDto {
    DesignProposalDto {
        smallest_turns: p.smallest_turns,
        candidates: p.candidates.iter().map(candidate_dto).collect(),
    }
}

/// Turns / gap proposal for the filter inductor of `file` (`jouleon_io::propose_magnetics_design`).
/// Async on the Dart side.
///
/// # Errors
///
/// As [`magnetics_evaluate`], plus invalid requirements.
pub fn magnetics_propose(
    file: ProjectFileDto,
    target: DesignTargetDto,
) -> Result<DesignProposalDto, String> {
    let doc = crate::sim::to_document(&file)?;
    let t = DesignTarget {
        l_target: target.l_target,
        k_sat: target.k_sat,
        fill_limit: target.fill_limit,
        n_max: target.n_max,
        gapped: target.gapped,
        t_ambient: target.t_ambient,
    };
    jouleon_io::propose_magnetics_design_with_t_max(&doc, &t, target.t_max)
        .map(|p| proposal_dto(&p))
        .map_err(|e| e.to_string())
}

/// Copy of `file` with the turns and the air gap of `candidate` set
/// (`jouleon_io::set_parameter` for `turns` and `air_gap`). Show the change with
/// `project_file_diff` and apply it only after the user confirms.
///
/// # Errors
///
/// The project has no inductor with design inputs.
#[flutter_rust_bridge::frb(sync)]
pub fn magnetics_apply_candidate(
    file: ProjectFileDto,
    turns: u32,
    gap: f64,
) -> Result<ProjectFileDto, String> {
    let mut doc = crate::sim::to_document(&file)?;
    jouleon_io::set_parameter(&mut doc.project, ProjectParameter::Turns, f64::from(turns))
        .map_err(|e| e.to_string())?;
    jouleon_io::set_parameter(&mut doc.project, ProjectParameter::AirGap, gap)
        .map_err(|e| e.to_string())?;
    crate::sim::from_document(&doc)
}

/// Copy of `file` whose loss balance (mode 1, load profile, optimizer) uses the inductor of its
/// magnetics design. Only results of `jouleon_io::evaluate_magnetics_design` and the core's
/// geometry are copied:
///
/// - `v_e`, `a_e`: of the design's core;
/// - `l`: secant inductance over the current swing (H). Informational: the loss balance takes the
///   flux swing from the voltages and the ripple current of the operating point, which stays, so
///   the core losses agree only when the design has the inductance of that ripple;
/// - `winding.r_dc_20`: DC resistance of the winding layout at 20 °C (Ω);
/// - `winding.ac_factor`: Dowell model of the winding layout (for litz with the layer count
///   rounded to an integer, `WindingLayout::dowell`); a table or a field-solver factor stays,
///   because the design uses it as well;
/// - `thermal.r_th`: ratio ΔT/P of the designer's two results to ambient (K/W), exact at the
///   design point only (McLyman: ΔT ∝ P^0.833). An inductor on the heat sink keeps its
///   resistance, and so does a design without loss.
///
/// Turns, core material, α_T and c_T are shared by the design and the loss balance already.
/// Show the change with `project_file_diff` and apply it only after the user confirms. Async on
/// the Dart side (an F_R from the field solver is solved again).
///
/// # Errors
///
/// Those of [`magnetics_evaluate`].
pub fn magnetics_apply_to_loss_balance(file: ProjectFileDto) -> Result<ProjectFileDto, String> {
    let doc = crate::sim::to_document(&file)?;
    let (design, ..) =
        jouleon_io::magnetics_design_inputs(&doc.project).map_err(|e| e.to_string())?;
    let r = jouleon_io::evaluate_magnetics_design(&doc).map_err(|e| e.to_string())?;
    let mut next = file;
    let Some(ind) = next.project.study.inductor.as_mut() else {
        return Err("the project has no inductor".into());
    };
    ind.v_e = design.core.v_e;
    ind.a_e = design.core.a_e;
    ind.l = Some(r.l_secant);
    ind.winding.r_dc_20 = r.layout.r_dc_20;
    if matches!(
        ind.winding.ac_factor.kind,
        AcFactorKind::None | AcFactorKind::Dowell
    ) {
        ind.winding.ac_factor =
            crate::inductor::ac_from_io(&jouleon_io::AcFactor::Dowell(r.layout.dowell));
    }
    if ind.thermal.reference == ThermalReferenceDto::Ambient && r.p_total > 0.0 {
        ind.thermal.r_th = r.delta_t / r.p_total;
    }
    Ok(next)
}
