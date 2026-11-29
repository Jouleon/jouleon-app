//! Functions exposed to Dart. Every public function here becomes a Dart function.

/// A component as shown in the app.
#[derive(Debug, Clone, PartialEq)]
pub struct ComponentInfo {
    /// Library id, e.g. `example-si-100v`.
    pub id: String,
    /// Human readable description.
    pub description: String,
    /// Semiconductor technology, e.g. `Si`, `SiC`, `GaN`, `Si IGBT`.
    pub technology: String,
    /// Device class: which project placements ([`PartDto::kind`]) may use this id.
    pub kind: DeviceKind,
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

/// Lists the components of the built-in library, for part pickers.
///
/// Order: every MOSFET (kind [`DeviceKind::Mosfet`]), then every IGBT record (kind
/// [`DeviceKind::Igbt`]), then the antiparallel diode of every IGBT record (kind
/// [`DeviceKind::Diode`], same `id` as its IGBT record, because a `diode` placement references
/// the IGBT record that holds the diode data).
#[flutter_rust_bridge::frb(sync)]
pub fn list_components() -> Vec<ComponentInfo> {
    let igbts = jouleon_library::builtin_igbts();
    let mosfets = jouleon_library::builtin()
        .into_iter()
        .map(|s| ComponentInfo {
            id: s.id,
            description: s.description,
            technology: s.technology,
            kind: DeviceKind::Mosfet,
        });
    let igbt_entries = igbts.iter().map(|r| ComponentInfo {
        id: r.id.clone(),
        description: r.description.clone(),
        technology: r.technology.clone(),
        kind: DeviceKind::Igbt,
    });
    let diode_entries = igbts.iter().map(|r| ComponentInfo {
        id: r.id.clone(),
        description: format!("Antiparallel diode of: {}", r.description),
        technology: r.technology.clone(),
        kind: DeviceKind::Diode,
    });
    mosfets.chain(igbt_entries).chain(diode_entries).collect()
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

/// A sampled curve held on the Rust side, so that the app can pan and zoom through long series
/// without copying every sample across the bridge on each frame.
///
/// Opaque in Dart: only [`Waveform::decimate`] results (at most two samples per pixel column)
/// cross the bridge.
#[flutter_rust_bridge::frb(opaque)]
pub struct Waveform {
    x: Vec<f64>,
    y: Vec<f64>,
}

/// Samples of a [`Waveform`] selected for one view, see [`Waveform::decimate`].
#[derive(Debug, Clone, PartialEq)]
pub struct DecimatedSeries {
    /// x values to draw, unit of the waveform's x (e.g. s), non-decreasing.
    pub x: Vec<f64>,
    /// y values to draw, unit of the waveform's y (e.g. V, A, W).
    pub y: Vec<f64>,
    /// Lowest y in `y` (unit of y); `0` if `y` is empty.
    pub y_min: f64,
    /// Highest y in `y` (unit of y); `0` if `y` is empty.
    pub y_max: f64,
}

impl Waveform {
    /// Creates a waveform from samples `(x[i], y[i])`.
    ///
    /// Errors if the lengths differ, if a value is not finite, or if `x` is not non-decreasing.
    #[flutter_rust_bridge::frb(sync)]
    pub fn new(x: Vec<f64>, y: Vec<f64>) -> Result<Waveform, String> {
        if x.len() != y.len() {
            return Err(format!(
                "x and y differ in length ({} vs {})",
                x.len(),
                y.len()
            ));
        }
        if let Some(i) = x.iter().chain(&y).position(|v| !v.is_finite()) {
            return Err(format!("non-finite sample value at position {i}"));
        }
        if let Some(i) = x.windows(2).position(|w| w[1] < w[0]) {
            return Err(format!("x decreases at index {}", i + 1));
        }
        Ok(Waveform { x, y })
    }

    /// Synthetic demo signal with `n` samples over 0 … 20 ms (x in s, y in V), for the plot
    /// prototype: a 50 Hz sine (amplitude 1 V) with a 20 kHz ripple (0.1 V) and two isolated
    /// one-sample spikes (+1.8 V at 7 ms, −1.6 V at 13 ms) that only survive if the decimation
    /// keeps extremes. Test data, not a simulation result.
    #[flutter_rust_bridge::frb(sync)]
    pub fn demo(n: u32) -> Waveform {
        let n = n as usize;
        use std::f64::consts::TAU;
        let t_end = 20e-3; // s
        let dt = if n > 1 { t_end / (n - 1) as f64 } else { 0.0 };
        let x: Vec<f64> = (0..n).map(|i| i as f64 * dt).collect();
        let mut y: Vec<f64> = x
            .iter()
            .map(|&t| (TAU * 50.0 * t).sin() + 0.1 * (TAU * 20e3 * t).sin())
            .collect();
        for (t_spike, v) in [(7e-3, 1.8), (13e-3, -1.6)] {
            let i = x.partition_point(|&t| t < t_spike);
            if i < n {
                y[i] = v;
            }
        }
        Waveform { x, y }
    }

    /// Number of samples (saturates at `u32::MAX`).
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn len(&self) -> u32 {
        u32::try_from(self.x.len()).unwrap_or(u32::MAX)
    }

    /// `true` if the waveform has no samples.
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn is_empty(&self) -> bool {
        self.x.is_empty()
    }

    /// First x (unit of x); `0` if empty.
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn x_start(&self) -> f64 {
        self.x.first().copied().unwrap_or(0.0)
    }

    /// Last x (unit of x); `0` if empty.
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn x_end(&self) -> f64 {
        self.x.last().copied().unwrap_or(0.0)
    }

    /// Samples to draw for the visible range `[x_min, x_max]` (unit of x) on a plot `width`
    /// pixel columns wide: at most `2 · width` samples, min and max per column, in x order.
    /// See [`crate::decimate::decimate_min_max`].
    #[flutter_rust_bridge::frb(sync)]
    pub fn decimate(&self, x_min: f64, x_max: f64, width: u32) -> DecimatedSeries {
        series(crate::decimate::decimate_min_max(
            &self.x,
            &self.y,
            x_min,
            x_max,
            width as usize,
        ))
    }
}

// ---------------------------------------------------------------------------------------------
// Projects (format v3 of `jouleon-io`)
//
// The DTOs below mirror `jouleon_io::Project` with plain structs and field-less enums only (no
// `freezed` on the Dart side). A variant of the file format is a `kind`/`topology` enum plus
// the fields of that variant; fields of other variants must be absent (`None` / empty), else
// the conversion to `jouleon_io::Project` fails with a message. Mapping code lives in
// `crate::convert`; evaluation is `jouleon_io::evaluate`, no physics here.
// ---------------------------------------------------------------------------------------------

/// Device class of a placed part (mirrors `jouleon_io::PartKind`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DeviceKind {
    /// MOSFET / HEMT switch (library: `jouleon_library::builtin`).
    Mosfet,
    /// IGBT switch (library: `jouleon_library::builtin_igbts`).
    Igbt,
    /// Antiparallel diode of an IGBT library record (same library id as the IGBT record).
    Diode,
}

/// Converter topology of a project's study.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Topology {
    /// Synchronous buck converter ([`BuckStudyDto`]).
    Buck,
    /// Synchronous DC-DC half bridge, MOSFET leg ([`HalfBridgeStudyDto`]).
    HalfBridge,
    /// Three-phase B6 inverter with sine PWM, IGBT + diode per position ([`B6StudyDto`]).
    B6,
}

