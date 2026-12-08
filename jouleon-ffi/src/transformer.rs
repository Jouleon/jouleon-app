//! Transformer designer API (v2.10.0): the `transformer` section of project format version 12
//! as DTOs, the example transformer of `jouleon_io` and the evaluation
//! (`jouleon_io::evaluate_transformer`, core: `TransformerDesign::evaluate`).
//!
//! This module is a `rust_input` of `flutter_rust_bridge` (see `app/flutter_rust_bridge.yaml`);
//! the generated Dart code lives in `app/lib/src/rust/transformer.dart`. Pure data mapping:
//! Dowell per layer, the leakage energy, the core loss and the temperature are `jouleon-core`.

use jouleon_core::losses::{
    AcFactorTable, LayerMmf, TransformerDesignResult, TransformerExcitation, TransformerOverrides,
    TransformerWinding, TransformerWindingResult, WindingSection,
};
use jouleon_io::ProjectTransformer;

use crate::api::ProjectFileDto;
use crate::magnetics::{
    conductor_from_io, conductor_to_io_at, steinmetz_t_from_io, steinmetz_t_to_io, ConductorDto,
    SteinmetzTemperatureDto,
};

/// One winding (mirrors `jouleon_core::losses::TransformerWinding`).
#[derive(Debug, Clone, PartialEq)]
pub struct TransformerWindingDto {
    /// Number of turns N_k (≥ 1).
    pub turns: u32,
    /// Conductor of every turn (round or foil; lengths in m).
    pub conductor: ConductorDto,
    /// Conductor resistivity at 20 °C in Ω·m (> 0).
    pub rho_20: f64,
    /// Temperature coefficient of the resistivity at 20 °C in 1/K.
    pub alpha_t: f64,
    /// Current of this winding per ampere of the reference current, signed, dimensionless
    /// (1 for winding 0, −N_0/N_k for a secondary carrying the whole load).
    pub current_ratio: f64,
}

/// One section of the winding build, listed from the core outwards (mirrors
/// `jouleon_core::losses::WindingSection`).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct WindingSectionDto {
    /// Index of the winding in [`TransformerDto::windings`].
    pub winding: u32,
    /// Turns of the winding in this section (≥ 1).
    pub turns: u32,
    /// Layers of this section (≥ 1, ≤ `turns`; equal to `turns` for foil).
    pub layers: u32,
    /// Radial insulation after this section in m (≥ 0).
    pub insulation: f64,
}

/// Waveform of a [`TransformerExcitationDto`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TransformerExcitationKind {
    /// Sinusoidal voltage and current: `v` and `i` are RMS values.
    Sine,
    /// Bipolar rectangular voltage ±`v` for D·T/2 per half period with current ±`i`.
    Rectangular,
}

/// Operating point of the transformer (mirrors `jouleon_core::losses::TransformerExcitation`).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct TransformerExcitationDto {
    /// Which waveform.
    pub kind: TransformerExcitationKind,
    /// Frequency in Hz (> 0).
    pub f: f64,
    /// Voltage on winding 0 in V: RMS for a sine, amplitude for a rectangle (≥ 0).
    pub v: f64,
    /// Reference current (winding 0) in A: RMS for a sine, amplitude for a rectangle (≥ 0).
    pub i: f64,
    /// Rectangle: duty D, dimensionless, (0, 1]; `None` for a sine.
    pub duty: Option<f64>,
}

/// Tabulated F_R(f) of one winding.
#[derive(Debug, Clone, PartialEq)]
pub struct AcFactorTableDto {
    /// Frequencies in Hz (increasing).
    pub frequencies: Vec<f64>,
    /// F_R at `frequencies`, dimensionless (≥ 1).
    pub factors: Vec<f64>,
}

/// The `transformer` section of a project (mirrors `jouleon_io::ProjectTransformer`).
#[derive(Debug, Clone, PartialEq)]
pub struct TransformerDto {
    /// Library id of the core shape (see `list_magnetic_cores`).
    pub core: String,
    /// Library id of the core material (see `list_magnetic_materials`; needs μ_r and B_sat).
    pub material: String,
    /// Total air gap in m (≥ 0).
    pub gap: f64,
    /// `true`: McLyman's fringing factor is applied to the gap.
    pub fringing: bool,
    /// Windings; winding 0 is the primary (reference).
    pub windings: Vec<TransformerWindingDto>,
    /// Winding build from the core outwards.
    pub sections: Vec<WindingSectionDto>,
    /// Operating point.
    pub excitation: TransformerExcitationDto,
    /// F_R(f) table per winding that overrides the Dowell layer model (index as `windings`;
    /// `None` or missing: Dowell).
    pub ac_factor: Vec<Option<AcFactorTableDto>>,
    /// Leakage inductance referred to winding 0 in H that overrides the energy model.
    pub l_leak: Option<f64>,
    /// Ambient temperature in °C; `None`: the project's.
    pub t_ambient: Option<f64>,
    /// Core-loss temperature factor overriding the material's (T in °C).
    pub steinmetz_t: Option<SteinmetzTemperatureDto>,
}

