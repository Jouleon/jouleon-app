//! Mapping between the project DTOs of [`crate::api`] and `jouleon_io::Project`.
//!
//! Pure data mapping: no formula, no physics. Inconsistent DTOs (fields of another variant
//! set, wrong number of B6 positions) are reported as `Err(String)`.

use jouleon_core::losses::{FreewheelData, FreewheelKind, TurnOnBasis, TurnOnEnergy};
use jouleon_core::thermal::{Cauer, CauerElement, Foster, FosterElement};
use jouleon_core::topology::{B6OperatingPoint, HalfBridgeOperatingPoint};
use jouleon_io::{
    BuckPoint, DeviceToAmbient, HeatsinkMount, JunctionCase, PartKind, PartRef, Project,
    ProjectDocument, ProjectResult, Simulation, Study, TemplateGroup, TemplateInfo,
    TemplateTopology, ThermalSetup, UnitSystem,
};

use crate::api::{
    B6StudyDto, BuckStudyDto, CauerElementDto, CircuitStudyDto, DeviceKind, DeviceLoss,
    FosterElementDto, FreewheelDto, FreewheelKindDto, HalfBridgeStudyDto, JunctionCaseDto,
    LossBalance, PartDto, ProjectDto, RecoveryPlace, StudyDto, SweepParam, TemplateChoiceDto,
    TemplateChoiceValueDto, TemplateGroupDto, TemplateInfoDto, TemplateParameterDto,
    TemplatePartsDto, TemplateRoleDto, TemplateStudyDto, TemplateValueDto, ThermalDeviceDto,
    ThermalDto, ThermalKind, ThermalNetwork, Topology,
};

#[cfg(test)]
mod tests;

/// Position names of the B6 study, in the order of `Study::B6`.
const B6_POSITIONS: [&str; 6] = [
    "a_upper", "a_lower", "b_upper", "b_lower", "c_upper", "c_lower",
];

fn kind_to_io(k: DeviceKind) -> PartKind {
    match k {
        DeviceKind::Mosfet => PartKind::Mosfet,
        DeviceKind::Igbt => PartKind::Igbt,
        DeviceKind::Diode => PartKind::Diode,
        DeviceKind::Thyristor => PartKind::Thyristor,
    }
}

fn kind_from_io(k: PartKind) -> DeviceKind {
    match k {
        PartKind::Mosfet => DeviceKind::Mosfet,
        PartKind::Igbt => DeviceKind::Igbt,
        PartKind::Diode => DeviceKind::Diode,
        PartKind::Thyristor => DeviceKind::Thyristor,
    }
}

fn jc_to_io(k: usize, jc: &JunctionCaseDto) -> Result<JunctionCase, String> {
    match jc.network {
        ThermalNetwork::Foster if jc.cauer.is_empty() => Ok(JunctionCase::Foster(Foster {
            elements: jc
                .foster
                .iter()
                .map(|e| FosterElement { r: e.r, tau: e.tau })
                .collect(),
        })),
        ThermalNetwork::Cauer if jc.foster.is_empty() => Ok(JunctionCase::Cauer(Cauer {
            elements: jc
                .cauer
                .iter()
                .map(|e| CauerElement { r: e.r, c: e.c })
                .collect(),
        })),
        n => Err(format!(
            "thermal.devices[{k}].junction_case: network is {n:?} but elements of the other \
             network are set"
        )),
    }
}

fn jc_from_io(jc: &JunctionCase) -> JunctionCaseDto {
    match jc {
        JunctionCase::Foster(f) => JunctionCaseDto {
            network: ThermalNetwork::Foster,
            foster: f
                .elements
                .iter()
                .map(|e| FosterElementDto { r: e.r, tau: e.tau })
                .collect(),
            cauer: vec![],
        },
        JunctionCase::Cauer(c) => JunctionCaseDto {
            network: ThermalNetwork::Cauer,
            foster: vec![],
            cauer: c
                .elements
                .iter()
                .map(|e| CauerElementDto { r: e.r, c: e.c })
                .collect(),
        },
    }
}

