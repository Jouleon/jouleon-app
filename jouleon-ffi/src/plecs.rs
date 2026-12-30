//! Import of a PLECS thermal model (.xml) into the user library: file → operating point chosen by
//! the user, with the values of the file there → library record.
//!
//! This module is a `rust_input` of `flutter_rust_bridge` (see `app/flutter_rust_bridge.yaml`);
//! the generated Dart code lives in `app/lib/src/rust/plecs.dart`. Pure mapping onto
//! `jouleon_io::plecs`, which reads the file and evaluates its tables and formulas. The bridge
//! keeps no state: every call gets the file (some 10 kB) again.

use jouleon_io::plecs::{PlecsConditions, PlecsModel, PlecsRecordInput};

use crate::api::FreewheelDto;

/// A variable of the file, e.g. a gate resistance.
#[derive(Debug, Clone, PartialEq)]
pub struct PlecsVariableDto {
    /// Name in the file, e.g. `Rgon`.
    pub name: String,
    /// Description of the file, usually with the unit.
    pub description: String,
    /// Default value in the unit of the description.
    pub default_value: f64,
    /// Smallest value, if the file has one.
    pub min: Option<f64>,
    /// Largest value, if the file has one.
    pub max: Option<f64>,
}

/// What the file describes, with a proposed operating point.
#[derive(Debug, Clone, PartialEq)]
pub struct PlecsModelDto {
    /// Part number as in the file.
    pub part_number: String,
    /// Manufacturer as in the file.
    pub manufacturer: String,
    /// Device type as in the file.
    pub device_type: String,
    /// The device is a MOSFET; only these can be saved.
    pub is_mosfet: bool,
    /// Voltage rating in V, if the file has one.
    pub v_ds_max: Option<f64>,
    /// Highest junction temperature in °C, if the file has one.
    pub t_j_max: Option<f64>,
    /// Thermal resistance junction to case in K/W, if the file has a thermal chain.
    pub r_th_jc: Option<f64>,
    /// The variables of the file.
    pub variables: Vec<PlecsVariableDto>,
    /// Proposed operating point, inside the data of the file.
    pub proposal: PlecsConditionsDto,
    /// Comment of the file, line by line.
    pub comment: Vec<String>,
}

/// Value of one variable.
#[derive(Debug, Clone, PartialEq)]
pub struct PlecsVariableValueDto {
    /// Name in the file.
    pub name: String,
    /// Value in the unit of the description.
    pub value: f64,
}

/// Operating point of the converter.
#[derive(Debug, Clone, PartialEq)]
pub struct PlecsConditionsDto {
    /// Switched current in A.
    pub i: f64,
    /// Switched voltage in V.
    pub v: f64,
    /// Junction temperature in °C.
    pub t_j: f64,
    /// Values of the variables; missing ones have their default.
    pub variables: Vec<PlecsVariableValueDto>,
}

/// Values of the file at an operating point.
#[derive(Debug, Clone, PartialEq)]
pub struct PlecsValuesDto {
    /// Turn-on energy in J.
    pub e_on: Option<f64>,
    /// Turn-off energy in J.
    pub e_off: Option<f64>,
    /// R_DS(on) at the junction temperature in Ω.
    pub r_ds_on: Option<f64>,
    /// R_DS(on) at 25 °C in Ω.
    pub r_ds_on_25: Option<f64>,
    /// Voltage of the body diode in V.
    pub v_diode: Option<f64>,
    /// Why a value is missing.
    pub notes: Vec<String>,
}

/// What the user types for the library record.
#[derive(Debug, Clone, PartialEq)]
pub struct PlecsRecordDto {
    /// Library id (unique, not `example-*`).
    pub id: String,
    /// Description; empty: part number and manufacturer.
    pub description: String,
    /// Technology, e.g. `"SiC MOSFET"`; empty: `"MOSFET"`.
    pub technology: String,
    /// Who checked the values.
    pub reviewer: String,
    /// Revision or date of the file, if known.
    pub revision: Option<String>,
    /// Where the file was obtained, if known.
    pub url: Option<String>,
    /// Voltage rating in V; needed if the file has none.
    pub v_ds_max: Option<f64>,
    /// Freewheeling device of the E_on measurement, which the file does not state.
    pub freewheel: FreewheelDto,
}

