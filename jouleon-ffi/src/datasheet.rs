//! Mapping of the datasheet import ([`crate::api`] `datasheet_*`) onto
//! `jouleon_library::datasheet`: candidate JSON in and out, a flat view for the dialog, and the
//! user library file text. Every check and conversion is the library's; nothing here invents a
//! value.

use jouleon_library::datasheet::{
    self, ChecklistState, ConfirmInput, DatasheetCandidate, FieldKey,
};
use jouleon_library::{IgbtPackage, Library};
use serde_json::Value;

use crate::api::{
    DatasheetConditionDto, DatasheetConfirmDto, DatasheetExtractDto, DatasheetFieldDto,
    DatasheetMetaDto, DatasheetViewDto,
};

/// The serde name of an enum value (`"unconfirmed"`, `"heuristic"`, …).
fn name<T: serde::Serialize>(v: &T) -> String {
    match serde_json::to_value(v) {
        Ok(Value::String(s)) => s,
        _ => String::new(),
    }
}

pub(crate) fn parse(json: &str) -> Result<DatasheetCandidate, String> {
    serde_json::from_str(json).map_err(|e| format!("invalid datasheet candidate: {e}"))
}

fn key(name: &str) -> Result<FieldKey, String> {
    FieldKey::parse(name).ok_or_else(|| format!("unknown field key {name:?}"))
}

pub(crate) fn view(c: DatasheetCandidate) -> Result<DatasheetViewDto, String> {
    let fields = c
        .checklist()
        .into_iter()
        .map(|item| {
            let f = c.field(item.key);
            DatasheetFieldDto {
                key: item.key.as_str(),
                symbol: item.symbol,
                unit_si: item.unit_si,
                required: item.required,
                stored: item.stored,
                needs_user_input: item.needs_user_input,
                state: match item.state {
                    ChecklistState::Missing => "missing",
                    ChecklistState::Unconfirmed => "unconfirmed",
                    ChecklistState::Confirmed => "confirmed",
                }
                .into(),
                hint: item.hint,
                value_si: f.map(|f| f.value_si),
                unit_in_document: f.map(|f| f.unit_in_document.clone()).unwrap_or_default(),
                statistic: f.map(|f| name(&f.statistic)).unwrap_or_default(),
                conditions: f
                    .map(|f| {
                        f.conditions
                            .iter()
                            .map(|c| DatasheetConditionDto {
                                symbol: c.symbol.clone(),
                                value_si: c.value_si,
                                unit_si: c.unit_si.clone(),
                                unit_in_document: c.unit_in_document.clone(),
                            })
                            .collect()
                    })
                    .unwrap_or_default(),
                page: f.and_then(|f| f.page),
                quote: f.map(|f| f.quote.clone()).unwrap_or_default(),
                origin: f.map(|f| name(&f.origin)).unwrap_or_default(),
                status: f.map(|f| name(&f.status)).unwrap_or_default(),
                note: f.and_then(|f| f.note.clone()),
            }
        })
        .collect();
    Ok(DatasheetViewDto {
        candidate_json: serde_json::to_string(&c).map_err(|e| e.to_string())?,
        device_kind: name(&c.device_kind),
        part_number: c.part_number,
        manufacturer: c.manufacturer,
        document_title: c.document_title,
        document_number: c.document_number,
        revision: c.revision,
        fields,
        notes: c.notes,
    })
}

pub(crate) fn extract(pdf: &[u8], max_excerpt_chars: usize) -> Result<DatasheetExtractDto, String> {
    let pages = datasheet::extract_pages(pdf).map_err(|e| e.to_string())?;
    let candidate = datasheet::extract_candidate(&pages);
    Ok(DatasheetExtractDto {
        view: view(candidate)?,
        page_count: u32::try_from(pages.len()).unwrap_or(u32::MAX),
        excerpt: datasheet::relevant_excerpt(&pages, max_excerpt_chars),
    })
}

pub(crate) fn confirm_field(json: &str, key_name: &str) -> Result<DatasheetViewDto, String> {
    let mut c = parse(json)?;
    let k = key(key_name)?;
    if !c.confirm_field(k) {
        return Err(format!("{k} has no value to confirm"));
    }
    view(c)
}