/// The registry template of a DTO topology; `None` for [`Topology::Circuit`].
pub(crate) fn template_topology(t: Topology) -> Option<TemplateTopology> {
    Some(match t {
        Topology::Buck => TemplateTopology::Buck,
        Topology::HalfBridge => TemplateTopology::HalfBridge,
        Topology::B6 => TemplateTopology::B6,
        Topology::Boost => TemplateTopology::Boost,
        Topology::Dab => TemplateTopology::Dab,
        Topology::FullBridge => TemplateTopology::FullBridge,
        Topology::Flyback => TemplateTopology::Flyback,
        Topology::PushPull => TemplateTopology::PushPull,
        Topology::Cllc => TemplateTopology::Cllc,
        Topology::BidirectionalCll => TemplateTopology::BidirectionalCll,
        Topology::Circuit => return None,
    })
}

/// The DTO topology of a registry template.
pub(crate) fn topology_of(t: TemplateTopology) -> Topology {
    match t {
        TemplateTopology::Buck => Topology::Buck,
        TemplateTopology::HalfBridge => Topology::HalfBridge,
        TemplateTopology::B6 => Topology::B6,
        TemplateTopology::Boost => Topology::Boost,
        TemplateTopology::Dab => Topology::Dab,
        TemplateTopology::FullBridge => Topology::FullBridge,
        TemplateTopology::Flyback => Topology::Flyback,
        TemplateTopology::PushPull => Topology::PushPull,
        TemplateTopology::Cllc => Topology::Cllc,
        TemplateTopology::BidirectionalCll => Topology::BidirectionalCll,
    }
}

/// Whether the template of `t` has a filter inductor (`jouleon_io::Study::inductor_slot`).
pub(crate) fn has_inductor(t: Topology) -> bool {
    template_topology(t).is_some_and(|t| {
        jouleon_io::template_default_project(t)
            .study
            .inductor_slot()
            .is_some()
    })
}

/// Whether the template of `t` has an output capacitor (`jouleon_io::study_capacitor_current`).
pub(crate) fn has_output_capacitor(t: Topology) -> bool {
    template_topology(t).is_some_and(|t| {
        matches!(
            jouleon_io::study_capacitor_current(&jouleon_io::template_default_project(t)),
            Ok(Some(_))
        )
    })
}

/// `true` for the v2.3.0 templates, which the DTO carries generically ([`TemplateStudyDto`]).
fn is_generic(t: Topology) -> bool {
    !matches!(
        t,
        Topology::Buck | Topology::HalfBridge | Topology::B6 | Topology::Circuit
    )
}

/// Registry entry → DTO.
pub(crate) fn template_info_dto(info: &TemplateInfo) -> TemplateInfoDto {
    TemplateInfoDto {
        topology: topology_of(info.topology),
        key: info.key.into(),
        group: match info.group {
            TemplateGroup::NonIsolated => TemplateGroupDto::NonIsolated,
            TemplateGroup::Isolated => TemplateGroupDto::Isolated,
            TemplateGroup::Resonant => TemplateGroupDto::Resonant,
            TemplateGroup::Inverter => TemplateGroupDto::Inverter,
        },
        label_key: info.label_key.into(),
        group_label_key: info.group.label_key().into(),
        default_name: info.default_name.into(),
        implemented: info.implemented,
        task: info.task.map(str::to_string),
        modes: info
            .modes
            .iter()
            .map(|m| crate::sim::mode_from_io(*m))
            .collect(),
        parameters: info
            .parameters
            .iter()
            .map(|p| TemplateParameterDto {
                key: p.key.into(),
                symbol: p.symbol.into(),
                unit: p.unit.into(),
                min: p.min,
                min_inclusive: p.min_inclusive,
                max: p.max,
                max_inclusive: p.max_inclusive,
                default_value: p.default,
                optional: p.optional,
                label_key: p.label_key.into(),
                parameter: p.parameter.map(crate::params::param_from_io),
                choices: p
                    .choices
                    .iter()
                    .map(|c| TemplateChoiceDto {
                        key: c.key.into(),
                        label_key: c.label_key.into(),
                    })
                    .collect(),
                default_choice: p.default_choice.map(str::to_string),
            })
            .collect(),
        roles: info
            .roles
            .iter()
            .map(|r| TemplateRoleDto {
                key: r.key.into(),
                positions: r.positions.iter().map(|p| p.to_string()).collect(),
                count: r.count() as u32,
                kinds: r.kinds.iter().map(|k| kind_from_io(*k)).collect(),
                default_library_id: r.default_library_id.into(),
                label_key: r.label_key.into(),
            })
            .collect(),
    }
}

