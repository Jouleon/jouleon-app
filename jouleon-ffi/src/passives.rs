//! L/C calculator of the app (jouleon-core #4, core 3.1.0): inductances and capacitances from
//! model parameters and from converter ripple targets, next to the L and C fields of the
//! project page.
//!
//! This module is a `rust_input` of `flutter_rust_bridge` (see `app/flutter_rust_bridge.yaml`);
//! the generated Dart code lives in `app/lib/src/rust/passives.dart`. Pure passing through: both
//! functions call the tool of the same name of `jouleon_ai::tools` (the definition the
//! assistant and the MCP server use), with the tool's JSON arguments and result as text. No
//! number is computed here.

/// Inductance or capacitance from physical parameters: the tool `lc_from_parameters`.
/// `args_json` is its JSON argument object (SI units, e.g. `{"model": "inductance_factor",
/// "a_l": 1e-7, "turns": 20}`); returns its JSON result (e.g. `{"l_h": 4e-5, ...}`) or the
/// tool's error text.
#[flutter_rust_bridge::frb(sync)]
pub fn lc_from_parameters(args_json: String) -> Result<String, String> {
    call("lc_from_parameters", &args_json)
}

/// Filter inductance and output capacitance of a DC-DC converter for ripple targets (or the
/// ripples of a given L and C): the tool `converter_filter_design`, JSON in and out as
/// [`lc_from_parameters`].
#[flutter_rust_bridge::frb(sync)]
pub fn converter_filter_design(args_json: String) -> Result<String, String> {
    call("converter_filter_design", &args_json)
}

fn call(tool: &str, args_json: &str) -> Result<String, String> {
    let args: serde_json::Value =
        serde_json::from_str(args_json).map_err(|e| format!("invalid arguments: {e}"))?;
    jouleon_ai::tools::call(tool, &args).map(|v| v.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn value(json: &str, key: &str) -> f64 {
        serde_json::from_str::<serde_json::Value>(json).unwrap()[key]
            .as_f64()
            .unwrap()
    }

    #[test]
    fn inductance_from_a_l() {
        // L = A_L·N² = 100 nH · 20² = 40 µH.
        let out = lc_from_parameters(
            r#"{"model": "inductance_factor", "a_l": 1e-7, "turns": 20}"#.into(),
        )
        .unwrap();
        assert!((value(&out, "l_h") - 40e-6).abs() < 1e-15);
    }

    #[test]
    fn buck_filter() {
        // 48 V → 12 V, ΔI = 4 A at 200 kHz: L = 36·0.25/(4·200e3) = 11.25 µH;
        // C = ΔI/(8·f·ΔV) = 4/(8·200e3·0.05) = 50 µF.
        let out = converter_filter_design(
            r#"{"topology": "buck", "v_in": 48, "v_out": 12, "i_out": 20, "f_sw": 2e5,
                "i_ripple": 4, "delta_v": 0.05}"#
                .into(),
        )
        .unwrap();
        assert!((value(&out, "l_h") - 11.25e-6).abs() < 1e-12);
        assert!((value(&out, "c_out_f") - 50e-6).abs() < 1e-12);
    }

    #[test]
    fn errors_are_texts() {
        assert!(lc_from_parameters("not json".into())
            .unwrap_err()
            .contains("invalid"));
        assert!(lc_from_parameters(r#"{"model": "x"}"#.into())
            .unwrap_err()
            .contains("unknown model"));
    }
}
