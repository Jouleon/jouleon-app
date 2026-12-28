//! Losses of the inductors, common-mode chokes and capacitors of an own circuit: the data of the
//! parts and the results.
//!
//! This module is a `rust_input` of `flutter_rust_bridge` (see `app/flutter_rust_bridge.yaml`); the
//! generated Dart code lives in `app/lib/src/rust/passive_loss.dart`. Pure mapping onto
//! `jouleon_io::PassivePart`; `jouleon-core` calculates the losses.

use jouleon_io::{PassiveData, PassiveLoss, PassivePart};

use crate::api::InductorDto;

/// Kind of the data of a [`PassivePartDto`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PassiveKind {
    /// Inductor symbol.
    Inductor,
    /// Common-mode choke symbol.
    Choke,
    /// Capacitor symbol.
    Capacitor,
}

/// Data for the loss of one symbol of a circuit (`jouleon_io::PassivePart`).
#[derive(Debug, Clone, PartialEq)]
pub struct PassivePartDto {
    /// Name of the symbol.
    pub symbol: String,
    /// Which kind of symbol the data is for.
    pub kind: PassiveKind,
    /// Inductor: core, winding and thermal path; `None` for the other kinds.
    pub inductor: Option<InductorDto>,
    /// Choke and capacitor: thermal resistance to the ambient in K/W; `None` for an inductor.
    pub r_th: Option<f64>,
    /// Capacitor: equivalent series resistance in Ω; `None` for the other kinds.
    pub esr: Option<f64>,
}

/// Loss of one passive part (`jouleon_io::PassiveLoss`).
#[derive(Debug, Clone, PartialEq)]
pub struct PassiveLossDto {
    /// Name of the symbol.
    pub symbol: String,
    /// Winding loss in W.
    pub winding_w: f64,
    /// Core loss in W.
    pub core_w: f64,
    /// Loss in the series resistance of a capacitor in W.
    pub esr_w: f64,
    /// Sum in W.
    pub total_w: f64,
    /// RMS current in A.
    pub i_rms: f64,
    /// Temperature in °C; `None` without a thermal resistance.
    pub t: Option<f64>,
    /// Largest flux density in T; `None` without a core.
    pub b_max: Option<f64>,
    /// Saturation flux density of the core in T, if known.
    pub b_sat: Option<f64>,
    /// True if the flux density is above the saturation flux density.
    pub saturates: bool,
    /// True from 80 % of `b_sat` up to it.
    pub nearly_saturates: bool,
    /// Warnings in English.
    pub warnings: Vec<String>,
}

/// The JSON array of [`crate::schematic::SchematicSimDto::passives_json`]; `None`: no parts.
pub(crate) fn from_json(json: Option<&str>) -> Result<Vec<PassivePart>, String> {
    json.map_or(Ok(Vec::new()), |j| {
        serde_json::from_str(j).map_err(|e| format!("passives: {e}"))
    })
}

pub(crate) fn to_json(parts: &[PassivePart]) -> Option<String> {
    // A list of records with text keys only; writing it cannot fail.
    (!parts.is_empty()).then(|| serde_json::to_string(parts).unwrap_or_default())
}

pub(crate) fn loss_dto(p: &PassiveLoss) -> PassiveLossDto {
    PassiveLossDto {
        symbol: p.symbol.clone(),
        winding_w: p.winding,
        core_w: p.core,
        esr_w: p.esr,
        total_w: p.total(),
        i_rms: p.i_rms,
        t: p.t,
        b_max: p.b_max,
        b_sat: p.b_sat,
        saturates: p.saturates(),
        nearly_saturates: p.nearly_saturates() && !p.saturates(),
        warnings: p
            .warnings
            .iter()
            .map(jouleon_io::loss_warning_message)
            .collect(),
    }
}

fn part_dto(p: &PassivePart) -> PassivePartDto {
    let (kind, inductor, r_th, esr) = match &p.data {
        PassiveData::Inductor(l) => (
            PassiveKind::Inductor,
            Some(crate::inductor::from_io(l)),
            None,
            None,
        ),
        PassiveData::Choke { r_th, .. } => (PassiveKind::Choke, None, Some(*r_th), None),
        PassiveData::Capacitor { esr, r_th } => {
            (PassiveKind::Capacitor, None, Some(*r_th), Some(*esr))
        }
    };
    PassivePartDto {
        symbol: p.symbol.clone(),
        kind,
        inductor,
        r_th,
        esr,
    }
}

/// The parts of `json` ([`crate::schematic::SchematicSimDto::passives_json`]). Errors: not the JSON
/// of the parts.
#[flutter_rust_bridge::frb(sync)]
pub fn passive_parts(json: Option<String>) -> Result<Vec<PassivePartDto>, String> {
    Ok(from_json(json.as_deref())?.iter().map(part_dto).collect())
}