/// A v2.3.0 template study from its generic DTO: the registry defaults with the DTO's
/// values and parts applied (`jouleon_io::set_template_value` / `set_template_parts`).
fn template_to_io(t: TemplateTopology, d: &TemplateStudyDto) -> Result<Study, String> {
    let mut study = jouleon_io::template_default_study(t);
    for v in &d.values {
        jouleon_io::set_template_value(&mut study, &v.key, v.value).map_err(|e| e.to_string())?;
    }
    for c in &d.choices {
        jouleon_io::set_template_choice(&mut study, &c.key, &c.choice)
            .map_err(|e| e.to_string())?;
    }
    for r in &d.parts {
        jouleon_io::set_template_parts(&mut study, &r.role, r.parts.clone())
            .map_err(|e| e.to_string())?;
    }
    Ok(study)
}

/// The generic DTO of a template study (every registry value and role).
fn template_from_io(study: &Study) -> TemplateStudyDto {
    TemplateStudyDto {
        values: jouleon_io::template_values(study)
            .into_iter()
            .map(|(key, value)| TemplateValueDto {
                key: key.into(),
                value,
            })
            .collect(),
        choices: jouleon_io::template_choices(study)
            .into_iter()
            .map(|(key, choice)| TemplateChoiceValueDto {
                key: key.into(),
                choice: choice.into(),
            })
            .collect(),
        parts: jouleon_io::template_parts(study)
            .into_iter()
            .map(|(role, parts)| TemplatePartsDto {
                role: role.into(),
                parts,
            })
            .collect(),
    }
}

fn six(field: &str, ids: &[String]) -> Result<[String; 6], String> {
    <[String; 6]>::try_from(ids.to_vec())
        .map_err(|v| format!("{field} needs exactly 6 part ids, got {}", v.len()))
}