/// A Jouleon project as edited in the app. Mirrors `jouleon_io::Project` (format version 3);
/// every number is SI, absolute temperatures in °C.
#[derive(Debug, Clone, PartialEq)]
pub struct ProjectDto {
    /// Display name of the project.
    pub name: String,
    /// Part placements, referenced by [`PartDto::id`].
    pub parts: Vec<PartDto>,
    /// Thermal boundary conditions and mounting.
    pub thermal: ThermalDto,
    /// What is calculated.
    pub study: StudyDto,
}

/// One placement of a library part.
#[derive(Debug, Clone, PartialEq)]
pub struct PartDto {
    /// Placement id, unique in the project (e.g. `high_side`), not blank.
    pub id: String,
    /// Library id (see [`list_components`]), e.g. `example-si-100v`.
    pub library_id: String,
    /// Device class; must match the library entry and the role in the study.
    pub kind: DeviceKind,
}

/// Thermal setup variant.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ThermalKind {
    /// Every device has its own path case → ambient (`r_th` = case-to-ambient).
    PerDevice,
    /// All devices sit on one heat sink (`r_th` = case-to-sink, plus `r_sink_ambient`).
    SharedHeatsink,
}

/// Thermal setup of the project (mirrors `jouleon_io::ThermalSetup`).
#[derive(Debug, Clone, PartialEq)]
pub struct ThermalDto {
    /// Which variant.
    pub kind: ThermalKind,
    /// Ambient temperature in °C.
    pub t_ambient: f64,
    /// Heat sink to ambient thermal resistance in K/W. `Some` exactly for
    /// [`ThermalKind::SharedHeatsink`], `None` for [`ThermalKind::PerDevice`].
    pub r_sink_ambient: Option<f64>,
    /// One entry per device.
    pub devices: Vec<ThermalDeviceDto>,
}

/// Thermal mounting of one device.
#[derive(Debug, Clone, PartialEq)]
pub struct ThermalDeviceDto {
    /// [`PartDto::id`] of the device.
    pub part: String,
    /// Thermal resistance in K/W: case-to-ambient for [`ThermalKind::PerDevice`]
    /// (`r_case_ambient` in the file), case-to-sink for [`ThermalKind::SharedHeatsink`]
    /// (`r_case_sink` in the file).
    pub r_th: f64,
    /// Junction-to-case model override; `None` uses the library part's Z_th,jc.
    pub junction_case: Option<JunctionCaseDto>,
}