fn excitation_to_io(e: &TransformerExcitationDto) -> Result<TransformerExcitation, String> {
    match (e.kind, e.duty) {
        (TransformerExcitationKind::Sine, None) => Ok(TransformerExcitation::Sine {
            f: e.f,
            v_rms: e.v,
            i_rms: e.i,
        }),
        (TransformerExcitationKind::Rectangular, Some(duty)) => {
            Ok(TransformerExcitation::Rectangular {
                f: e.f,
                v: e.v,
                i: e.i,
                duty,
            })
        }
        (k, _) => Err(format!(
            "transformer.excitation: type is {k:?}, so duty must be set exactly for a rectangle"
        )),
    }
}

fn excitation_from_io(e: &TransformerExcitation) -> TransformerExcitationDto {
    match *e {
        TransformerExcitation::Sine { f, v_rms, i_rms } => TransformerExcitationDto {
            kind: TransformerExcitationKind::Sine,
            f,
            v: v_rms,
            i: i_rms,
            duty: None,
        },
        TransformerExcitation::Rectangular { f, v, i, duty } => TransformerExcitationDto {
            kind: TransformerExcitationKind::Rectangular,
            f,
            v,
            i,
            duty: Some(duty),
        },
    }
}

/// DTO → `jouleon_io::ProjectTransformer`.
///
/// # Errors
///
/// Inconsistent variant fields (conductor, excitation).
pub(crate) fn to_io(d: &TransformerDto) -> Result<ProjectTransformer, String> {
    Ok(ProjectTransformer {
        core: d.core.clone(),
        material: d.material.clone(),
        gap: d.gap,
        fringing: d.fringing,
        windings: d
            .windings
            .iter()
            .enumerate()
            .map(|(k, w)| {
                Ok(TransformerWinding {
                    turns: w.turns,
                    conductor: conductor_to_io_at(
                        &w.conductor,
                        &format!("transformer.windings[{k}].conductor"),
                    )?,
                    rho_20: w.rho_20,
                    alpha_t: w.alpha_t,
                    current_ratio: w.current_ratio,
                })
            })
            .collect::<Result<_, String>>()?,
        sections: d
            .sections
            .iter()
            .map(|s| WindingSection {
                winding: s.winding as usize,
                turns: s.turns,
                layers: s.layers,
                insulation: s.insulation,
            })
            .collect(),
        excitation: excitation_to_io(&d.excitation)?,
        overrides: TransformerOverrides {
            ac_factor: d
                .ac_factor
                .iter()
                .map(|t| {
                    t.as_ref().map(|t| AcFactorTable {
                        frequencies: t.frequencies.clone(),
                        factors: t.factors.clone(),
                    })
                })
                .collect(),
            l_leak: d.l_leak,
        },
        t_ambient: d.t_ambient,
        steinmetz_t: d.steinmetz_t.as_ref().map(steinmetz_t_to_io),
    })
}

/// `jouleon_io::ProjectTransformer` → DTO (lossless: `to_io(&from_io(t)) == Ok(t)`).
pub(crate) fn from_io(t: &ProjectTransformer) -> TransformerDto {
    TransformerDto {
        core: t.core.clone(),
        material: t.material.clone(),
        gap: t.gap,
        fringing: t.fringing,
        windings: t
            .windings
            .iter()
            .map(|w| TransformerWindingDto {
                turns: w.turns,
                conductor: conductor_from_io(&w.conductor),
                rho_20: w.rho_20,
                alpha_t: w.alpha_t,
                current_ratio: w.current_ratio,
            })
            .collect(),
        sections: t
            .sections
            .iter()
            .map(|s| WindingSectionDto {
                // A winding index beyond u32 cannot come from a valid file; saturate.
                winding: u32::try_from(s.winding).unwrap_or(u32::MAX),
                turns: s.turns,
                layers: s.layers,
                insulation: s.insulation,
            })
            .collect(),
        excitation: excitation_from_io(&t.excitation),
        ac_factor: t
            .overrides
            .ac_factor
            .iter()
            .map(|a| {
                a.as_ref().map(|a| AcFactorTableDto {
                    frequencies: a.frequencies.clone(),
                    factors: a.factors.clone(),
                })
            })
            .collect(),
        l_leak: t.overrides.l_leak,
        t_ambient: t.t_ambient,
        steinmetz_t: t.steinmetz_t.as_ref().map(steinmetz_t_from_io),
    }
}

/// The example transformer of `jouleon_io::example_transformer` (`example-ee-core`,
/// `example-ferrite`, 8 : 4 turns, P | S, 100 kHz rectangular): the starting point of the
/// designer when the project has no transformer.
#[flutter_rust_bridge::frb(sync)]
pub fn transformer_example() -> TransformerDto {
    from_io(&jouleon_io::example_transformer())
}