pub(crate) fn set_user_value(
    json: &str,
    key_name: &str,
    value_si: f64,
    unit: &str,
    note: &str,
) -> Result<DatasheetViewDto, String> {
    let mut c = parse(json)?;
    c.set_user_value(key(key_name)?, value_si, unit, note)
        .map_err(|e| e.to_string())?;
    view(c)
}

pub(crate) fn set_metadata(json: &str, meta: DatasheetMetaDto) -> Result<DatasheetViewDto, String> {
    let mut c = parse(json)?;
    c.part_number = meta.part_number.trim().to_string();
    c.manufacturer = meta.manufacturer.trim().to_string();
    c.document_title = meta.document_title.trim().to_string();
    c.document_number = meta
        .document_number
        .map(|d| d.trim().to_string())
        .filter(|d| !d.is_empty());
    c.revision = meta.revision.trim().to_string();
    view(c)
}

pub(crate) fn merge_proposal(json: &str, proposal: &str) -> Result<DatasheetViewDto, String> {
    let mut c = parse(json)?;
    let v: Value =
        serde_json::from_str(proposal).map_err(|e| format!("invalid proposal JSON: {e}"))?;
    // `propose_component` returns `{status, saved, note, candidate, checklist}`.
    let p: DatasheetCandidate = serde_json::from_value(v.get("candidate").cloned().unwrap_or(v))
        .map_err(|e| format!("invalid proposal: {e}"))?;
    if c.fields.is_empty() {
        c.device_kind = p.device_kind;
    } else if c.device_kind != p.device_kind {
        return Err(format!(
            "the proposal is for a {} record, the candidate for a {} record",
            name(&p.device_kind),
            name(&c.device_kind)
        ));
    }
    let fill = |dst: &mut String, src: &str| {
        if dst.trim().is_empty() {
            *dst = src.to_string();
        }
    };
    fill(&mut c.part_number, &p.part_number);
    fill(&mut c.manufacturer, &p.manufacturer);
    fill(&mut c.document_title, &p.document_title);
    fill(&mut c.revision, &p.revision);
    if c.document_number.is_none() {
        c.document_number = p.document_number;
    }
    for f in p.fields {
        if c.field(f.key).is_none() {
            c.fields.push(f);
        }
    }
    view(c)
}

pub(crate) fn save(
    json: &str,
    input: DatasheetConfirmDto,
    user_library: Option<&str>,
) -> Result<String, String> {
    let c = parse(json)?;
    let package = match input.package.as_deref().map(str::trim) {
        None | Some("") => None,
        Some("discrete") => Some(IgbtPackage::Discrete),
        Some("module") => Some(IgbtPackage::Module),
        Some(other) => return Err(format!("unknown IGBT package {other:?}")),
    };
    let input = ConfirmInput {
        id: input.id.trim().to_string(),
        description: input.description.trim().to_string(),
        technology: input.technology.trim().to_string(),
        package,
        reviewer: input.reviewer.trim().to_string(),
        url: input
            .url
            .map(|u| u.trim().to_string())
            .filter(|u| !u.is_empty()),
        freewheel: crate::convert::freewheel(&input.freewheel),
    };
    let record = datasheet::confirm(&c, &input).map_err(|e| e.to_string())?;
    let id = record.id().to_string();
    add_to_library(user_library, &id, |lib| record.add_to(lib))
}