/// Network type of a junction-to-case model.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ThermalNetwork {
    /// Foster network (elements in [`JunctionCaseDto::foster`]).
    Foster,
    /// Cauer ladder, first stage at the junction (elements in [`JunctionCaseDto::cauer`]).
    Cauer,
}

/// Junction-to-case thermal model. Only the list of `network` may be non-empty.
#[derive(Debug, Clone, PartialEq)]
pub struct JunctionCaseDto {
    /// Which network type.
    pub network: ThermalNetwork,
    /// Foster elements (used when `network` is Foster, else empty).
    pub foster: Vec<FosterElementDto>,
    /// Cauer elements (used when `network` is Cauer, else empty).
    pub cauer: Vec<CauerElementDto>,
}

/// One Foster element.
#[derive(Debug, Clone, PartialEq)]
pub struct FosterElementDto {
    /// Thermal resistance in K/W.
    pub r: f64,
    /// Time constant in s.
    pub tau: f64,
}

/// One Cauer stage.
#[derive(Debug, Clone, PartialEq)]
pub struct CauerElementDto {
    /// Thermal resistance in K/W.
    pub r: f64,
    /// Thermal capacitance in J/K.
    pub c: f64,
}

/// The study of a project. Exactly the field of `topology` is `Some`.
#[derive(Debug, Clone, PartialEq)]
pub struct StudyDto {
    /// Which topology.
    pub topology: Topology,
    /// Buck study, `Some` iff `topology` is Buck.
    pub buck: Option<BuckStudyDto>,
    /// Half-bridge study, `Some` iff `topology` is HalfBridge.
    pub half_bridge: Option<HalfBridgeStudyDto>,
    /// B6 study, `Some` iff `topology` is B6.
    pub b6: Option<B6StudyDto>,
}

/// Synchronous buck converter study (`jouleon_core::topology::BuckOperatingPoint`).
#[derive(Debug, Clone, PartialEq)]
pub struct BuckStudyDto {
    /// Input voltage in V.
    pub v_in: f64,
    /// Output voltage in V (0 < `v_out` < `v_in`).
    pub v_out: f64,
    /// Output (inductor DC) current in A (≥ 0).
    pub i_out: f64,
    /// Peak-to-peak inductor ripple current in A (≥ 0).
    pub i_ripple: f64,
    /// Switching frequency in Hz (> 0).
    pub f_sw: f64,
    /// [`PartDto::id`] of the high-side switch (kind Mosfet).
    pub high_side: String,
    /// [`PartDto::id`] of the low-side switch (kind Mosfet).
    pub low_side: String,
}

/// Synchronous DC-DC half-bridge study (`jouleon_core::topology::HalfBridgeOperatingPoint`).
#[derive(Debug, Clone, PartialEq)]
pub struct HalfBridgeStudyDto {
    /// DC-rail voltage in V (> 0).
    pub v_dc: f64,
    /// Output-side voltage in V (0 < `v_out` < `v_dc`).
    pub v_out: f64,
    /// Signed average inductor current in A (positive: buck mode, negative: boost mode).
    pub i_l_avg: f64,
    /// Peak-to-peak inductor ripple current in A (≥ 0).
    pub i_ripple: f64,
    /// Switching frequency in Hz (> 0).
    pub f_sw: f64,
    /// [`PartDto::id`] of the high-side switch (kind Mosfet).
    pub high_side: String,
    /// [`PartDto::id`] of the low-side switch (kind Mosfet).
    pub low_side: String,
}

/// B6 inverter study (`jouleon_core::topology::B6OperatingPoint`). Position order of `igbts`
/// and `diodes`: a upper, a lower, b upper, b lower, c upper, c lower.
#[derive(Debug, Clone, PartialEq)]
pub struct B6StudyDto {
    /// DC-link voltage in V (> 0).
    pub v_dc: f64,
    /// Peak of the sinusoidal phase current in A (≥ 0).
    pub i_peak: f64,
    /// Modulation index, dimensionless (0 … 1).
    pub m: f64,
    /// Power factor cos φ, dimensionless (−1 … 1).
    pub cos_phi: f64,
    /// Switching frequency in Hz (≥ 0).
    pub f_sw: f64,
    /// Exactly six [`PartDto::id`]s of the IGBTs (kind Igbt), in position order.
    pub igbts: Vec<String>,
    /// Exactly six [`PartDto::id`]s of the diodes (kind Diode), in position order.
    pub diodes: Vec<String>,
}

/// Loss balance of one device.
#[derive(Debug, Clone, PartialEq)]
pub struct DeviceLoss {
    /// [`PartDto::id`] of the placement.
    pub id: String,
    /// Role in the study: `high_side`, `low_side` (buck, half bridge) or
    /// `igbt_a_upper` … `igbt_c_lower`, `diode_a_upper` … `diode_c_lower` (B6).
    pub role: String,
    /// Device class of the placement.
    pub kind: DeviceKind,
    /// Library id of the placement.
    pub library_id: String,
    /// Conduction loss in W.
    pub conduction_w: f64,
    /// Switching (turn-on + turn-off) loss in W; 0 for a diode.
    pub switching_w: f64,
    /// Reverse-recovery loss in W; 0 for a switch.
    pub reverse_recovery_w: f64,
    /// Sum of the three loss components above in W.
    pub total_w: f64,
    /// Junction temperature in °C at the electro-thermal steady state.
    pub t_j: f64,
}

