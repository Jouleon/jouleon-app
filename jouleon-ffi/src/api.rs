//! Functions exposed to Dart. Every public function here becomes a Dart function.

/// A component as shown in the app.
#[derive(Debug, Clone, PartialEq)]
pub struct ComponentInfo {
    /// Library id, e.g. `example-si-100v`.
    pub id: String,
    /// Human readable description.
    pub description: String,
    /// Semiconductor technology, e.g. `Si`, `SiC`, `GaN`.
    pub technology: String,
}

/// Input for the buck converter loss calculation.
#[derive(Debug, Clone, PartialEq)]
pub struct BuckInput {
    /// Input voltage in V.
    pub v_in: f64,
    /// Output voltage in V (0 < `v_out` < `v_in`).
    pub v_out: f64,
    /// Output (mean inductor) current in A.
    pub i_out: f64,
    /// Peak-to-peak inductor current ripple in A.
    pub i_ripple: f64,
    /// Switching frequency in Hz.
    pub f_sw: f64,
    /// Library id of the high-side switch.
    pub high_side: String,
    /// Library id of the low-side switch.
    pub low_side: String,
    /// Ambient temperature in °C.
    pub t_ambient: f64,
    /// Thermal resistance case to ambient per switch in K/W.
    pub r_th_case_ambient: f64,
}

/// Result of the buck converter loss calculation.
#[derive(Debug, Clone, PartialEq)]
pub struct BuckResult {
    /// Conduction loss of the high-side switch in W.
    pub high_side_conduction_w: f64,
    /// Switching loss of the high-side switch in W.
    pub high_side_switching_w: f64,
    /// Conduction loss of the low-side switch in W.
    pub low_side_conduction_w: f64,
    /// Junction temperature of the high-side switch in °C.
    pub high_side_t_j: f64,
    /// Junction temperature of the low-side switch in °C.
    pub low_side_t_j: f64,
    /// Total loss of both switches in W.
    pub total_w: f64,
}

/// Called once by `RustLib.init()`: installs the default panic and log handlers of the bridge.
#[flutter_rust_bridge::frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}

/// Version of the Rust core.
#[flutter_rust_bridge::frb(sync)]
pub fn core_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

/// Lists the components of the built-in library.
#[flutter_rust_bridge::frb(sync)]
pub fn list_components() -> Vec<ComponentInfo> {
    jouleon_library::builtin()
        .into_iter()
        .map(|s| ComponentInfo {
            id: s.id,
            description: s.description,
            technology: s.technology,
        })
        .collect()
}

/// Calculates losses and junction temperatures of a synchronous buck converter.
///
/// Thin mapping onto `jouleon_core::topology::BuckOperatingPoint::losses_coupled`; the thermal
/// resistance per switch is `R_th,jc` from the library plus `input.r_th_case_ambient`.
/// Async on the Dart side (runs on the bridge's worker pool), so the UI never blocks.
pub fn buck_losses(input: BuckInput) -> Result<BuckResult, String> {
    let find =
        |id: &str| jouleon_library::find(id).ok_or_else(|| format!("unknown component: {id}"));
    let hs = find(&input.high_side)?;
    let ls = find(&input.low_side)?;
    let op = jouleon_core::topology::BuckOperatingPoint {
        v_in: input.v_in,
        v_out: input.v_out,
        i_out: input.i_out,
        i_ripple: input.i_ripple,
        f_sw: input.f_sw,
    };
    let r = op
        .losses_coupled(
            &hs.electrical,
            &ls.electrical,
            (
                hs.z_th_jc.r_th() + input.r_th_case_ambient,
                ls.z_th_jc.r_th() + input.r_th_case_ambient,
            ),
            input.t_ambient,
        )
        .map_err(|e| e.to_string())?;
    Ok(BuckResult {
        high_side_conduction_w: r.losses.high_side.conduction,
        high_side_switching_w: r.losses.high_side.switching,
        low_side_conduction_w: r.losses.low_side.conduction,
        high_side_t_j: r.t_j_high_side,
        low_side_t_j: r.t_j_low_side,
        total_w: r.losses.total(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn buck_via_ffi() {
        let r = buck_losses(BuckInput {
            v_in: 48.0,
            v_out: 12.0,
            i_out: 20.0,
            i_ripple: 4.0,
            f_sw: 200e3,
            high_side: "example-si-100v".into(),
            low_side: "example-si-100v".into(),
            t_ambient: 40.0,
            r_th_case_ambient: 2.0,
        })
        .unwrap();
        assert!(r.total_w > 0.0 && r.high_side_t_j > 40.0);
        assert!(!list_components().is_empty());
    }
}