/// DTO → `jouleon_io::Project`. Checks only the consistency of the DTO variants; the
/// structural checks are `Project::validate`.
pub(crate) fn to_project(d: &ProjectDto) -> Result<Project, String> {
    let parts = d
        .parts
        .iter()
        .map(|p| PartRef {
            id: p.id.clone(),
            library_id: p.library_id.clone(),
            kind: kind_to_io(p.kind),
        })
        .collect();
    let jcs = d
        .thermal
        .devices
        .iter()
        .enumerate()
        .map(|(k, dev)| {
            dev.junction_case
                .as_ref()
                .map(|j| jc_to_io(k, j))
                .transpose()
        })
        .collect::<Result<Vec<_>, _>>()?;
    let devs = d.thermal.devices.iter().zip(jcs);
    let thermal = match (d.thermal.kind, d.thermal.r_sink_ambient) {
        (ThermalKind::PerDevice, None) => ThermalSetup::PerDevice {
            t_ambient: d.thermal.t_ambient,
            devices: devs
                .map(|(dev, jc)| DeviceToAmbient {
                    part: dev.part.clone(),
                    r_case_ambient: dev.r_th,
                    junction_case: jc,
                })
                .collect(),
        },
        (ThermalKind::SharedHeatsink, Some(r_sink_ambient)) => ThermalSetup::SharedHeatsink {
            t_ambient: d.thermal.t_ambient,
            r_sink_ambient,
            devices: devs
                .map(|(dev, jc)| HeatsinkMount {
                    part: dev.part.clone(),
                    r_case_sink: dev.r_th,
                    junction_case: jc,
                })
                .collect(),
        },
        (ThermalKind::PerDevice, Some(_)) => {
            return Err("thermal: r_sink_ambient must be empty for per-device paths".into())
        }
        (ThermalKind::SharedHeatsink, None) => {
            return Err("thermal: a shared heat sink needs r_sink_ambient".into())
        }
    };
    let s = &d.study;
    if (s.topology == Topology::Circuit) != s.circuit.is_some()
        || is_generic(s.topology) != s.template.is_some()
    {
        return Err(format!(
            "study: topology is {:?}, so exactly the matching study field must be set",
            s.topology
        ));
    }
    if s.topology == Topology::Circuit && s.schematic.is_some() {
        return Err(
            "study.schematic: an own-circuit study keeps its schematic in study.circuit".into(),
        );
    }
    let mut study = match (s.topology, &s.buck, &s.half_bridge, &s.b6) {
        (t, None, None, None) if is_generic(t) => {
            let tpl = s.template.as_ref().ok_or("study.template is missing")?;
            let t = template_topology(t).ok_or("study: no template topology")?;
            template_to_io(t, tpl)?
        }
        (Topology::Circuit, None, None, None) => {
            let c = s.circuit.as_ref().ok_or("study.circuit is missing")?;
            Study::Circuit {
                schematic: crate::schematic::to_io(&c.schematic)?,
                analysis: crate::schematic::analysis_to_io(&c.analysis)?,
                junction_temperature: c.junction_temperature,
            }
        }
        (Topology::Buck, Some(b), None, None) => Study::Buck {
            operating_point: BuckPoint {
                v_in: b.v_in,
                v_out: b.v_out,
                i_out: b.i_out,
                i_ripple: if b.l.is_some() {
                    None
                } else {
                    Some(b.i_ripple)
                },
                l: b.l,
                f_sw: b.f_sw,
            },
            high_side: b.high_side.clone(),
            low_side: b.low_side.clone(),
            inductor: None,
            schematic: None,
        },
        (Topology::HalfBridge, None, Some(h), None) => Study::HalfBridge {
            operating_point: HalfBridgeOperatingPoint {
                v_dc: h.v_dc,
                v_out: h.v_out,
                i_l_avg: h.i_l_avg,
                i_ripple: h.i_ripple,
                f_sw: h.f_sw,
            },
            high_side: h.high_side.clone(),
            low_side: h.low_side.clone(),
            inductor: None,
            schematic: None,
        },
        (Topology::B6, None, None, Some(b)) => Study::B6 {
            operating_point: B6OperatingPoint {
                v_dc: b.v_dc,
                i_peak: b.i_peak,
                m: b.m,
                cos_phi: b.cos_phi,
                f_sw: b.f_sw,
            },
            igbts: six("study.igbts", &b.igbts)?,
            diodes: six("study.diodes", &b.diodes)?,
            schematic: None,
        },
        (t, ..) => {
            return Err(format!(
                "study: topology is {t:?}, so exactly the matching study field must be set"
            ))
        }
    };
    if let (Some(slot), Some(sch)) = (study.template_schematic_mut(), &s.schematic) {
        *slot = Some(crate::schematic::to_io(sch)?);
    }
    if let Some(l) = &s.inductor {
        *study
            .inductor_slot()
            .ok_or_else(|| format!("study.inductor: {:?} has no filter inductor", s.topology))? =
            Some(crate::inductor::to_io(l)?);
    }
    Ok(Project {
        name: d.name.clone(),
        units: UnitSystem::Si,
        parts,
        thermal,
        study,
        // The DTO has no simulation section; `ProjectFileDto` carries it (format-4 split view).
        simulation: Simulation::default(),
        load_profile: d
            .load_profile
            .as_ref()
            .map(crate::mission::profile_to_io)
            .transpose()?,
        optimizer: d.optimizer.as_ref().map(crate::optimizer::settings_to_io),
        transformer: d
            .transformer
            .as_ref()
            .map(crate::transformer::to_io)
            .transpose()?,
        sweep: d.sweep.as_ref().map(crate::optimizer::sweep_to_io),
    })
}

/// DTO → `jouleon_io::ProjectDocument` (analytic mode; [`crate::sim::to_document`] adds the
/// simulation section): [`to_project`] plus the embedded components.
pub(crate) fn to_document(d: &ProjectDto) -> Result<ProjectDocument, String> {
    Ok(ProjectDocument {
        project: to_project(d)?,
        components: crate::components::to_io(&d.components_json)?,
    })
}

/// `jouleon_io::ProjectDocument` → DTO (drops `project.simulation`; lossless otherwise).
pub(crate) fn from_document(doc: &ProjectDocument) -> Result<ProjectDto, String> {
    Ok(ProjectDto {
        components_json: crate::components::from_io(&doc.components)?,
        ..from_project(&doc.project)
    })
}