/// Result of [`project_evaluate`] (mirrors `jouleon_io::ProjectResult`).
#[derive(Debug, Clone, PartialEq)]
pub struct LossBalance {
    /// One entry per device, in study order (buck / half bridge: high side, low side;
    /// B6: six IGBTs, then six diodes).
    pub devices: Vec<DeviceLoss>,
    /// Total loss of all devices in W (the core's total of the topology result).
    pub total_w: f64,
    /// Heat-sink temperature in °C for a shared heat sink, `None` for per-device paths.
    pub t_sink: Option<f64>,
    /// Efficiency, dimensionless (0 … 1); `None` while the core does not define it.
    pub efficiency: Option<f64>,
}

/// Swept quantity of [`project_sweep`]. Each value replaces one field of the project; a
/// parameter that the study's topology does not have gives an error.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SweepParam {
    /// Load current in A: buck `i_out`, half bridge `i_l_avg`, B6 `i_peak`.
    LoadCurrent,
    /// Switching frequency `f_sw` in Hz (all topologies).
    SwitchingFrequency,
    /// Input / DC-link voltage in V: buck `v_in`, half bridge and B6 `v_dc`.
    InputVoltage,
    /// Output voltage `v_out` in V (buck, half bridge).
    OutputVoltage,
    /// Peak-to-peak ripple current `i_ripple` in A (buck, half bridge).
    RippleCurrent,
    /// Modulation index `m`, dimensionless (B6).
    ModulationIndex,
    /// Power factor `cos_phi`, dimensionless (B6).
    PowerFactor,
    /// Ambient temperature `thermal.t_ambient` in °C (all topologies).
    AmbientTemperature,
}

/// One point of a sweep.
#[derive(Debug, Clone, PartialEq)]
pub struct SweepPoint {
    /// Value of the swept parameter (unit of the [`SweepParam`]).
    pub value: f64,
    /// Loss balance at this value; `None` if the calculation failed here (see `error`).
    pub balance: Option<LossBalance>,
    /// Why the calculation failed at this value (e.g. outside the core's valid range);
    /// `None` on success.
    pub error: Option<String>,
}

/// Largest number of points [`project_sweep`] accepts.
const MAX_SWEEP_POINTS: u32 = 10_000;

/// New project for `topology` with the default example values: the same parts, thermal setup
/// and operating point as the v3 example files in `crates/jouleon-io/tests/data/`
/// (`v3_buck`, `v3_half_bridge`, `v3_b6_shared_heatsink`), using `example-*` library parts.
#[flutter_rust_bridge::frb(sync)]
pub fn project_new(topology: Topology) -> ProjectDto {
    crate::convert::from_project(&crate::convert::default_project(topology))
}

/// Reads a `.jouleon` project file (any supported format version, migrated to v3).
#[flutter_rust_bridge::frb(sync)]
pub fn project_from_json(json: String) -> Result<ProjectDto, String> {
    let p = jouleon_io::Project::from_json(&json).map_err(|e| e.to_string())?;
    Ok(crate::convert::from_project(&p))
}

/// Writes `project` as `.jouleon` JSON (current format version). Errors if the DTO is
/// inconsistent or the project fails the structural checks of `jouleon_io`.
#[flutter_rust_bridge::frb(sync)]
pub fn project_to_json(project: ProjectDto) -> Result<String, String> {
    crate::convert::to_project(&project)?
        .to_json()
        .map_err(|e| e.to_string())
}

/// Structural checks of `project` (consistent DTO variants, unique and resolvable ids, finite
/// numbers). Physical validity is checked by the core in [`project_evaluate`].
#[flutter_rust_bridge::frb(sync)]
pub fn project_validate(project: ProjectDto) -> Result<(), String> {
    crate::convert::to_project(&project)?
        .validate()
        .map_err(|e| e.to_string())
}

/// Evaluates the project's study at its electro-thermal steady state via
/// `jouleon_io::evaluate`. Async on the Dart side.
pub fn project_evaluate(project: ProjectDto) -> Result<LossBalance, String> {
    let p = crate::convert::to_project(&project)?;
    let r = jouleon_io::evaluate(&p).map_err(|e| e.to_string())?;
    Ok(crate::convert::balance(&p, r))
}

