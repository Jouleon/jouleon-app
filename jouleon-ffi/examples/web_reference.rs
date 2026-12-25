//! Native reference for the web demo test (v2.5.0, `scripts/web/e2e.js`): evaluates example
//! projects through the same bridge functions that the web demo calls (`project_file_from_json`,
//! `project_evaluate`, `project_sweep`) and prints the numbers as JSON. The web demo prints the
//! same JSON from its WebAssembly build (`lib/src/web/self_test.dart`, page `?selftest`);
//! `scripts/web/compare.py` checks that both agree to 4 significant digits.
//!
//! cargo run -p jouleon-ffi --example web_reference -- examples/projects/buck-inductor.jouleon ...

use jouleon_ffi::api::{
    project_evaluate, project_file_from_json, project_sweep, LossBalance, SweepParam,
};
use serde_json::{json, Value};

/// Sweep of the self test: f_sw from 10 kHz to 300 kHz, 20 points (acceptance criterion).
const SWEEP_FROM_HZ: f64 = 10e3;
const SWEEP_TO_HZ: f64 = 300e3;
const SWEEP_POINTS: u32 = 20;

fn balance(b: &LossBalance) -> Value {
    json!({
        "total_w": b.total_w,
        "efficiency": b.efficiency,
        "t_sink": b.t_sink,
        "devices": b.devices.iter().map(|d| json!({
            "id": d.id,
            "total_w": d.total_w,
            "t_j": d.t_j,
        })).collect::<Vec<_>>(),
    })
}

fn main() -> Result<(), String> {
    let mut cases = Vec::new();
    for path in std::env::args().skip(1) {
        let text = std::fs::read_to_string(&path).map_err(|e| format!("{path}: {e}"))?;
        let id = std::path::Path::new(&path)
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or("?")
            .to_string();
        let file = project_file_from_json(text)?;
        let b = project_evaluate(file.project.clone(), None, None)?;
        let sweep = project_sweep(
            file.project,
            SweepParam::SwitchingFrequency,
            SWEEP_FROM_HZ,
            SWEEP_TO_HZ,
            SWEEP_POINTS,
            None,
        )?;
        let mut case = balance(&b);
        case["id"] = json!(id);
        case["sweep_total_w"] = json!(sweep
            .iter()
            .map(|p| p.balance.as_ref().map(|b| b.total_w))
            .collect::<Vec<_>>());
        cases.push(case);
    }
    println!(
        "{}",
        serde_json::to_string_pretty(&json!({ "cases": cases })).map_err(|e| e.to_string())?
    );
    Ok(())
}