/// Losses of one winding (mirrors `jouleon_core::losses::TransformerWindingResult`).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct TransformerWindingResultDto {
    /// DC resistance at the component temperature in Ω.
    pub r_dc: f64,
    /// RMS current in A.
    pub i_rms: f64,
    /// Effective F_R at the fundamental, dimensionless.
    pub f_r_fundamental: f64,
    /// Copper loss in W.
    pub p: f64,
    /// `true` when a tabulated F_R was clamped.
    pub extrapolated: bool,
}

/// One layer of the build with its MMF per ampere of reference current (mirrors
/// `jouleon_core::losses::LayerMmf`).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct LayerMmfDto {
    /// Winding index.
    pub winding: u32,
    /// Radial position of the inner face from the start of the build in m.
    pub x: f64,
    /// Radial conductor thickness in m.
    pub thickness: f64,
    /// MMF at the inner face per ampere of reference current (ampere turns per A).
    pub mmf_inner: f64,
    /// MMF at the outer face per ampere of reference current (ampere turns per A).
    pub mmf_outer: f64,
    /// Dowell's MMF ratio m, dimensionless.
    pub m: f64,
}

/// Result of [`transformer_evaluate`] (mirrors `jouleon_core::losses::TransformerDesignResult`;
/// SI, temperatures in °C).
#[derive(Debug, Clone, PartialEq)]
pub struct TransformerResultDto {
    /// Magnetising inductance seen from winding 0 in H.
    pub l_m: f64,
    /// Leakage inductance referred to winding 0 in H.
    pub l_leak: f64,
    /// Peak flux density in T.
    pub b_peak: f64,
    /// Saturation flux density at the component temperature in T.
    pub b_sat: f64,
    /// 1 − B̂/B_sat, dimensionless (< 0: saturated).
    pub saturation_margin: f64,
    /// Core-loss density in W/m³.
    pub p_v_core: f64,
    /// Core loss in W.
    pub p_core: f64,
    /// Core-loss temperature factor at the component temperature, dimensionless.
    pub c_t: f64,
    /// Per winding (index as the design's windings).
    pub windings: Vec<TransformerWindingResultDto>,
    /// Sum of the winding losses in W.
    pub p_winding: f64,
    /// Total loss in W.
    pub p_total: f64,
    /// Temperature rise in K.
    pub delta_t: f64,
    /// Component temperature in °C.
    pub t: f64,
    /// Fixed-point iterations.
    pub iterations: u32,
    /// Radial build of the winding in m.
    pub build: f64,
    /// The layers with their MMF, from the core outwards.
    pub layers: Vec<LayerMmfDto>,
    /// Validity warnings, display text (`jouleon_io::design_warning_message`).
    pub warnings: Vec<String>,
}

fn winding_result_dto(w: &TransformerWindingResult) -> TransformerWindingResultDto {
    TransformerWindingResultDto {
        r_dc: w.r_dc,
        i_rms: w.i_rms,
        f_r_fundamental: w.f_r_fundamental,
        p: w.p,
        extrapolated: w.extrapolated,
    }
}

fn layer_dto(l: &LayerMmf) -> LayerMmfDto {
    LayerMmfDto {
        winding: u32::try_from(l.winding).unwrap_or(u32::MAX),
        x: l.x,
        thickness: l.thickness,
        mmf_inner: l.mmf_inner,
        mmf_outer: l.mmf_outer,
        m: l.m,
    }
}

pub(crate) fn result_dto(r: &TransformerDesignResult) -> TransformerResultDto {
    TransformerResultDto {
        l_m: r.l_m,
        l_leak: r.l_leak,
        b_peak: r.b_peak,
        b_sat: r.b_sat,
        saturation_margin: r.saturation_margin,
        p_v_core: r.p_v_core,
        p_core: r.p_core,
        c_t: r.c_t,
        windings: r.windings.iter().map(winding_result_dto).collect(),
        p_winding: r.p_winding,
        p_total: r.p_total,
        delta_t: r.delta_t,
        t: r.t,
        iterations: u32::try_from(r.iterations).unwrap_or(u32::MAX),
        build: r.build,
        layers: r.layers.iter().map(layer_dto).collect(),
        warnings: r
            .warnings
            .iter()
            .map(jouleon_io::design_warning_message)
            .collect(),
    }
}

/// Evaluates the transformer of `file` (`jouleon_io::evaluate_transformer`). Async on the
/// Dart side.
///
/// # Errors
///
/// The project has no transformer, unknown library core or material, and the core's errors
/// (invalid build, thermal runaway, …).
pub fn transformer_evaluate(file: ProjectFileDto) -> Result<TransformerResultDto, String> {
    let doc = crate::sim::to_document(&file)?;
    jouleon_io::evaluate_transformer(&doc)
        .map(|r| result_dto(&r))
        .map_err(|e| e.to_string())
}