/// Evaluates the project at `n` linearly spaced values of `param` from `from` to `to`
/// (both included; `n` = 1 gives `from` only), each by `jouleon_io::evaluate`. Async on the
/// Dart side.
///
/// Errors (whole sweep): inconsistent or structurally invalid project, `param` not part of the
/// topology, non-finite `from`/`to`, `n` = 0 or `n` > 10 000. A calculation that fails at one
/// value is reported in that [`SweepPoint::error`] and the sweep continues.
pub fn project_sweep(
    project: ProjectDto,
    param: SweepParam,
    from: f64,
    to: f64,
    n: u32,
) -> Result<Vec<SweepPoint>, String> {
    if !(from.is_finite() && to.is_finite()) {
        return Err(format!("sweep range {from} … {to} is not finite"));
    }
    if n == 0 || n > MAX_SWEEP_POINTS {
        return Err(format!(
            "number of sweep points must be 1 … {MAX_SWEEP_POINTS}, got {n}"
        ));
    }
    let base = crate::convert::to_project(&project)?;
    base.validate().map_err(|e| e.to_string())?;
    // Fails early if the topology has no such parameter.
    crate::convert::with_param(&base, param, from)?;
    (0..n)
        .map(|k| {
            // Linear spacing; the last point is `to` exactly.
            let value = if n > 1 && k + 1 == n {
                to
            } else {
                from + (to - from) * f64::from(k) / f64::from((n - 1).max(1))
            };
            let p = crate::convert::with_param(&base, param, value)?;
            Ok(match jouleon_io::evaluate(&p) {
                Ok(r) => SweepPoint {
                    value,
                    balance: Some(crate::convert::balance(&p, r)),
                    error: None,
                },
                Err(e) => SweepPoint {
                    value,
                    balance: None,
                    error: Some(e.to_string()),
                },
            })
        })
        .collect()
}

// ---------------------------------------------------------------------------------------------
// Project files with simulation mode (format v4 of `jouleon-io`)
//
// `ProjectFileDto` is `ProjectDto` plus the `simulation` section, so that saving keeps the
// mode and solver options. Evaluation is `jouleon_io::evaluate_file`; the one-period
// waveforms come from `jouleon_core::circuit::templates::simulate_periodic` with the inputs of
// `jouleon_io::periodic_inputs`. Mapping code lives in `crate::sim`; no physics here.
// ---------------------------------------------------------------------------------------------

/// Simulation mode of a project (mirrors `jouleon_io::SimulationMode`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SimulationModeDto {
    /// Mode 1: closed-form losses of `jouleon_core::topology`.
    Analytic,
    /// Mode 2: template circuit integrated period after period until it repeats.
    Switching,
    /// Mode 3: periodic steady state of the template circuit by Newton shooting.
    Shooting,
}

/// The `simulation` section of a project file (mirrors `jouleon_io::Simulation`). `None`
/// means the default stated in `jouleon_io::Simulation`; options the mode does not use are
/// kept and ignored.
#[derive(Debug, Clone, PartialEq)]
pub struct SimulationDto {
    /// Which calculation [`project_run`] does.
    pub mode: SimulationModeDto,
    /// Switching mode: simulated time budget in s (> 0).
    pub t_stop: Option<f64>,
    /// Relative local-truncation-error tolerance, dimensionless (> 0).
    pub rel_tol: Option<f64>,
    /// Switching mode: maximum number of periods (≥ 1).
    pub max_periods: Option<u64>,
    /// Steady-state tolerance on the scaled residual, dimensionless (> 0).
    pub ss_tol: Option<f64>,
    /// Largest integration step in s (> 0).
    pub h_max: Option<f64>,
    /// Buck / half bridge, modes 2 and 3: output capacitance in F (> 0), required there.
    pub c_out: Option<f64>,
    /// B6, modes 2 and 3: output (fundamental) frequency in Hz (> 0), required there.
    pub f_out: Option<f64>,
}

/// A whole project file: project inputs plus simulation section (mirrors
/// `jouleon_io::ProjectFile`, format version 4).
#[derive(Debug, Clone, PartialEq)]
pub struct ProjectFileDto {
    /// Parts, thermal setup and study.
    pub project: ProjectDto,
    /// Simulation mode and solver options.
    pub simulation: SimulationDto,
}

/// Solver statistics of a switching / shooting run (mirrors `jouleon_io::PeriodicStats`).
#[derive(Debug, Clone, PartialEq)]
pub struct PeriodicStatsDto {
    /// Steady-state period T in s.
    pub period: f64,
    /// Newton iterations of the last periodic solve (0 for brute force), count.
    pub newton_iterations: u32,
    /// One-period integrations of the last periodic solve, count.
    pub period_integrations: u32,
    /// Fixed-point iterations of the electro-thermal coupling, count.
    pub thermal_iterations: u32,
    /// Scaled steady-state residual max |x(T) − x₀| / max(|x₀|, 1), dimensionless.
    pub residual: f64,
    /// Energy-balance residual of the circuit over the period in W.
    pub energy_residual: f64,
}

/// Result of [`project_run`].
#[derive(Debug, Clone, PartialEq)]
pub struct SimulationRun {
    /// Loss balance of the run (same mapping as [`project_evaluate`]).
    pub balance: LossBalance,
    /// The mode that produced it.
    pub mode: SimulationModeDto,
    /// Solver statistics; `None` for the analytic mode.
    pub periodic: Option<PeriodicStatsDto>,
}

/// What a waveform signal measures.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SignalKind {
    /// Node voltage against ground in V.
    NodeVoltage,
    /// Element current (a → b) in A.
    ElementCurrent,
}