fn message(e: impl std::fmt::Display) -> String {
    let text = e.to_string();
    text.trim_start_matches("invalid parameter: ").to_owned()
}

fn model(file: &[u8]) -> Result<PlecsModel, String> {
    PlecsModel::parse(&String::from_utf8_lossy(file)).map_err(message)
}

fn conditions(c: PlecsConditionsDto) -> PlecsConditions {
    let mut out = PlecsConditions::new(c.i, c.v, c.t_j);
    out.variables = c.variables.into_iter().map(|v| (v.name, v.value)).collect();
    out
}

/// Reads a PLECS thermal model. Errors: not such a file, or larger than
/// `jouleon_io::plecs::MAX_PLECS_BYTES`.
#[flutter_rust_bridge::frb(sync)]
pub fn plecs_read(file: Vec<u8>) -> Result<PlecsModelDto, String> {
    let m = model(&file)?;
    let c = m.default_conditions();
    Ok(PlecsModelDto {
        is_mosfet: m.is_mosfet(),
        v_ds_max: m.v_max,
        t_j_max: m.t_j_max,
        r_th_jc: m.z_th_jc.as_ref().map(|z| z.r_th()),
        variables: m
            .variables
            .iter()
            .map(|v| PlecsVariableDto {
                name: v.name.clone(),
                description: v.description.clone(),
                default_value: v.default,
                min: v.min,
                max: v.max,
            })
            .collect(),
        proposal: PlecsConditionsDto {
            i: c.i,
            v: c.v,
            t_j: c.t_j,
            variables: c
                .variables
                .into_iter()
                .map(|(name, value)| PlecsVariableValueDto { name, value })
                .collect(),
        },
        part_number: m.part_number,
        manufacturer: m.manufacturer,
        device_type: m.device_type,
        comment: m.comment,
    })
}

/// The values of the file at an operating point. Errors: outside the data of the file (the
/// message names the axis and its range).
#[flutter_rust_bridge::frb(sync)]
pub fn plecs_values(file: Vec<u8>, at: PlecsConditionsDto) -> Result<PlecsValuesDto, String> {
    let v = model(&file)?.values(&conditions(at)).map_err(message)?;
    Ok(PlecsValuesDto {
        e_on: v.e_on,
        e_off: v.e_off,
        r_ds_on: v.r_on,
        r_ds_on_25: v.r_on_25,
        v_diode: v.v_diode,
        notes: v.notes.into_iter().map(message).collect(),
    })
}

