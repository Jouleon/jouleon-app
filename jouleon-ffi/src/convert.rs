//! Mapping between the project DTOs of [`crate::api`] and `jouleon_io::Project`.
//!
//! Pure data mapping: no formula, no physics. Inconsistent DTOs (fields of another variant
//! set, wrong number of B6 positions) are reported as `Err(String)`.

use jouleon_core::thermal::{Cauer, CauerElement, Foster, FosterElement};
use jouleon_core::topology::{B6OperatingPoint, BuckOperatingPoint, HalfBridgeOperatingPoint};
use jouleon_io::{
    BuckPoint, DeviceToAmbient, HeatsinkMount, JunctionCase, PartKind, PartRef, Project,
    ProjectDocument, ProjectResult, Simulation, Study, ThermalSetup, UnitSystem,
};

use crate::api::{
    B6StudyDto, BuckStudyDto, CauerElementDto, CircuitStudyDto, DeviceKind, DeviceLoss,
    FosterElementDto, HalfBridgeStudyDto, JunctionCaseDto, LossBalance, PartDto, ProjectDto,
    StudyDto, SweepParam, ThermalDeviceDto, ThermalDto, ThermalKind, ThermalNetwork, Topology,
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
    }
}

fn kind_from_io(k: PartKind) -> DeviceKind {
    match k {
        PartKind::Mosfet => DeviceKind::Mosfet,
        PartKind::Igbt => DeviceKind::Igbt,
        PartKind::Diode => DeviceKind::Diode,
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
    if (s.topology == Topology::Circuit) != s.circuit.is_some() {
        return Err(format!(
            "study: topology is {:?}, so exactly the matching study field must be set",
            s.topology
        ));
    }
    let study = match (s.topology, &s.buck, &s.half_bridge, &s.b6) {
        (Topology::Circuit, None, None, None) => {
            let c = s.circuit.as_ref().ok_or("study.circuit is missing")?;
            Study::Circuit {
                schematic: crate::schematic::to_io(&c.schematic)?,
                analysis: crate::schematic::analysis_to_io(&c.analysis),
                junction_temperature: c.junction_temperature,
                sweep: c.sweep.as_ref().map(|w| jouleon_io::CircuitSweep {
                    symbol: w.symbol.clone(),
                    parameter: w.parameter.clone(),
                    values: w.values.clone(),
                }),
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
            inductor: b
                .inductor
                .as_ref()
                .map(crate::inductor::to_io)
                .transpose()?,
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
        },
        (t, ..) => {
            return Err(format!(
                "study: topology is {t:?}, so exactly the matching study field must be set"
            ))
        }
    };
    Ok(Project {
        name: d.name.clone(),
        units: UnitSystem::Si,
        parts,
        thermal,
        study,
        // The DTO has no simulation section; `ProjectFileDto` carries it (format-4 split view).
        simulation: Simulation::default(),
        load_profile: d.load_profile.as_ref().map(crate::mission::profile_to_io),
        optimizer: d.optimizer.as_ref().map(crate::optimizer::settings_to_io),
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
    };
    let study = match &p.study {
        Study::Buck {
            operating_point: op,
            high_side,
            low_side,
            inductor,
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
                inductor: inductor.as_ref().map(crate::inductor::from_io),
            }),
            ..empty(Topology::Buck)
        },
        Study::HalfBridge {
            operating_point: op,
            high_side,
            low_side,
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
            sweep,
        } => StudyDto {
            circuit: Some(CircuitStudyDto {
                schematic: crate::schematic::from_io(schematic),
                analysis: crate::schematic::analysis_from_io(analysis),
                junction_temperature: *junction_temperature,
                sweep: sweep.as_ref().map(|w| crate::api::CircuitSweepDto {
                    symbol: w.symbol.clone(),
                    parameter: w.parameter.clone(),
                    values: w.values.clone(),
                }),
            }),
            ..empty(Topology::Circuit)
        },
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
                t_j: d.t_j,
            }
        })
        .collect();
    LossBalance {
        devices,
        total_w: r.total_loss,
        t_sink: r.t_sink,
        efficiency: r.efficiency,
        inductor: r.inductor.as_ref().map(crate::inductor::loss),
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
    use jouleon_io::ProjectParameter as P;
    let param = match param {
        SweepParam::LoadCurrent => P::LoadCurrent,
        SweepParam::SwitchingFrequency => P::SwitchingFrequency,
        SweepParam::InputVoltage => P::InputVoltage,
        SweepParam::OutputVoltage => P::OutputVoltage,
        SweepParam::RippleCurrent => P::RippleCurrent,
        SweepParam::ModulationIndex => P::ModulationIndex,
        SweepParam::PowerFactor => P::PowerFactor,
        SweepParam::AmbientTemperature => P::AmbientTemperature,
    };
    jouleon_io::with_parameter(p, param, value).map_err(|e| e.to_string())
}