/// One signal of a [`PeriodicWaveforms`].
#[derive(Debug, Clone, PartialEq)]
pub struct SignalInfo {
    /// Display name, `V(<node>)` or `I(<element>)` with the template's names.
    pub name: String,
    /// SI unit of the signal, `V` or `A`.
    pub unit: String,
    /// What it measures.
    pub kind: SignalKind,
}

/// One period [0, T] of the periodic steady state of a project, held on the Rust side.
/// Opaque in Dart: only [`PeriodicWaveforms::decimate`] results cross the bridge.
#[flutter_rust_bridge::frb(opaque)]
pub struct PeriodicWaveforms {
    pub(crate) period: f64,
    pub(crate) signals: Vec<SignalInfo>,
    pub(crate) result: jouleon_core::circuit::SwitchingResult,
}

impl PeriodicWaveforms {
    /// Period T in s (the x range is 0 … T).
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn period(&self) -> f64 {
        self.period
    }

    /// The signals, in index order of [`Self::decimate`]: node voltages, then element
    /// currents.
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn signals(&self) -> Vec<SignalInfo> {
        self.signals.clone()
    }

    /// Number of time points per signal (saturates at `u32::MAX`).
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn sample_count(&self) -> u32 {
        u32::try_from(self.result.times.len()).unwrap_or(u32::MAX)
    }

    /// Samples of signal `index` (see [`Self::signals`]) for the time range `[x_min, x_max]`
    /// in s on a plot `width` pixel columns wide, like [`Waveform::decimate`]. Errors for an
    /// index out of range.
    #[flutter_rust_bridge::frb(sync)]
    pub fn decimate(
        &self,
        index: u32,
        x_min: f64,
        x_max: f64,
        width: u32,
    ) -> Result<DecimatedSeries, String> {
        let k = index as usize;
        let nodes = self.result.node_voltages.len();
        let y = if k < nodes {
            &self.result.node_voltages[k]
        } else {
            self.result
                .element_currents
                .get(k - nodes)
                .ok_or_else(|| format!("signal index {index} out of range"))?
        };
        let d =
            crate::decimate::decimate_min_max(&self.result.times, y, x_min, x_max, width as usize);
        Ok(series(d))
    }
}

fn series(d: crate::decimate::Decimated) -> DecimatedSeries {
    let (y_min, y_max) = if d.y.is_empty() {
        (0.0, 0.0)
    } else {
        d.y.iter()
            .fold((f64::INFINITY, f64::NEG_INFINITY), |(lo, hi), &v| {
                (lo.min(v), hi.max(v))
            })
    };
    DecimatedSeries {
        x: d.x,
        y: d.y,
        y_min,
        y_max,
    }
}

/// New project file for `topology`: [`project_new`] with the analytic mode and no options.
#[flutter_rust_bridge::frb(sync)]
pub fn project_file_new(topology: Topology) -> ProjectFileDto {
    ProjectFileDto {
        project: project_new(topology),
        simulation: crate::sim::from_simulation(&jouleon_io::Simulation::default()),
    }
}

/// Reads a `.jouleon` file with its simulation section (older versions: analytic mode).
#[flutter_rust_bridge::frb(sync)]
pub fn project_file_from_json(json: String) -> Result<ProjectFileDto, String> {
    let f = jouleon_io::ProjectFile::from_json(&json).map_err(|e| e.to_string())?;
    Ok(crate::sim::from_file(&f))
}

/// Writes `file` as `.jouleon` JSON (current format version), keeping the simulation
/// section. Errors like [`project_to_json`], or for a non-finite simulation option.
#[flutter_rust_bridge::frb(sync)]
pub fn project_file_to_json(file: ProjectFileDto) -> Result<String, String> {
    crate::sim::to_file(&file)?
        .to_json()
        .map_err(|e| e.to_string())
}

/// Structural checks of `file`: [`project_validate`] plus finite simulation options.
#[flutter_rust_bridge::frb(sync)]
pub fn project_file_validate(file: ProjectFileDto) -> Result<(), String> {
    let f = crate::sim::to_file(&file)?;
    f.project.validate().map_err(|e| e.to_string())?;
    f.simulation.validate().map_err(|e| e.to_string())
}

/// Evaluates `file` in its own mode via `jouleon_io::evaluate_file`: loss balance plus the
/// solver statistics of the switching / shooting modes. Async on the Dart side (bridge worker
/// pool), so the UI never blocks.
pub fn project_run(file: ProjectFileDto) -> Result<SimulationRun, String> {
    let f = crate::sim::to_file(&file)?;
    let r = jouleon_io::evaluate_file(&f).map_err(|e| e.to_string())?;
    let mode = crate::sim::mode_from_io(r.mode);
    let periodic = r.periodic.as_ref().map(crate::sim::stats);
    Ok(SimulationRun {
        balance: crate::convert::balance(&f.project, r),
        mode,
        periodic,
    })
}