/// `jouleon_io::Project` → DTO without embedded components (lossless: `to_project(&from_project(p)) == Ok(p)`).
pub(crate) fn from_project(p: &Project) -> ProjectDto {
    let thermal = match &p.thermal {
        ThermalSetup::PerDevice { t_ambient, devices } => ThermalDto {
            kind: ThermalKind::PerDevice,
            t_ambient: *t_ambient,
            r_sink_ambient: None,
            devices: devices
                .iter()
                .map(|d| ThermalDeviceDto {
                    part: d.part.clone(),
                    r_th: d.r_case_ambient,
                    junction_case: d.junction_case.as_ref().map(jc_from_io),
                })
                .collect(),
        },
        ThermalSetup::SharedHeatsink {
            t_ambient,
            r_sink_ambient,
            devices,
        } => ThermalDto {
            kind: ThermalKind::SharedHeatsink,
            t_ambient: *t_ambient,
            r_sink_ambient: Some(*r_sink_ambient),
            devices: devices
                .iter()
                .map(|d| ThermalDeviceDto {
                    part: d.part.clone(),
                    r_th: d.r_case_sink,
                    junction_case: d.junction_case.as_ref().map(jc_from_io),
                })
                .collect(),
        },
    };
    let empty = |topology| StudyDto {
        topology,
        buck: None,
        half_bridge: None,
        b6: None,
        circuit: None,
        template: None,
        inductor: p.study.inductor().map(crate::inductor::from_io),
        schematic: p.study.template_schematic().map(crate::schematic::from_io),
    };
    let study = match &p.study {
        Study::Buck {
            operating_point: op,
            high_side,
            low_side,
            ..
        } => StudyDto {
            buck: Some(BuckStudyDto {
                v_in: op.v_in,
                v_out: op.v_out,
                i_out: op.i_out,
                // With only L the core's ripple of that L, for display.
                i_ripple: op.i_ripple.unwrap_or_else(|| {
                    op.operating_point().map(|o| o.i_ripple).unwrap_or(f64::NAN)
                }),
                l: op.l,
                f_sw: op.f_sw,
                high_side: high_side.clone(),
                low_side: low_side.clone(),
            }),
            ..empty(Topology::Buck)
        },
        Study::HalfBridge {
            operating_point: op,
            high_side,
            low_side,
            ..
        } => StudyDto {
            half_bridge: Some(HalfBridgeStudyDto {
                v_dc: op.v_dc,
                v_out: op.v_out,
                i_l_avg: op.i_l_avg,
                i_ripple: op.i_ripple,
                f_sw: op.f_sw,
                high_side: high_side.clone(),
                low_side: low_side.clone(),
            }),
            ..empty(Topology::HalfBridge)
        },
        Study::B6 {
            operating_point: op,
            igbts,
            diodes,
            ..
        } => StudyDto {
            b6: Some(B6StudyDto {
                v_dc: op.v_dc,
                i_peak: op.i_peak,
                m: op.m,
                cos_phi: op.cos_phi,
                f_sw: op.f_sw,
                igbts: igbts.to_vec(),
                diodes: diodes.to_vec(),
            }),
            ..empty(Topology::B6)
        },
        Study::Circuit {
            schematic,
            analysis,
            junction_temperature,
        } => StudyDto {
            circuit: Some(CircuitStudyDto {
                schematic: crate::schematic::from_io(schematic),
                analysis: crate::schematic::analysis_from_io(analysis),
                junction_temperature: *junction_temperature,
            }),
            ..empty(Topology::Circuit)
        },
        study => {
            let t = TemplateTopology::of(study).map_or(Topology::Circuit, topology_of);
            StudyDto {
                template: Some(template_from_io(study)),
                ..empty(t)
            }
        }
    };
    ProjectDto {
        components_json: String::new(),
        name: p.name.clone(),
        parts: p
            .parts
            .iter()
            .map(|r| PartDto {
                id: r.id.clone(),
                library_id: r.library_id.clone(),
                kind: kind_from_io(r.kind),
            })
            .collect(),
        thermal,
        study,
        load_profile: p.load_profile.as_ref().map(crate::mission::profile_from_io),
        optimizer: p.optimizer.as_ref().map(crate::optimizer::settings_from_io),
        transformer: p.transformer.as_ref().map(crate::transformer::from_io),
        sweep: p.sweep.as_ref().map(crate::optimizer::sweep_from_io),
    }
}

