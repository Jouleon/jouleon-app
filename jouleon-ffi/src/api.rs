//! Functions exposed to Dart. Every public function here becomes a Dart function.

/// A component as shown in the app.
#[derive(Debug, Clone, PartialEq)]
pub struct ComponentInfo {
    pub id: String,
    pub description: String,
    pub technology: String,
}

/// Input for the buck converter loss calculation.
#[derive(Debug, Clone, PartialEq)]
pub struct BuckInput {
    pub v_in: f64,
    pub v_out: f64,
    pub i_out: f64,
    pub i_ripple: f64,
    pub f_sw: f64,
    pub high_side: String,
    pub low_side: String,
    pub t_ambient: f64,
    pub r_th_case_ambient: f64,
}

/// Result of the buck converter loss calculation.
#[derive(Debug, Clone, PartialEq)]
pub struct BuckResult {
    pub high_side_conduction_w: f64,
    pub high_side_switching_w: f64,
    pub low_side_conduction_w: f64,
    pub high_side_t_j: f64,
    pub low_side_t_j: f64,
    pub total_w: f64,
}

/// Version of the Rust core.
pub fn core_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

/// Lists the components of the built-in library.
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