/// One period of the periodic steady state of `file` (switching or shooting mode): core
/// `simulate_periodic` with exactly the inputs of `jouleon_io::periodic_inputs`, i.e. the same
/// calculation as [`project_run`], run again. Errors for the analytic mode (it has no
/// waveforms) and with the errors of [`project_run`]. Async on the Dart side.
pub fn project_waveforms(file: ProjectFileDto) -> Result<PeriodicWaveforms, String> {
    use jouleon_core::circuit::PeriodicMode;
    let f = crate::sim::to_file(&file)?;
    let mode = match f.simulation.mode {
        jouleon_io::SimulationMode::Analytic => {
            return Err("the analytic mode has no waveforms".into())
        }
        jouleon_io::SimulationMode::Switching => PeriodicMode::BruteForce,
        jouleon_io::SimulationMode::Shooting => PeriodicMode::Shooting,
    };
    let (template, t_j, opts) =
        jouleon_io::periodic_inputs(&f.project, &f.simulation, mode).map_err(|e| e.to_string())?;
    let r = jouleon_core::circuit::templates::simulate_periodic(&template, &t_j, &opts)
        .map_err(|e| e.to_string())?;
    Ok(crate::sim::waveforms(r))
}

/// Address of the MCP server hosted by the app (see [`mcp_start`]).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct McpServerInfo {
    /// TCP port the server listens on (on 127.0.0.1).
    pub port: u16,
    /// MCP endpoint URL, e.g. `http://127.0.0.1:8765/mcp`.
    pub url: String,
}

/// Default port of the app's MCP server (same as `jouleon mcp --http`).
#[flutter_rust_bridge::frb(sync)]
pub fn mcp_default_port() -> u16 {
    jouleon_mcp::http::DEFAULT_PORT
}

/// Starts the MCP server (Streamable HTTP, `jouleon-mcp`) on `127.0.0.1:port` on its own
/// thread; `port` 0 picks a free port. A running server is stopped first, so this also changes
/// the port. Only loopback is bound: the server has no authentication. Errors if the port
/// cannot be bound (e.g. in use).
pub fn mcp_start(port: u16) -> Result<McpServerInfo, String> {
    crate::mcp_host::start(port)
}

/// Stops the app's MCP server; does nothing if it is not running.
pub fn mcp_stop() {
    crate::mcp_host::stop();
}

/// The running MCP server, or `None` if it is stopped.
#[flutter_rust_bridge::frb(sync)]
pub fn mcp_status() -> Option<McpServerInfo> {
    crate::mcp_host::running()
}