/// Starting values for a part of `kind` named `symbol`: a generic inductor, 20 K/W, 10 mΩ.
#[flutter_rust_bridge::frb(sync)]
pub fn passive_part_new(symbol: String, kind: PassiveKind) -> PassivePartDto {
    let other = kind != PassiveKind::Inductor;
    PassivePartDto {
        symbol,
        kind,
        inductor: (!other).then(|| crate::inductor::from_io(&crate::inductor::default_inductor())),
        r_th: other.then_some(20.0),
        esr: (kind == PassiveKind::Capacitor).then_some(0.01),
    }
}

/// `json` with the data `part`, in place of the present data of its symbol. The winding of a choke,
/// which the DTO does not hold, stays. Errors: a missing value, not the JSON of the parts.
#[flutter_rust_bridge::frb(sync)]
pub fn passive_part_set(json: Option<String>, part: PassivePartDto) -> Result<String, String> {
    let mut parts = from_json(json.as_deref())?;
    let missing = |what: &str| format!("{}: {what} is missing", part.symbol);
    let old = parts.iter().position(|p| p.symbol == part.symbol);
    let r_th = || part.r_th.ok_or_else(|| missing("r_th"));
    let data = match part.kind {
        PassiveKind::Inductor => {
            let l = part.inductor.as_ref().ok_or_else(|| missing("inductor"))?;
            PassiveData::Inductor(Box::new(crate::inductor::to_io(l)?))
        }
        PassiveKind::Choke => PassiveData::Choke {
            winding: match old.map(|k| &parts[k].data) {
                Some(PassiveData::Choke { winding, .. }) => winding.clone(),
                _ => None,
            },
            r_th: r_th()?,
        },
        PassiveKind::Capacitor => PassiveData::Capacitor {
            esr: part.esr.ok_or_else(|| missing("esr"))?,
            r_th: r_th()?,
        },
    };
    let new = PassivePart {
        symbol: part.symbol.clone(),
        data,
    };
    match old {
        Some(k) => parts[k] = new,
        None => parts.push(new),
    }
    Ok(to_json(&parts).unwrap_or_default())
}

/// `json` without the data of `symbol`; `None` when nothing is left. Errors: not the JSON of the
/// parts.
#[flutter_rust_bridge::frb(sync)]
pub fn passive_part_remove(json: Option<String>, symbol: String) -> Result<Option<String>, String> {
    let mut parts = from_json(json.as_deref())?;
    parts.retain(|p| p.symbol != symbol);
    Ok(to_json(&parts))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parts_are_set_replaced_and_removed() {
        let mut json = None;
        for (name, kind) in [
            ("L1", PassiveKind::Inductor),
            ("L2", PassiveKind::Choke),
            ("C1", PassiveKind::Capacitor),
        ] {
            json = Some(passive_part_set(json, passive_part_new(name.into(), kind)).unwrap());
        }
        let mut parts = passive_parts(json.clone()).unwrap();
        assert_eq!(parts.len(), 3);
        assert_eq!(parts[1], passive_part_new("L2".into(), PassiveKind::Choke));
        parts[2].esr = Some(0.2);
        json = Some(passive_part_set(json, parts[2].clone()).unwrap());
        assert_eq!(passive_parts(json.clone()).unwrap(), parts);
        parts[2].esr = None;
        assert!(passive_part_set(json.clone(), parts[2].clone()).is_err());
        for name in ["L1", "C1", "L2"] {
            json = passive_part_remove(json, name.into()).unwrap();
        }
        assert_eq!(json, None);
        assert!(passive_parts(Some("{}".into())).is_err());
    }

    /// The resistance over the frequency of a choke is not in the DTO and must survive an edit.
    #[test]
    fn the_winding_of_a_choke_survives() {
        let json = r#"[{"symbol":"L1","type":"choke","winding":{"r_dc_20":0.01,"alpha_t":null,
            "ac_factor":{"type":"none"}},"r_th":5.0}]"#;
        let before = from_json(Some(json)).unwrap();
        let mut p = passive_parts(Some(json.into())).unwrap().remove(0);
        p.r_th = Some(7.0);
        let after = from_json(Some(&passive_part_set(Some(json.into()), p).unwrap())).unwrap();
        let (PassiveData::Choke { winding: a, .. }, PassiveData::Choke { winding: b, r_th }) =
            (&before[0].data, &after[0].data)
        else {
            panic!("a choke")
        };
        assert!(a.is_some() && a == b && *r_th == 7.0);
    }
}