/// Builds the library record at the operating point and adds it to the user library
/// `user_library_json` (`None`: a new one). Returns the new library file text, which the app saves.
/// Errors: not a MOSFET, a value that the file does not have, no reviewer, id already used.
#[flutter_rust_bridge::frb(sync)]
pub fn plecs_save_to_library(
    file: Vec<u8>,
    at: PlecsConditionsDto,
    record: PlecsRecordDto,
    user_library_json: Option<String>,
) -> Result<String, String> {
    let mut input = PlecsRecordInput::new(record.id, record.reviewer);
    input.description = record.description;
    input.technology = record.technology;
    input.revision = record.revision;
    input.url = record.url;
    input.v_ds_max = record.v_ds_max;
    input.freewheel = crate::convert::freewheel(&record.freewheel);
    let part = model(&file)?
        .mosfet_record(&conditions(at), &input)
        .map_err(message)?;
    let id = part.id.clone();
    crate::datasheet::add_to_library(user_library_json.as_deref(), &id, |lib| {
        lib.parts.push(part);
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Own example of `jouleon-io` with round numbers.
    const FILE: &[u8] = include_bytes!("../tests/shared/jouleon-io/data/plecs_example.xml");

    fn at(i: f64, t_j: f64, r_g: f64) -> PlecsConditionsDto {
        PlecsConditionsDto {
            i,
            v: 800.0,
            t_j,
            variables: vec![PlecsVariableValueDto {
                name: "Rgon".into(),
                value: r_g,
            }],
        }
    }

    fn record(id: &str) -> PlecsRecordDto {
        PlecsRecordDto {
            id: id.into(),
            description: String::new(),
            technology: "SiC MOSFET".into(),
            reviewer: "test reviewer".into(),
            revision: None,
            url: None,
            v_ds_max: None,
            freewheel: FreewheelDto {
                e_on_diode: None,
                e_on_other: None,
                recovery_free: false,
            },
        }
    }

    #[test]
    fn reads_part_limits_and_proposal() {
        let m = plecs_read(FILE.to_vec()).unwrap();
        assert_eq!(m.part_number, "example-sic-mosfet");
        assert!(m.is_mosfet);
        assert_eq!((m.v_ds_max, m.t_j_max), (Some(1200.0), Some(175.0)));
        assert!((m.r_th_jc.unwrap() - 0.5).abs() < 1e-9);
        let p = &m.proposal;
        assert_eq!((p.i, p.v, p.t_j), (50.0, 800.0, 25.0));
        assert_eq!(p.variables.len(), 3);
        assert_eq!(m.variables[0].name, "Rgon");
        assert_eq!(m.variables[0].default_value, 4.0);
        assert!(plecs_read(b"%PDF-1.7".to_vec()).is_err());
    }

    #[test]
    fn values_follow_the_operating_point() {
        // By hand from the file: 0.2 mJ · 1.8/1.2 (R_G) · 1.1 (T_j); 2.2 V / 50 A · 1.4.
        let v = plecs_values(FILE.to_vec(), at(50.0, 125.0, 10.0)).unwrap();
        assert!((v.e_on.unwrap() - 0.33e-3).abs() < 1e-12);
        assert!((v.r_ds_on.unwrap() - 0.0616).abs() < 1e-12);
        let e = plecs_values(FILE.to_vec(), at(500.0, 25.0, 4.0)).unwrap_err();
        assert!(
            e.starts_with("PLECS file:") && e.contains("0 to 100"),
            "{e}"
        );
    }

    #[test]
    fn saves_into_the_user_library() {
        let save = |id: &str, lib: Option<String>| {
            plecs_save_to_library(FILE.to_vec(), at(50.0, 125.0, 10.0), record(id), lib)
        };
        let one = save("part-1", None).unwrap();
        let two = save("part-2", Some(one.clone())).unwrap();
        assert!(!two.contains("\"freewheel\""));
        let stated = PlecsRecordDto {
            freewheel: FreewheelDto {
                e_on_diode: Some(crate::api::FreewheelKindDto::WithoutRecovery),
                e_on_other: None,
                recovery_free: true,
            },
            ..record("part-gan")
        };
        let gan = plecs_save_to_library(FILE.to_vec(), at(50.0, 125.0, 10.0), stated, None);
        let lib: serde_json::Value = serde_json::from_str(&gan.unwrap()).unwrap();
        assert_eq!(
            lib["parts"][0]["electrical"]["freewheel"],
            serde_json::json!({ "e_on_diode": "without_recovery", "recovery_free": true })
        );
        let parts = crate::api::user_library_components(two).unwrap();
        let ids: Vec<_> = parts.iter().map(|p| p.id.as_str()).collect();
        assert_eq!(ids, ["part-1", "part-2"]);
        let e = save("part-1", Some(one)).unwrap_err();
        assert!(e.contains("duplicate part id"), "{e}");
        let e = save("example-part", None).unwrap_err();
        assert!(e.contains("example"), "{e}");
        let no_reviewer = PlecsRecordDto {
            reviewer: " ".into(),
            ..record("part-3")
        };
        let r = plecs_save_to_library(FILE.to_vec(), at(50.0, 25.0, 4.0), no_reviewer, None);
        assert!(r.unwrap_err().contains("name of the person"));
    }
}