/// Hands the project open in the editor to the MCP server, which serves it read-only as
/// `jouleon://project/current` (and its evaluation as `jouleon://project/current/result`).
/// `json` is the `.jouleon` JSON from [`project_to_json`]; `None` means no project is open.
/// Kept while the server is stopped or restarted. Errors if `json` is not JSON or larger than
/// 16 MiB; the previous project stays then.
#[flutter_rust_bridge::frb(sync)]
pub fn mcp_set_current_project(json: Option<String>) -> Result<(), String> {
    crate::mcp_host::set_current_project(json)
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

    #[test]
    fn waveform_rejects_bad_samples() {
        assert!(Waveform::new(vec![0.0, 1.0], vec![0.0]).is_err());
        assert!(Waveform::new(vec![0.0, f64::NAN], vec![0.0, 1.0]).is_err());
        assert!(Waveform::new(vec![0.0, 1.0], vec![f64::INFINITY, 1.0]).is_err());
        assert!(Waveform::new(vec![1.0, 0.0], vec![0.0, 1.0]).is_err());
        let w = Waveform::new(vec![], vec![]).unwrap();
        assert!(w.is_empty());
        assert!(w.decimate(0.0, 1.0, 100).x.is_empty());
    }

    #[test]
    fn waveform_decimate_reports_y_range() {
        let w = Waveform::new(vec![0.0, 1.0, 2.0, 3.0], vec![1.0, -2.0, 5.0, 0.5]).unwrap();
        let d = w.decimate(0.0, 3.0, 100);
        assert_eq!(d.x, vec![0.0, 1.0, 2.0, 3.0]);
        assert_eq!((d.y_min, d.y_max), (-2.0, 5.0));
        assert_eq!((w.x_start(), w.x_end(), w.len()), (0.0, 3.0, 4));
    }

    const V4_BUCK_SWITCHING: &str =
        include_str!("../../jouleon-io/tests/data/v4_buck_switching.jouleon");

    /// The buck example of `jouleon-io` (format 4) in mode shooting, as the app passes it.
    fn buck_shooting() -> ProjectFileDto {
        let mut f = project_file_from_json(V4_BUCK_SWITCHING.into()).unwrap();
        f.simulation.mode = SimulationModeDto::Shooting;
        f
    }

    #[test]
    fn project_file_round_trip_keeps_the_simulation_section() {
        let f = project_file_from_json(V4_BUCK_SWITCHING.into()).unwrap();
        assert_eq!(f.simulation.mode, SimulationModeDto::Switching);
        assert_eq!(f.simulation.c_out, Some(1e-4));
        let json = project_file_to_json(f.clone()).unwrap();
        let expected = jouleon_io::ProjectFile::from_json(V4_BUCK_SWITCHING).unwrap();
        assert_eq!(jouleon_io::ProjectFile::from_json(&json).unwrap(), expected);
        assert_eq!(project_file_from_json(json).unwrap(), f);
        // Older files and new projects are analytic without options.
        let n = project_file_new(Topology::Buck);
        assert_eq!(n.simulation.mode, SimulationModeDto::Analytic);
        assert_eq!(n.simulation.c_out, None);
        assert!(project_file_validate(n).is_ok());
        let mut bad = f;
        bad.simulation.h_max = Some(f64::NAN);
        assert!(project_file_validate(bad.clone()).is_err());
        assert!(project_file_to_json(bad).is_err());
    }

    #[test]
    fn project_run_shooting_equals_io_evaluate_file() {
        let dto = buck_shooting();
        let run = project_run(dto.clone()).unwrap();
        let file = crate::sim::to_file(&dto).unwrap();
        let expected = jouleon_io::evaluate_file(&file).unwrap();
        assert_eq!(run.mode, SimulationModeDto::Shooting);
        assert_eq!(run.balance.total_w, expected.total_loss);
        assert_eq!(run.balance.efficiency, expected.efficiency);
        assert_eq!(run.balance.devices.len(), expected.devices.len());
        for (d, e) in run.balance.devices.iter().zip(&expected.devices) {
            assert_eq!(d.id, e.part);
            assert_eq!(d.conduction_w, e.conduction);
            assert_eq!(d.switching_w, e.switching);
            assert_eq!(d.reverse_recovery_w, e.reverse_recovery);
            assert_eq!(d.t_j, e.t_j);
        }
        let s = run.periodic.unwrap();
        let es = expected.periodic.unwrap();
        assert_eq!(s.period, es.period);
        assert_eq!(s.newton_iterations as usize, es.newton_iterations);
        assert_eq!(s.thermal_iterations as usize, es.thermal_iterations);
        assert_eq!(s.residual, es.residual);
        assert_eq!(s.energy_residual, es.energy_residual);
        // Analytic mode of the same project: no statistics, same as project_evaluate.
        let mut a = dto;
        a.simulation.mode = SimulationModeDto::Analytic;
        let ra = project_run(a.clone()).unwrap();
        assert!(ra.periodic.is_none());
        assert_eq!(ra.balance, project_evaluate(a.project).unwrap());
    }

    #[test]
    fn project_waveforms_are_one_period_of_the_core_solution() {
        use jouleon_core::circuit::PeriodicMode;
        let dto = buck_shooting();
        let w = project_waveforms(dto.clone()).unwrap();
        let file = crate::sim::to_file(&dto).unwrap();
        let (t, tj, o) =
            jouleon_io::periodic_inputs(&file.project, &file.simulation, PeriodicMode::Shooting)
                .unwrap();
        let r = jouleon_core::circuit::templates::simulate_periodic(&t, &tj, &o).unwrap();
        assert_eq!(w.period(), r.solution.period);
        // 200 kHz: T = 5 µs.
        assert!((w.period() - 5e-6).abs() < 1e-18);
        let sig = w.signals();
        let c = &r.template.circuit;
        assert_eq!(sig.len(), c.nodes.len() + c.elements.len());
        let k = sig.iter().position(|s| s.name == "I(L)").unwrap();
        assert_eq!(
            (sig[k].unit.as_str(), sig[k].kind),
            ("A", SignalKind::ElementCurrent)
        );
        assert_eq!(sig[0].kind, SignalKind::NodeVoltage);
        // As drawn by the app at 1920 px: at most 2 samples per column, extremes kept.
        let d = w.decimate(k as u32, 0.0, w.period(), 1920).unwrap();
        assert!(d.x.len() <= 2 * 1920 && !d.x.is_empty());
        let i_l = r.solution.waveforms.current(c, "L").unwrap();
        let max = i_l.iter().copied().fold(f64::NEG_INFINITY, f64::max);
        let min = i_l.iter().copied().fold(f64::INFINITY, f64::min);
        assert_eq!((d.y_min, d.y_max), (min, max));
        assert!(w.decimate(sig.len() as u32, 0.0, 1.0, 10).is_err());
        let mut a = dto;
        a.simulation.mode = SimulationModeDto::Analytic;
        assert!(project_waveforms(a).is_err());
    }

    #[test]
    fn demo_waveform_as_used_by_the_app() {
        // Same call as the plot page: 100 000 samples over 20 ms, 1920 px wide.
        let w = Waveform::demo(100_000);
        assert_eq!(w.len(), 100_000);
        assert_eq!(w.x_start(), 0.0);
        assert!((w.x_end() - 20e-3).abs() < 1e-15);
        let d = w.decimate(w.x_start(), w.x_end(), 1920);
        assert!(d.x.len() <= 2 * 1920);
        // The planted spikes are the global extremes (|sine + ripple| <= 1.1 V) and must survive.
        assert_eq!((d.y_min, d.y_max), (-1.6, 1.8));
    }
}
