//! Mapping between the inductor DTOs of [`crate::api`] and `jouleon_io::Inductor` /
//! `jouleon_io::InductorResult`.
//!
//! Pure data mapping: no formula, no physics. Inconsistent DTOs (fields of another variant
//! set) are reported as `Err(String)`.

use jouleon_core::losses::{AcFactorTable, DowellWinding, SteinmetzFitRange, SteinmetzParams};
use jouleon_io::{
    AcFactor, CoreMaterial, Fem2dAcFactor, Fem2dWindingModel, Inductor, InductorResult,
    InductorThermal, ThermalReference, Winding,
};

use crate::api::{
    AcFactorDto, AcFactorKind, CoreMaterialDto, CoreMaterialKind, DowellDto, Fem2dAcFactorDto,
    FoilWindingDto, InductorDto, InductorLoss, InductorThermalDto, SteinmetzFitRangeDto,
    ThermalReferenceDto, WindingDto,
};

fn core_to_io(c: &CoreMaterialDto) -> Result<CoreMaterial, String> {
    match (
        c.kind,
        c.k,
        c.alpha,
        c.beta,
        &c.material,
        &c.fit_range,
        &c.steinmetz_t,
    ) {
        (CoreMaterialKind::Steinmetz, Some(k), Some(alpha), Some(beta), None, fit, st) => {
            Ok(CoreMaterial::Steinmetz {
                steinmetz: SteinmetzParams { k, alpha, beta },
                fit_range: fit.as_ref().map(|r| SteinmetzFitRange {
                    f_min: r.f_min,
                    f_max: r.f_max,
                    b_peak_min: r.b_peak_min,
                    b_peak_max: r.b_peak_max,
                    t_min: r.t_min,
                    t_max: r.t_max,
                }),
                steinmetz_t: st.as_ref().map(crate::magnetics::steinmetz_t_to_io),
            })
        }
        (CoreMaterialKind::Library, None, None, None, Some(m), None, None) => {
            Ok(CoreMaterial::Library {
                material: m.clone(),
            })
        }
        (CoreMaterialKind::Steinmetz, ..) => Err(
            "study.inductor.core: Steinmetz needs k, alpha and beta and no library material".into(),
        ),
        (CoreMaterialKind::Library, ..) => Err(
            "study.inductor.core: a library material needs material and no Steinmetz values, fit \
             range or c_T"
                .into(),
        ),
    }
}

fn core_from_io(c: &CoreMaterial) -> CoreMaterialDto {
    match c {
        CoreMaterial::Steinmetz {
            steinmetz: s,
            fit_range,
            steinmetz_t,
        } => CoreMaterialDto {
            kind: CoreMaterialKind::Steinmetz,
            k: Some(s.k),
            alpha: Some(s.alpha),
            beta: Some(s.beta),
            material: None,
            fit_range: fit_range.map(|r| SteinmetzFitRangeDto {
                f_min: r.f_min,
                f_max: r.f_max,
                b_peak_min: r.b_peak_min,
                b_peak_max: r.b_peak_max,
                t_min: r.t_min,
                t_max: r.t_max,
            }),
            steinmetz_t: steinmetz_t
                .as_ref()
                .map(crate::magnetics::steinmetz_t_from_io),
        },
        CoreMaterial::Library { material } => CoreMaterialDto {
            kind: CoreMaterialKind::Library,
            k: None,
            alpha: None,
            beta: None,
            material: Some(material.clone()),
            fit_range: None,
            steinmetz_t: None,
        },
    }
}

fn foil_to_io(m: &FoilWindingDto) -> Fem2dWindingModel {
    Fem2dWindingModel::FoilWinding {
        layers: m.layers,
        thickness: m.thickness,
        gap: m.gap,
        width: m.width,
        sigma: m.sigma,
        mu_r: m.mu_r,
        fineness: m.fineness,
    }
}

fn foil_from_io(m: &Fem2dWindingModel) -> FoilWindingDto {
    let Fem2dWindingModel::FoilWinding {
        layers,
        thickness,
        gap,
        width,
        sigma,
        mu_r,
        fineness,
    } = *m;
    FoilWindingDto {
        layers,
        thickness,
        gap,
        width,
        sigma,
        mu_r,
        fineness,
    }
}

pub(crate) fn ac_to_io(a: &AcFactorDto) -> Result<AcFactor, String> {
    let no_table = a.frequencies.is_empty() && a.factors.is_empty();
    match (a.kind, &a.dowell, &a.fem2d) {
        (AcFactorKind::None, None, None) if no_table => Ok(AcFactor::None),
        (AcFactorKind::Table, None, None) => Ok(AcFactor::Table(AcFactorTable {
            frequencies: a.frequencies.clone(),
            factors: a.factors.clone(),
        })),
        (AcFactorKind::Dowell, Some(d), None) if no_table => Ok(AcFactor::Dowell(DowellWinding {
            layers: d.layers,
            thickness: d.thickness,
            porosity: d.porosity,
            rho_20: d.rho_20,
        })),
        (AcFactorKind::Fem2d, None, Some(f)) if no_table => Ok(AcFactor::Fem2d(Fem2dAcFactor {
            model: foil_to_io(&f.model),
            frequencies: f.frequencies.clone(),
            refinement: f.refinement,
        })),
        (k, ..) => Err(format!(
            "study.inductor.winding.ac_factor: kind is {k:?}, so exactly the matching fields \
             must be set"
        )),
    }
}