fn part(id: &str, library_id: &str, kind: PartKind) -> PartRef {
    PartRef {
        id: id.into(),
        library_id: library_id.into(),
        kind,
    }
}

/// Default project of a topology: the values of the v3 example files in
/// `crates/jouleon-io/tests/data/` (the reference cases named in their titles).
pub(crate) fn default_project(topology: Topology) -> Project {
    let per_device = |r_case_ambient: f64| ThermalSetup::PerDevice {
        t_ambient: 40.0,
        devices: ["high_side", "low_side"]
            .into_iter()
            .map(|p| DeviceToAmbient {
                part: p.into(),
                r_case_ambient,
                junction_case: None,
            })
            .collect(),
    };
    let mosfet_pair = |lib: &str| {
        vec![
            part("high_side", lib, PartKind::Mosfet),
            part("low_side", lib, PartKind::Mosfet),
        ]
    };
    match topology {
        Topology::Buck => Project {
            name: "Buck 48→12 V, 20 A".into(),
            units: UnitSystem::Si,
            parts: mosfet_pair("example-si-100v"),
            thermal: per_device(2.0),
            study: Study::Buck {
                operating_point: BuckOperatingPoint {
                    v_in: 48.0,
                    v_out: 12.0,
                    i_out: 20.0,
                    i_ripple: 4.0,
                    f_sw: 200e3,
                }
                .into(),
                high_side: "high_side".into(),
                low_side: "low_side".into(),
                inductor: None,
            },
            simulation: Simulation::default(),
            load_profile: None,
            optimizer: None,
        },
        Topology::HalfBridge => Project {
            name: "Half bridge 800 V, D = 0.5".into(),
            units: UnitSystem::Si,
            parts: mosfet_pair("example-sic-1200v"),
            thermal: per_device(1.0),
            study: Study::HalfBridge {
                operating_point: HalfBridgeOperatingPoint {
                    v_dc: 800.0,
                    v_out: 400.0,
                    i_l_avg: 20.0,
                    i_ripple: 8.0,
                    f_sw: 50e3,
                },
                high_side: "high_side".into(),
                low_side: "low_side".into(),
            },
            simulation: Simulation::default(),
            load_profile: None,
            optimizer: None,
        },
        Topology::B6 => {
            let igbts = B6_POSITIONS.map(|p| format!("igbt_{p}"));
            let diodes = B6_POSITIONS.map(|p| format!("diode_{p}"));
            let lib = "example-igbt-1200v";
            let mount = |id: &String, r: f64| HeatsinkMount {
                part: id.clone(),
                r_case_sink: 0.05,
                junction_case: Some(JunctionCase::Foster(Foster {
                    elements: vec![FosterElement { r, tau: 1.0 }],
                })),
            };
            Project {
                name: "B6 600 V, 100 A peak, shared heat sink".into(),
                units: UnitSystem::Si,
                parts: igbts
                    .iter()
                    .map(|id| part(id, lib, PartKind::Igbt))
                    .chain(diodes.iter().map(|id| part(id, lib, PartKind::Diode)))
                    .collect(),
                thermal: ThermalSetup::SharedHeatsink {
                    t_ambient: 40.0,
                    r_sink_ambient: 0.05,
                    devices: igbts
                        .iter()
                        .map(|id| mount(id, 0.2))
                        .chain(diodes.iter().map(|id| mount(id, 0.35)))
                        .collect(),
                },
                study: Study::B6 {
                    operating_point: B6OperatingPoint {
                        v_dc: 600.0,
                        i_peak: 100.0,
                        m: 0.9,
                        cos_phi: 0.85,
                        f_sw: 10e3,
                    },
                    igbts,
                    diodes,
                },
                simulation: Simulation::default(),
                load_profile: None,
                optimizer: None,
            }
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
                sweep: None,
            },
            simulation: Simulation::default(),
            load_profile: None,
            optimizer: None,
        },
    }
}