/// Role names of the study's devices, in the order of `ProjectResult::devices`.
fn roles(study: &Study) -> Vec<String> {
    match study {
        Study::Buck { .. } | Study::HalfBridge { .. } => {
            vec!["high_side".into(), "low_side".into()]
        }
        Study::B6 { .. } => B6_POSITIONS
            .iter()
            .map(|p| format!("igbt_{p}"))
            .chain(B6_POSITIONS.iter().map(|p| format!("diode_{p}")))
            .collect(),
        Study::Circuit { .. } => Vec::new(),
        // The v2.3.0 templates: `<role>` or `<role>_<position>` in registry order.
        study => TemplateTopology::of(study)
            .map(|t| {
                t.info()
                    .roles
                    .iter()
                    .flat_map(|r| r.default_part_ids())
                    .collect()
            })
            .unwrap_or_default(),
    }
}

/// Where the recovery of a device is counted: `reverse_recovery` in W, the turn-on basis of the core and whether the
/// part has no recovery.
pub(crate) fn recovery_place(
    reverse_recovery: f64,
    turn_on: Option<TurnOnBasis>,
    recovery_free: bool,
) -> RecoveryPlace {
    use TurnOnBasis::*;
    match turn_on {
        _ if reverse_recovery > 0.0 => RecoveryPlace::OwnValue,
        Some(NoRecovery) => RecoveryPlace::Absent,
        Some(IncludesRecovery | NotStated | TooHigh) => RecoveryPlace::InSwitching,
        Some(TooLow) => RecoveryPlace::NotCounted,
        Some(MaybeTooHigh | MaybeTooLow) => RecoveryPlace::Unknown,
        None if recovery_free => RecoveryPlace::Absent,
        None => RecoveryPlace::OwnValue,
    }
}

/// The freewheeling data of an import dialog for the library record.
pub(crate) fn freewheel(f: &FreewheelDto) -> FreewheelData {
    FreewheelData {
        e_on_diode: f.e_on_diode.map(|k| match k {
            FreewheelKindDto::WithRecovery => FreewheelKind::WithRecovery,
            FreewheelKindDto::WithoutRecovery => FreewheelKind::WithoutRecovery,
        }),
        e_on_other: f.e_on_other.map(|e_ref| TurnOnEnergy { e_ref, tc: 0.0 }),
        recovery_free: f.recovery_free,
    }
}

/// `jouleon_io::ProjectResult` → [`LossBalance`], adding role, kind and library id of each
/// placement. `total_w` of a device is the sum of its three reported components.
pub(crate) fn balance(p: &Project, r: ProjectResult) -> LossBalance {
    let devices = r
        .devices
        .into_iter()
        .zip(roles(&p.study))
        .map(|(d, role)| {
            let part = p.part(&d.part);
            DeviceLoss {
                kind: part.map_or(DeviceKind::Mosfet, |q| kind_from_io(q.kind)),
                library_id: part.map(|q| q.library_id.clone()).unwrap_or_default(),
                total_w: d.conduction + d.switching + d.reverse_recovery,
                id: d.part,
                role,
                conduction_w: d.conduction,
                switching_w: d.switching,
                reverse_recovery_w: d.reverse_recovery,
                recovery: recovery_place(d.reverse_recovery, d.turn_on, d.recovery_free),
                t_j: d.t_j,
                t_j_max: d.t_j_max,
            }
        })
        .collect();
    LossBalance {
        devices,
        total_w: r.total_loss,
        t_sink: r.t_sink,
        efficiency: r.efficiency,
        inductor: r.inductor.as_ref().map(crate::inductor::loss),
        clamp_w: r.clamp_loss,
        capacitor: r.capacitor.map(|c| crate::api::CapacitorLoss {
            i_rms: c.i_rms,
            esr_w: c.p_esr,
            v_ripple: c.v_ripple,
        }),
        warnings: r
            .warnings
            .iter()
            .map(jouleon_io::loss_warning_message)
            .collect(),
    }
}

/// Copy of `p` with the field selected by `param` set to `value`
/// (`jouleon_io::with_parameter`, the one mapping shared with the optimizer and the AI tools).
pub(crate) fn with_param(p: &Project, param: SweepParam, value: f64) -> Result<Project, String> {
    jouleon_io::with_parameter(p, sweep_param_to_io(param), value).map_err(|e| e.to_string())
}