/// Adds a record with `add` to the user library file text `user_library` (`None` or blank: a new
/// one) and returns the new text. The `id` must not shadow a part of the built-in library.
pub(crate) fn add_to_library(
    user_library: Option<&str>,
    id: &str,
    add: impl FnOnce(&mut Library),
) -> Result<String, String> {
    if jouleon_library::find(id).is_some() || jouleon_library::find_igbt(id).is_some() {
        return Err(format!("id {id} is already used by the built-in library"));
    }
    let mut lib = match user_library {
        Some(text) if !text.trim().is_empty() => {
            jouleon_library::read_library(text).map_err(|e| format!("user library: {e}"))?
        }
        _ => Library::default(),
    };
    add(&mut lib);
    jouleon_library::write_library(&lib).map_err(|e| e.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api;

    /// FIXTURE ONLY: page texts of the fictional `example-mosfet-650v` datasheet of the
    /// `jouleon-library` datasheet tests (made-up values).
    fn pages() -> Vec<String> {
        vec![
            "example-mosfet-650v 650 V N-channel power MOSFET\nFIXTURE: fictional\nManufacturer: Example Semiconductors (fictional)\nDocument number: EX-DS-0001 Revision 1.2 2026-11-30\nDrain-source voltage VDS 650 V\nContinuous drain current ID TC = 25 °C 30 A\nPulsed drain current ID,pulse tp = 10 µs 90 A\nThermal resistance, junction - case Rth(j-c) – 0.45 0.55 K/W\n".into(),
            "Drain-source on-state resistance RDS(on) VGS = 10 V, ID = 15 A, Tj = 25 °C – 45 60 mΩ\nVGS = 10 V, ID = 15 A, Tj = 150 °C – 98 – mΩ\nTotal gate charge Qg VDS = 400 V, ID = 15 A, VGS = 0 to 10 V – 68 – nC\nDiode forward voltage VSD VGS = 0 V, IF = 15 A, Tj = 25 °C – 0.9 1.2 V\nReverse recovery charge Qrr VR = 400 V, IF = 15 A, diF/dt = 100 A/µs – 450 – nC\n".into(),
            "Turn-on energy Eon VDS = 400 V, ID = 15 A, RG = 10 Ω, Tj = 25 °C – 120 – µJ\nTurn-off energy Eoff VDS = 400 V, ID = 15 A, RG = 10 Ω, Tj = 25 °C – 35 – µJ\nTotal switching energy Ets VDS = 400 V, ID = 15 A, RG = 10 Ω, Tj = 25 °C – 155 – µJ\n".into(),
        ]
    }

    fn candidate_json() -> String {
        serde_json::to_string(&datasheet::extract_candidate(&pages())).unwrap()
    }

    fn input() -> api::DatasheetConfirmDto {
        api::DatasheetConfirmDto {
            id: "fixture-fictional-mosfet-650v".into(),
            description: "Fictional 650 V MOSFET (test fixture)".into(),
            technology: "Si MOSFET".into(),
            package: None,
            reviewer: "test reviewer".into(),
            url: Some(" ".into()),
            freewheel: api::FreewheelDto {
                e_on_diode: Some(api::FreewheelKindDto::WithRecovery),
                e_on_other: Some(70e-6),
                recovery_free: false,
            },
        }
    }

    #[test]
    fn view_lists_the_checklist_with_values_and_provenance() {
        let v = api::datasheet_view(candidate_json()).unwrap();
        assert_eq!(v.device_kind, "mosfet");
        assert_eq!(v.part_number, "example-mosfet-650v");
        // Required keys first.
        let first_optional = v.fields.iter().position(|f| !f.required).unwrap();
        assert!(v.fields[first_optional..].iter().all(|f| !f.required));
        let r = v.fields.iter().find(|f| f.key == "r_ds_on_25").unwrap();
        // 45 mΩ in the fixture text.
        assert_eq!(r.value_si, Some(45e-3));
        assert_eq!(r.unit_in_document, "mΩ");
        assert_eq!(r.page, Some(2));
        assert!(r.quote.contains("RDS(on)"));
        assert_eq!(
            (r.origin.as_str(), r.status.as_str()),
            ("heuristic", "unconfirmed")
        );
        assert_eq!(r.state, "unconfirmed");
        assert!(r
            .conditions
            .iter()
            .any(|c| c.symbol == "Tj" && c.value_si == 25.0));
        let tc = v.fields.iter().find(|f| f.key == "r_ds_on_tc").unwrap();
        assert_eq!(tc.state, "missing");
        assert!(tc.needs_user_input && tc.value_si.is_none());
    }

    #[test]
    fn save_refuses_until_reviewed_then_builds_the_library_file() {
        let json = candidate_json();
        let e = api::datasheet_save_to_library(json.clone(), input(), None).unwrap_err();
        assert!(e.contains("missing") && e.contains("r_ds_on_tc"), "{e}");

        // The user's review: confirm every proposed value, type the two missing ones.
        let mut v = api::datasheet_view(json).unwrap();
        for k in v
            .fields
            .iter()
            .filter(|f| f.value_si.is_some())
            .map(|f| f.key.clone())
            .collect::<Vec<_>>()
        {
            v = api::datasheet_confirm_field(v.candidate_json, k).unwrap();
        }
        v = api::datasheet_set_user_value(
            v.candidate_json,
            "r_ds_on_tc".into(),
            0.0078,
            "1/K".into(),
            "fictional".into(),
        )
        .unwrap();
        v = api::datasheet_set_user_value(
            v.candidate_json,
            "tau_th_jc".into(),
            2e-3,
            "s".into(),
            "fictional".into(),
        )
        .unwrap();
        assert!(v
            .fields
            .iter()
            .filter(|f| f.required)
            .all(|f| f.state == "confirmed"));
        // Out of range: refused, candidate unchanged.
        assert!(api::datasheet_set_user_value(
            v.candidate_json.clone(),
            "r_ds_on_25".into(),
            -1.0,
            "Ω".into(),
            String::new()
        )
        .is_err());
        assert!(api::datasheet_confirm_field(v.candidate_json.clone(), "nope".into()).is_err());

        let lib = api::datasheet_save_to_library(v.candidate_json.clone(), input(), None).unwrap();
        let parts = api::user_library_components(lib.clone()).unwrap();
        assert_eq!(parts.len(), 1);
        let saved: serde_json::Value = serde_json::from_str(&lib).unwrap();
        assert_eq!(
            saved["parts"][0]["electrical"]["freewheel"],
            serde_json::json!({ "e_on_diode": "with_recovery", "e_on_other": { "e_ref": 70e-6 } })
        );
        assert_eq!(parts[0].id, "fixture-fictional-mosfet-650v");
        assert_eq!(
            parts[0].datasheet.as_ref().unwrap().revision,
            "Revision 1.2"
        );
        // Same id again: refused by the library validation; another id is appended.
        assert!(api::datasheet_save_to_library(
            v.candidate_json.clone(),
            input(),
            Some(lib.clone())
        )
        .is_err());
        let mut other = input();
        other.id = "fixture-fictional-mosfet-650v-b".into();
        let lib2 =
            api::datasheet_save_to_library(v.candidate_json.clone(), other, Some(lib)).unwrap();
        assert_eq!(api::user_library_components(lib2).unwrap().len(), 2);
        // A built-in id is refused, of an example and of a real part.
        for id in [jouleon_library::builtin()[0].id.as_str(), "G3R40MT12K"] {
            let mut builtin = input();
            builtin.id = id.into();
            let e = api::datasheet_save_to_library(v.candidate_json.clone(), builtin, None);
            assert!(e.unwrap_err().contains(id));
        }
    }

    #[test]
    fn metadata_and_proposal_merge() {
        let empty = DatasheetCandidate {
            device_kind: datasheet::DeviceKind::Mosfet,
            part_number: String::new(),
            manufacturer: String::new(),
            document_title: String::new(),
            document_number: None,
            revision: String::new(),
            fields: Vec::new(),
            notes: Vec::new(),
        };
        let json = serde_json::to_string(&empty).unwrap();
        let v = api::datasheet_set_metadata(
            json,
            api::DatasheetMetaDto {
                part_number: " P1 ".into(),
                manufacturer: "M".into(),
                document_title: "T".into(),
                document_number: Some("".into()),
                revision: "Rev 1".into(),
            },
        )
        .unwrap();
        assert_eq!(v.part_number, "P1");
        assert_eq!(v.document_number, None);

        // The tool's result as the assistant reports it.
        let proposal = jouleon_ai::tools::call(
            "propose_component",
            &serde_json::json!({
                "device_kind": "mosfet", "part_number": "example-mosfet-650v",
                "manufacturer": "Example Semiconductors (fictional)",
                "document_title": "fictional", "revision": "Revision 1.2",
                "fields": [{ "key": "r_ds_on_25", "value": 45, "unit": "mΩ", "page": 2,
                    "quote": "RDS(on) ... 45 60 mΩ" }]
            }),
        )
        .unwrap();
        let merged = api::datasheet_merge_proposal(v.candidate_json, proposal.to_string()).unwrap();
        assert_eq!(merged.part_number, "P1", "existing metadata stays");
        let r = merged
            .fields
            .iter()
            .find(|f| f.key == "r_ds_on_25")
            .unwrap();
        assert_eq!(r.origin, "assistant");
        assert_eq!(r.status, "unconfirmed");
        assert!(api::datasheet_merge_proposal(merged.candidate_json, "{}".into()).is_err());
    }

    #[test]
    fn extract_rejects_non_pdf_bytes() {
        assert!(api::datasheet_extract(b"not a pdf".to_vec(), 4000).is_err());
    }
}