pub(crate) fn ac_from_io(a: &AcFactor) -> AcFactorDto {
    let empty = |kind| AcFactorDto {
        kind,
        frequencies: vec![],
        factors: vec![],
        dowell: None,
        fem2d: None,
    };
    match a {
        AcFactor::None => empty(AcFactorKind::None),
        AcFactor::Table(t) => AcFactorDto {
            frequencies: t.frequencies.clone(),
            factors: t.factors.clone(),
            ..empty(AcFactorKind::Table)
        },
        AcFactor::Dowell(d) => AcFactorDto {
            dowell: Some(DowellDto {
                layers: d.layers,
                thickness: d.thickness,
                porosity: d.porosity,
                rho_20: d.rho_20,
            }),
            ..empty(AcFactorKind::Dowell)
        },
        AcFactor::Fem2d(f) => AcFactorDto {
            fem2d: Some(Fem2dAcFactorDto {
                model: foil_from_io(&f.model),
                frequencies: f.frequencies.clone(),
                refinement: f.refinement,
            }),
            ..empty(AcFactorKind::Fem2d)
        },
    }
}

/// DTO → `jouleon_io::Inductor`.
pub(crate) fn to_io(d: &InductorDto) -> Result<Inductor, String> {
    Ok(Inductor {
        l: d.l,
        v_e: d.v_e,
        a_e: d.a_e,
        turns: d.turns,
        core: core_to_io(&d.core)?,
        winding: Winding {
            r_dc_20: d.winding.r_dc_20,
            alpha_t: d.winding.alpha_t,
            ac_factor: ac_to_io(&d.winding.ac_factor)?,
        },
        thermal: InductorThermal {
            r_th: d.thermal.r_th,
            reference: match d.thermal.reference {
                ThermalReferenceDto::Ambient => ThermalReference::Ambient,
                ThermalReferenceDto::Heatsink => ThermalReference::Heatsink,
            },
            c_th: d.thermal.c_th,
        },
        design: d
            .design
            .as_ref()
            .map(crate::magnetics::design_to_io)
            .transpose()?,
    })
}

/// `jouleon_io::Inductor` → DTO (lossless: `to_io(&from_io(i)) == Ok(i)`).
pub(crate) fn from_io(i: &Inductor) -> InductorDto {
    InductorDto {
        l: i.l,
        v_e: i.v_e,
        a_e: i.a_e,
        turns: i.turns,
        core: core_from_io(&i.core),
        winding: WindingDto {
            r_dc_20: i.winding.r_dc_20,
            alpha_t: i.winding.alpha_t,
            ac_factor: ac_from_io(&i.winding.ac_factor),
        },
        thermal: InductorThermalDto {
            r_th: i.thermal.r_th,
            reference: match i.thermal.reference {
                ThermalReference::Ambient => ThermalReferenceDto::Ambient,
                ThermalReference::Heatsink => ThermalReferenceDto::Heatsink,
            },
            c_th: i.thermal.c_th,
        },
        design: i.design.as_ref().map(crate::magnetics::design_from_io),
    }
}

/// `jouleon_io::InductorResult` → [`InductorLoss`].
pub(crate) fn loss(r: &InductorResult) -> InductorLoss {
    InductorLoss {
        core_w: r.p_core,
        winding_w: r.p_winding,
        winding_extrapolated_w: r.p_winding_extrapolated,
        winding_extrapolated: r.winding_extrapolated,
        total_w: r.total(),
        t_winding: r.t_winding,
        t_ref: r.t_ref,
        iterations: u32::try_from(r.iterations).unwrap_or(u32::MAX),
        warnings: r
            .warnings
            .iter()
            .map(jouleon_io::loss_warning_message)
            .collect(),
    }
}

/// The inductor of `crates/jouleon-io/tests/data/v5_buck_inductor_table.jouleon` with
/// F_R ≡ 1 (generic example values, library material `example-ferrite`).
pub(crate) fn default_inductor() -> Inductor {
    Inductor {
        l: Some(1.125e-5),
        v_e: 3e-6,
        a_e: 5e-5,
        turns: 10,
        core: CoreMaterial::Library {
            material: "example-ferrite".into(),
        },
        winding: Winding {
            r_dc_20: 0.003,
            alpha_t: None,
            ac_factor: AcFactor::None,
        },
        thermal: InductorThermal {
            r_th: 15.0,
            reference: ThermalReference::Ambient,
            c_th: None,
        },
        design: None,
    }
}