/// [`SweepParam`] → `jouleon_io::ProjectParameter`.
pub(crate) fn sweep_param_to_io(param: SweepParam) -> jouleon_io::ProjectParameter {
    use jouleon_io::ProjectParameter as P;
    match param {
        SweepParam::LoadCurrent => P::LoadCurrent,
        SweepParam::SwitchingFrequency => P::SwitchingFrequency,
        SweepParam::InputVoltage => P::InputVoltage,
        SweepParam::OutputVoltage => P::OutputVoltage,
        SweepParam::RippleCurrent => P::RippleCurrent,
        SweepParam::ModulationIndex => P::ModulationIndex,
        SweepParam::PowerFactor => P::PowerFactor,
        SweepParam::AmbientTemperature => P::AmbientTemperature,
        SweepParam::PhaseShift => P::PhaseShift,
        SweepParam::TurnsRatio => P::TurnsRatio,
        SweepParam::SeriesInductance => P::SeriesInductance,
        SweepParam::MagnetizingInductance => P::MagnetizingInductance,
        SweepParam::ResonantCapacitance => P::ResonantCapacitance,
    }
}

/// Default project of a topology ([`default_project_without_schematic`]) with the stored
/// schematic of its template (format v11) where the template has a layout; the templates
/// without one keep `schematic: None`.
pub(crate) fn default_project(topology: Topology) -> Project {
    let mut p = default_project_without_schematic(topology);
    // Unsupported (no layout yet) is the only expected error for a default operating point.
    let _ = p.refresh_template_schematic(&jouleon_library::Library::default());
    p
}

/// Default project of a topology: the one of the template registry of `jouleon-io`, which a command
/// and the assistant start from as well.
fn default_project_without_schematic(topology: Topology) -> Project {
    match topology {
        Topology::Buck => jouleon_io::template_default_project(TemplateTopology::Buck),
        Topology::HalfBridge => jouleon_io::template_default_project(TemplateTopology::HalfBridge),
        Topology::B6 => jouleon_io::template_default_project(TemplateTopology::B6),
        Topology::Boost => jouleon_io::template_default_project(TemplateTopology::Boost),
        Topology::Dab => jouleon_io::template_default_project(TemplateTopology::Dab),
        Topology::FullBridge => jouleon_io::template_default_project(TemplateTopology::FullBridge),
        Topology::Flyback => jouleon_io::template_default_project(TemplateTopology::Flyback),
        Topology::PushPull => jouleon_io::template_default_project(TemplateTopology::PushPull),
        Topology::Cllc => jouleon_io::template_default_project(TemplateTopology::Cllc),
        Topology::BidirectionalCll => {
            jouleon_io::template_default_project(TemplateTopology::BidirectionalCll)
        }
        Topology::Circuit => Project {
            name: "Eigene Schaltung".into(),
            units: UnitSystem::Si,
            parts: Vec::new(),
            thermal: ThermalSetup::PerDevice {
                t_ambient: 25.0,
                devices: Vec::new(),
            },
            study: Study::Circuit {
                schematic: jouleon_io::schematic::Schematic::default(),
                analysis: jouleon_io::CircuitAnalysis::default(),
                junction_temperature: None,
            },
            simulation: Simulation::default(),
            load_profile: None,
            optimizer: None,
            transformer: None,
            sweep: None,
        },
    }
}

#[cfg(test)]
mod recovery_tests {
    use super::*;

    /// A value of its own always counts; else the turn-on energy of the position decides, then the part.
    #[test]
    fn recovery_is_counted_in_one_place() {
        use RecoveryPlace::*;
        for (watts, turn_on, free, want) in [
            (2.0, Some(TurnOnBasis::IncludesRecovery), false, OwnValue),
            (0.0, Some(TurnOnBasis::IncludesRecovery), false, InSwitching),
            (0.0, Some(TurnOnBasis::TooHigh), true, InSwitching),
            (0.0, Some(TurnOnBasis::NoRecovery), false, Absent),
            (0.0, Some(TurnOnBasis::NotStated), false, InSwitching),
            (0.0, Some(TurnOnBasis::TooLow), false, NotCounted),
            (0.0, Some(TurnOnBasis::MaybeTooLow), false, Unknown),
            (0.0, Some(TurnOnBasis::MaybeTooHigh), false, Unknown),
            (0.0, None, true, Absent),
            (0.0, None, false, OwnValue),
        ] {
            assert_eq!(recovery_place(watts, turn_on, free), want);
        }
    }
}
