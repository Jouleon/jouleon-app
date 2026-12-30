//! Functions exposed to Dart. Every public function here becomes a Dart function.

use flutter_rust_bridge::DartFnFuture;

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
    /// `true` for a generic example part (illustrative values, id `example-*`).
    pub is_example: bool,
    /// Datasheet the values come from, for citing a real part (e.g. in a report); `None`
    /// for an example part.
    pub datasheet: Option<DatasheetSourceDto>,
    /// Where the record comes from: built into Jouleon, the user's own library
    /// (`user_library.json`, datasheet import) or embedded in the open project.
    pub origin: ComponentOriginDto,
}

/// Where a [`ComponentInfo`] comes from (mirrors `jouleon_io::ComponentOrigin`, plus the user
/// library that the app keeps next to the project).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ComponentOriginDto {
    /// Compiled into Jouleon (`jouleon_library::builtin`, `builtin_igbts`).
    Builtin,
    /// A record of the user library file (`user_library.json`, written by the datasheet
    /// import). Choosing it for a placement embeds a copy into the project
    /// ([`project_embed_component`]).
    UserLibrary,
    /// Embedded in the project (`components` section, project format 7).
    Project,
}

/// Datasheet reference of a real library part (mirrors `jouleon_library::DatasheetRef`).
#[derive(Debug, Clone, PartialEq)]
pub struct DatasheetSourceDto {
    /// Datasheet title as printed (part number and family).
    pub title: String,
    /// Manufacturer name.
    pub manufacturer: String,
    /// Manufacturer document number, if any.
    pub document_number: Option<String>,
    /// Revision or version exactly as printed.
    pub revision: String,
    /// Page(s), figure(s) or table(s) the values come from.
    pub page: String,
    /// Where the document was obtained, if known.
    pub url: Option<String>,
}

pub(crate) fn datasheet(s: &jouleon_library::Source) -> Option<DatasheetSourceDto> {
    s.datasheet().map(|d| DatasheetSourceDto {
        title: d.title.clone(),
        manufacturer: d.manufacturer.clone(),
        document_number: d.document_number.clone(),
        revision: d.revision.clone(),
        page: d.page.clone(),
        url: d.url.clone(),
    })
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
/// the IGBT record that holds the diode data), then every thyristor (kind
/// [`DeviceKind::Thyristor`]).
#[flutter_rust_bridge::frb(sync)]
pub fn list_components() -> Vec<ComponentInfo> {
    let lib = jouleon_library::Library {
        parts: jouleon_library::builtin(),
        igbts: jouleon_library::builtin_igbts(),
    };
    let mut all = crate::components::infos(&lib, ComponentOriginDto::Builtin, true);
    all.extend(crate::components::builtin_thyristors());
    all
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

    /// Value by linear interpolation at the cursors `x_a` / `x_b` (unit of x), their
    /// difference and slope, and mean / RMS / min / max over `[x_a, x_b]` (both set) or else
    /// over the view `[x_min, x_max]`. See [`SignalReadout`].
    #[flutter_rust_bridge::frb(sync)]
    pub fn readout(
        &self,
        x_a: Option<f64>,
        x_b: Option<f64>,
        x_min: f64,
        x_max: f64,
    ) -> SignalReadout {
        crate::plot::readout(&self.x, &self.y, x_a, x_b, x_min, x_max)
    }

    /// Every sample with `x_min ≤ x ≤ x_max` (unit of x), undecimated, for export.
    #[flutter_rust_bridge::frb(sync)]
    pub fn samples_in(&self, x_min: f64, x_max: f64) -> DecimatedSeries {
        crate::plot::samples_in(&self.x, &self.y, x_min, x_max)
    }

    /// Computed signal from `expr` over this waveform, which the expression names `name`
    /// (unit `unit`); see `jouleon_core::circuit::signal_expr` for the expression language.
    /// Errors with the parser's message (it starts with `invalid parameter: expression:`).
    #[flutter_rust_bridge::frb(sync)]
    pub fn compute_signal(
        &self,
        expr: String,
        name: String,
        unit: String,
    ) -> Result<ComputedSignal, String> {
        let infos = [SignalInfo {
            name,
            unit,
            kind: SignalKind::NodeVoltage,
        }];
        crate::plot::compute(&self.x, &infos, |_| &self.y, &expr)
    }

    /// The samples (x, y). Not exposed to Dart.
    #[flutter_rust_bridge::frb(ignore)]
    pub(crate) fn samples(&self) -> (&[f64], &[f64]) {
        (&self.x, &self.y)
    }

    /// Waveform of samples that are known to be in x order (computed signals; y may hold NaN
    /// gaps). Not exposed to Dart.
    #[flutter_rust_bridge::frb(ignore)]
    pub(crate) fn from_samples(x: Vec<f64>, y: Vec<f64>) -> Waveform {
        Waveform { x, y }
    }

    /// The y samples (tests).
    #[flutter_rust_bridge::frb(ignore)]
    #[cfg(test)]
    pub(crate) fn y_values(&self) -> Vec<f64> {
        self.y.clone()
    }
}

/// A computed signal (see [`PeriodicWaveforms::compute_signal`]): its samples on the source's
/// time base and the unit derived from the expression.
#[flutter_rust_bridge::frb(non_opaque)]
pub struct ComputedSignal {
    /// Unit symbol of the result (`V`, `Ω`, `W`, `V²/A`, …), `""` for dimensionless, `?` if
    /// the expression adds different units.
    pub unit: String,
    /// The samples (x in s, y in [`Self::unit`]; NaN where undefined, e.g. a division by 0).
    pub waveform: Waveform,
}

/// Mean, RMS and extremes of a signal over a window, unit of the signal (duration in s).
#[derive(Debug, Clone, PartialEq)]
pub struct WindowStatsDto {
    /// Time-weighted mean of the linear interpolation.
    pub mean: f64,
    /// RMS of the linear interpolation.
    pub rms: f64,
    /// Lowest value in the window.
    pub min: f64,
    /// Highest value in the window.
    pub max: f64,
    /// `max − min`.
    pub peak_to_peak: f64,
    /// Length of the window in s that the mean and RMS cover (NaN gaps left out).
    pub duration: f64,
}

/// Cursor read-out of one signal (values in the signal's unit).
#[derive(Debug, Clone, PartialEq)]
pub struct SignalReadout {
    /// Value at cursor A (linear interpolation); `None` if A is unset, outside the data or in
    /// a gap.
    pub y_a: Option<f64>,
    /// Value at cursor B.
    pub y_b: Option<f64>,
    /// `y_b − y_a`.
    pub dy: Option<f64>,
    /// `(y_b − y_a) / (x_b − x_a)`, unit of y per unit of x (e.g. A/s).
    pub slope: Option<f64>,
    /// Statistics over [A, B], or over the view if a cursor is unset; `None` if the window
    /// holds no data.
    pub stats: Option<WindowStatsDto>,
}

/// Distance between cursor A and B.
#[derive(Debug, Clone, PartialEq)]
pub struct CursorSpan {
    /// `x_b − x_a`, unit of x (s).
    pub dx: f64,
    /// `1 / dx` (Hz for x in s); `None` for dx = 0.
    pub inv_dx: Option<f64>,
}

/// Δx and 1/Δx of the cursors `x_a`, `x_b` (unit of x, e.g. s → Hz).
#[flutter_rust_bridge::frb(sync)]
pub fn plot_cursor_span(x_a: f64, x_b: f64) -> CursorSpan {
    crate::plot::cursor_span(x_a, x_b)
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
    /// Thyristor (library: `jouleon_library::builtin_thyristors`).
    Thyristor,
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
    /// Own circuit drawn in the schematic editor ([`CircuitStudyDto`], format v9).
    Circuit,
    /// Synchronous or asynchronous boost converter ([`TemplateStudyDto`], format v11).
    Boost,
    /// Dual active bridge, single phase shift ([`TemplateStudyDto`], format v11).
    Dab,
    /// Isolated phase-shifted full bridge ([`TemplateStudyDto`], format v11).
    FullBridge,
    /// Flyback converter ([`TemplateStudyDto`], format v11).
    Flyback,
    /// Push-pull converter ([`TemplateStudyDto`], format v11).
    PushPull,
    /// Symmetric bidirectional CLLC resonant converter ([`TemplateStudyDto`], format v11).
    Cllc,
    /// Bidirectional CLL resonant converter after Hillers/Christen/Biela 2012
    /// ([`TemplateStudyDto`], format v11).
    BidirectionalCll,
}

/// A Jouleon project as edited in the app. Mirrors `jouleon_io::ProjectDocument` (format
/// version 7) without the simulation section ([`ProjectFileDto`] adds it); every number is SI,
/// absolute temperatures in °C.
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
    /// Component records embedded in the project (file key `components`, format 7), as a
    /// library file text (`user_library.json` shape, library format 2); the empty string when
    /// the project embeds none. Opaque in Dart: list with [`project_components`], add with
    /// [`project_embed_component`], prune with [`project_drop_unused_components`].
    pub components_json: String,
    /// Load profile of simulation mode 4 (file key `load_profile`, format 8); `None`: none.
    pub load_profile: Option<crate::mission::LoadProfileDto>,
    /// Optimizer settings (file key `optimizer`, format 8); `None`: none.
    pub optimizer: Option<crate::optimizer::OptimizerSettingsDto>,
    /// Multi-winding transformer design (file key `transformer`, format 12); `None`: none.
    pub transformer: Option<crate::transformer::TransformerDto>,
    /// Multi-parameter sweep (file key `sweep`, format 13; the own-circuit sweep of format 10
    /// to 12 is one explicit-values axis); `None`: none.
    pub sweep: Option<crate::optimizer::ProjectSweepDto>,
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

/// The study of a project. Exactly the field of `topology` is `Some` (`template` for the
/// v2.3.0 templates Boost … BidirectionalCll).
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
    /// Own-circuit study, `Some` iff `topology` is Circuit.
    pub circuit: Option<CircuitStudyDto>,
    /// Generic template study (values and part roles by registry key), `Some` iff
    /// `topology` is one of the v2.3.0 templates ([`template_registry`]).
    pub template: Option<TemplateStudyDto>,
    /// Filter inductor whose core and winding losses are part of the balance (buck since
    /// format v5; half bridge, boost, full bridge and push-pull since v15); `None`: ideal
    /// inductor, not in the loss balance. An error for a topology without one
    /// ([`study_has_inductor`]).
    pub inductor: Option<InductorDto>,
    /// Schematic stored with a template study (format v11, `study.schematic`); `None` for
    /// none and always for Circuit (its schematic is [`CircuitStudyDto::schematic`]).
    pub schematic: Option<crate::schematic::SchematicDto>,
}

/// A v2.3.0 template study in generic form (mirrors `jouleon_io::Study::Dab` etc. through
/// the template registry): the operating-point values and part roles by their registry keys.
/// Keys the DTO leaves out keep the registry default; unknown keys are an error.
#[derive(Debug, Clone, PartialEq)]
pub struct TemplateStudyDto {
    /// Operating-point values ([`TemplateParameterDto::key`], value in its SI unit).
    pub values: Vec<TemplateValueDto>,
    /// Enum operating-point values ([`TemplateParameterDto::choices`], e.g. the power
    /// `direction` of the resonant templates). Keys the DTO leaves out keep the default.
    pub choices: Vec<TemplateChoiceValueDto>,
    /// Part placements per role ([`TemplateRoleDto::key`]).
    pub parts: Vec<TemplatePartsDto>,
}

/// One enum operating-point value of a template study.
#[derive(Debug, Clone, PartialEq)]
pub struct TemplateChoiceValueDto {
    /// Registry key of the enum parameter (e.g. `direction`).
    pub key: String,
    /// Key of the chosen value ([`TemplateChoiceDto::key`], e.g. `reverse`).
    pub choice: String,
}

/// One operating-point value of a template study.
#[derive(Debug, Clone, PartialEq)]
pub struct TemplateValueDto {
    /// Registry key (field of `study.operating_point`, e.g. `phase_shift`).
    pub key: String,
    /// Value in the parameter's SI unit ([`TemplateParameterDto::unit`]); `None`: absent
    /// (optional parameters only).
    pub value: Option<f64>,
}

/// The placements of one part role of a template study.
#[derive(Debug, Clone, PartialEq)]
pub struct TemplatePartsDto {
    /// Registry key of the role (e.g. `primary`).
    pub role: String,
    /// [`PartDto::id`]s, one per position ([`TemplateRoleDto::positions`]).
    pub parts: Vec<String>,
}

/// Own-circuit study (`jouleon_io::Study::Circuit`, format v9/v10): the schematic, simulated
/// with its library parts and the thermal setup by
/// [`crate::schematic::project_circuit_simulate`] with `analysis`.
#[derive(Debug, Clone, PartialEq)]
pub struct CircuitStudyDto {
    /// The schematic of the project.
    pub schematic: crate::schematic::SchematicDto,
    /// Analysis settings (end time, step, period in s).
    pub analysis: crate::schematic::SchematicSimDto,
    /// Fixed junction temperature in °C of every device with a library part (format v10);
    /// `None`: electro-thermal coupling through the project's thermal setup.
    pub junction_temperature: Option<f64>,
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
    /// Peak-to-peak inductor ripple current in A (≥ 0). Ignored when `l` is `Some` (the
    /// ripple then follows from L); read from a file with only `l`, it is the core's ripple
    /// of that L (NaN if the point is invalid).
    pub i_ripple: f64,
    /// Output inductance in H (> 0, format v6); `Some`: the ripple is computed from it by the
    /// core (`BuckOperatingPoint::from_ripple_or_inductance`), `None`: `i_ripple` is used.
    pub l: Option<f64>,
    /// Switching frequency in Hz (> 0).
    pub f_sw: f64,
    /// [`PartDto::id`] of the high-side switch (kind Mosfet).
    pub high_side: String,
    /// [`PartDto::id`] of the low-side switch (kind Mosfet).
    pub low_side: String,
}

// ---------------------------------------------------------------------------------------------
// Filter inductor (format v5 and v15 of `jouleon-io`, `jouleon_io::Inductor`)
//
// Plain structs and field-less enums as above: a variant is a `kind` enum plus the fields of
// that variant; fields of other variants must be absent. Mapping in `crate::inductor`.
// ---------------------------------------------------------------------------------------------

/// Filter inductor of a study (mirrors `jouleon_io::Inductor`).
#[derive(Debug, Clone, PartialEq)]
pub struct InductorDto {
    /// Inductance in H (> 0), informational only (the losses use the operating point's
    /// ripple); `None` if not given.
    pub l: Option<f64>,
    /// Effective core volume V_e in m³ (≥ 0).
    pub v_e: f64,
    /// Effective core cross-section A_e in m² (> 0).
    pub a_e: f64,
    /// Number of turns N (≥ 1).
    pub turns: u32,
    /// Core material.
    pub core: CoreMaterialDto,
    /// Winding resistance model.
    pub winding: WindingDto,
    /// Thermal path of the inductor.
    pub thermal: InductorThermalDto,
    /// Magnetics design inputs (file key `design`, format 8); `None`: no design.
    pub design: Option<crate::magnetics::InductorDesignDto>,
}

/// Variant of a [`CoreMaterialDto`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CoreMaterialKind {
    /// Steinmetz parameters given in the project (`k`, `alpha`, `beta`).
    Steinmetz,
    /// A material of the built-in library (`material`, see [`list_magnetic_materials`]).
    Library,
}

/// Core material (mirrors `jouleon_io::CoreMaterial`).
#[derive(Debug, Clone, PartialEq)]
pub struct CoreMaterialDto {
    /// Which variant.
    pub kind: CoreMaterialKind,
    /// Steinmetz: coefficient k in W/m³ (with f in Hz and B̂ in T), `Some` iff Steinmetz.
    pub k: Option<f64>,
    /// Steinmetz: frequency exponent α, dimensionless, `Some` iff Steinmetz.
    pub alpha: Option<f64>,
    /// Steinmetz: flux-density exponent β, dimensionless, `Some` iff Steinmetz.
    pub beta: Option<f64>,
    /// Library: material id (e.g. `example-ferrite`), `Some` iff Library.
    pub material: Option<String>,
    /// Steinmetz: optional fit range of the parameters (format v6); must be `None` for a
    /// library material, which brings its own range.
    pub fit_range: Option<SteinmetzFitRangeDto>,
    /// Steinmetz: optional core-loss temperature factor c_T(T) (format v12); must be `None`
    /// for a library material (override it in the design inputs instead).
    pub steinmetz_t: Option<crate::magnetics::SteinmetzTemperatureDto>,
}

/// Range a set of Steinmetz parameters was fitted in (mirrors
/// `jouleon_core::losses::SteinmetzFitRange`); every bound optional and inclusive. Outside it
/// the loss is still computed and a warning is returned.
#[derive(Debug, Clone, PartialEq)]
pub struct SteinmetzFitRangeDto {
    /// Lowest fitted frequency in Hz.
    pub f_min: Option<f64>,
    /// Highest fitted frequency in Hz.
    pub f_max: Option<f64>,
    /// Lowest fitted peak flux density in T.
    pub b_peak_min: Option<f64>,
    /// Highest fitted peak flux density in T.
    pub b_peak_max: Option<f64>,
    /// Lowest fitted core temperature in °C.
    pub t_min: Option<f64>,
    /// Highest fitted core temperature in °C.
    pub t_max: Option<f64>,
}

/// Winding resistance R(f, T) = R_dc,20 · (1 + α_T·(T − 20 °C)) · F_R(f) (mirrors
/// `jouleon_io::Winding`).
#[derive(Debug, Clone, PartialEq)]
pub struct WindingDto {
    /// DC resistance at 20 °C in Ω (≥ 0).
    pub r_dc_20: f64,
    /// Temperature coefficient of the resistivity at 20 °C in 1/K; `None`: annealed copper
    /// (0.00393 1/K).
    pub alpha_t: Option<f64>,
    /// AC resistance factor F_R(f).
    pub ac_factor: AcFactorDto,
}

/// Variant of an [`AcFactorDto`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AcFactorKind {
    /// F_R ≡ 1.
    None,
    /// Tabulated F_R(f) (`frequencies`, `factors`).
    Table,
    /// Dowell's analytic factor (`dowell`).
    Dowell,
    /// F_R(f) from a `jouleon-fem2d` template, computed on every evaluation (`fem2d`).
    Fem2d,
}

/// Source of F_R(f) (mirrors `jouleon_io::AcFactor`).
#[derive(Debug, Clone, PartialEq)]
pub struct AcFactorDto {
    /// Which variant.
    pub kind: AcFactorKind,
    /// Table: frequencies in Hz (strictly increasing); empty for the other variants.
    pub frequencies: Vec<f64>,
    /// Table: F_R at `frequencies`, dimensionless; empty for the other variants.
    pub factors: Vec<f64>,
    /// Dowell parameters, `Some` iff Dowell.
    pub dowell: Option<DowellDto>,
    /// Field-solver specification, `Some` iff Fem2d.
    pub fem2d: Option<Fem2dAcFactorDto>,
}

/// Dowell winding (mirrors `jouleon_core::losses::DowellWinding`).
#[derive(Debug, Clone, PartialEq)]
pub struct DowellDto {
    /// Layers per winding section m (≥ 1).
    pub layers: u32,
    /// Conductor thickness in m (> 0).
    pub thickness: f64,
    /// Porosity η, dimensionless (0, 1].
    pub porosity: f64,
    /// Resistivity at 20 °C in Ω·m (> 0).
    pub rho_20: f64,
}

/// F_R(f) by a field-solver sweep of a foil winding (mirrors `jouleon_io::Fem2dAcFactor` with
/// `Fem2dWindingModel::FoilWinding`, the only model of format v5).
#[derive(Debug, Clone, PartialEq)]
pub struct Fem2dAcFactorDto {
    /// The foil winding template.
    pub model: FoilWindingDto,
    /// Sweep frequencies in Hz (> 0, strictly increasing, 1 … 256).
    pub frequencies: Vec<f64>,
    /// Refinement level of the solve (0 = base mesh, at most 3).
    pub refinement: u32,
}

/// Parameters of `jouleon_fem2d::templates::foil_winding`.
#[derive(Debug, Clone, PartialEq)]
pub struct FoilWindingDto {
    /// Number of foil layers (1 … 32).
    pub layers: u32,
    /// Foil thickness in m (> 0).
    pub thickness: f64,
    /// Insulation gap between foils in m (≥ 0).
    pub gap: f64,
    /// Foil width (window height) in m (> 0).
    pub width: f64,
    /// Conductivity in S/m (> 0).
    pub sigma: f64,
    /// Relative permeability, dimensionless (> 0).
    pub mu_r: f64,
    /// Mesh fineness, dimensionless (0, 16].
    pub fineness: f64,
}

/// Reference node of the inductor's thermal path (mirrors `jouleon_io::ThermalReference`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ThermalReferenceDto {
    /// The project's ambient temperature.
    Ambient,
    /// The shared heat sink (analytic mode with a shared heat sink only).
    Heatsink,
}

/// Thermal path of the inductor (mirrors `jouleon_io::InductorThermal`).
#[derive(Debug, Clone, PartialEq)]
pub struct InductorThermalDto {
    /// Thermal resistance winding → reference node in K/W (≥ 0).
    pub r_th: f64,
    /// The reference node.
    pub reference: ThermalReferenceDto,
    /// Heat capacity of the inductor in J/K (≥ 0, format v12), used by the mission (mode 4);
    /// `None`: 0 (the inductor follows its loss instantly).
    pub c_th: Option<f64>,
}

/// Losses and temperature of the filter inductor (mirrors `jouleon_io::InductorResult`).
#[derive(Debug, Clone, PartialEq)]
pub struct InductorLoss {
    /// Core loss in W.
    pub core_w: f64,
    /// Winding (copper) loss in W at `t_winding`.
    pub winding_w: f64,
    /// Part of `winding_w` in W evaluated with a clamped F_R table value (a lower bound);
    /// 0 when nothing was clamped.
    pub winding_extrapolated_w: f64,
    /// `true` when the F_R table was extrapolated (show a warning).
    pub winding_extrapolated: bool,
    /// Core + winding loss in W (`jouleon_io::InductorResult::total`).
    pub total_w: f64,
    /// Winding temperature in °C.
    pub t_winding: f64,
    /// Temperature of the thermal reference node in °C.
    pub t_ref: f64,
    /// Fixed-point iterations of the inductor's thermal coupling, count.
    pub iterations: u32,
    /// Steinmetz fit-range warnings of the core loss, display text (format v6).
    pub warnings: Vec<String>,
}

/// A magnetic core material of the built-in library, for the material picker.
#[derive(Debug, Clone, PartialEq)]
pub struct MagneticMaterialInfo {
    /// Library id, e.g. `example-ferrite`.
    pub id: String,
    /// Human readable description.
    pub description: String,
    /// Material class, e.g. `MnZn ferrite`.
    pub material_type: String,
    /// Steinmetz coefficient k in W/m³ (with f in Hz and B̂ in T).
    pub k: f64,
    /// Steinmetz frequency exponent α, dimensionless.
    pub alpha: f64,
    /// Steinmetz flux-density exponent β, dimensionless.
    pub beta: f64,
    /// Lowest frequency of the fit in Hz.
    pub f_min: f64,
    /// Highest frequency of the fit in Hz.
    pub f_max: f64,
}

/// Magnetic core materials of the built-in library (`jouleon_library::builtin_magnetic_materials`).
#[flutter_rust_bridge::frb(sync)]
pub fn list_magnetic_materials() -> Vec<MagneticMaterialInfo> {
    jouleon_library::builtin_magnetic_materials()
        .into_iter()
        .map(|m| MagneticMaterialInfo {
            k: m.steinmetz.k,
            alpha: m.steinmetz.alpha,
            beta: m.steinmetz.beta,
            f_min: m.fit_range.f_min,
            f_max: m.fit_range.f_max,
            id: m.id,
            description: m.description,
            material_type: m.material_type,
        })
        .collect()
}

/// Whether `topology` has a filter inductor that [`StudyDto::inductor`] can describe
/// (`jouleon_io::Study::inductor_slot`): buck, half bridge, boost, full bridge, push-pull.
#[flutter_rust_bridge::frb(sync)]
pub fn study_has_inductor(topology: Topology) -> bool {
    crate::convert::has_inductor(topology)
}

/// Inductance in H of the filter inductor that gives the ripple of the project's operating point
/// (`jouleon_io::study_inductor_waveform`): the target of a turns / gap proposal. `None` for a
/// study without a filter inductor or an operating point the core rejects.
#[flutter_rust_bridge::frb(sync)]
pub fn study_inductance(project: ProjectDto) -> Option<f64> {
    let p = crate::convert::to_project(&project).ok()?;
    Some(jouleon_io::study_inductor_waveform(&p).ok()?.l)
}

/// Whether `topology` has an output capacitor ([`LossBalance::capacitor`],
/// [`SimulationDto::c_out`], [`SimulationDto::esr`]): buck, half bridge, boost, full bridge,
/// flyback, push-pull.
#[flutter_rust_bridge::frb(sync)]
pub fn study_has_output_capacitor(topology: Topology) -> bool {
    crate::convert::has_output_capacitor(topology)
}

/// Default inductor for a study: the values of the example file
/// `crates/jouleon-io/tests/data/v5_buck_inductor_table.jouleon` (library material
/// `example-ferrite`) without an AC factor (F_R ≡ 1).
#[flutter_rust_bridge::frb(sync)]
pub fn inductor_new() -> InductorDto {
    crate::inductor::from_io(&crate::inductor::default_inductor())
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

/// Output capacitor at the operating point (mirrors `jouleon_io::CapacitorResult`).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CapacitorLoss {
    /// RMS current in A.
    pub i_rms: f64,
    /// Loss ESR·I_rms² in W; 0 without an ESR ([`SimulationDto::esr`]).
    pub esr_w: f64,
    /// Peak-to-peak output voltage ripple in V; `None` in the analytic mode without
    /// [`SimulationDto::c_out`], where the template has no nominal value for it.
    pub v_ripple: Option<f64>,
}

/// Where a loss result counts the reverse recovery of a position (jouleon/jouleon#466), from the turn-on basis of
/// the core and the record of the part.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RecoveryPlace {
    /// `reverse_recovery_w` is the value; it can be 0.
    OwnValue,
    /// Contained in the switching loss: the turn-on energy was measured with a recovery.
    InSwitching,
    /// No recovery: the freewheeling device of a hard turn-on, or the device itself, stores no charge.
    Absent,
    /// The turn-on energy was measured without the recovery of the freewheeling device; the result has a warning.
    NotCounted,
    /// The data of the parts do not say whether the turn-on energy has the recovery of this position; the result has
    /// a warning.
    Unknown,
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
    /// Where the reverse recovery of this position is counted.
    pub recovery: RecoveryPlace,
    /// Sum of the three loss components above in W.
    pub total_w: f64,
    /// Junction temperature in °C at the electro-thermal steady state.
    pub t_j: f64,
    /// Maximum junction temperature T_j,max of the part in °C (library rating); `None` when
    /// the part does not state it. `t_j` above it gives an entry in the result's warnings.
    pub t_j_max: Option<f64>,
}

/// Result of [`project_evaluate`] (mirrors `jouleon_io::ProjectResult`).
#[derive(Debug, Clone, PartialEq)]
pub struct LossBalance {
    /// One entry per device, in study order (buck / half bridge: high side, low side;
    /// B6: six IGBTs, then six diodes).
    pub devices: Vec<DeviceLoss>,
    /// Total loss in W: all devices plus the inductor, the clamp and the output capacitor's ESR
    /// loss where the project has them (`jouleon_io::ProjectResult::total_loss`).
    pub total_w: f64,
    /// Heat-sink temperature in °C for a shared heat sink, `None` for per-device paths.
    pub t_sink: Option<f64>,
    /// Efficiency, dimensionless (0 … 1); `None` while the core does not define it.
    pub efficiency: Option<f64>,
    /// Losses and temperature of the filter inductor; `None` without an inductor. Included in
    /// `total_w` and `efficiency`.
    pub inductor: Option<InductorLoss>,
    /// Loss of the RCD clamp of a flyback in W (`jouleon_io::ProjectResult::clamp_loss`);
    /// `None` for every other study. Included in `total_w` and `efficiency`, so the devices,
    /// the inductor, the capacitor and the clamp add up to the total.
    pub clamp_w: Option<f64>,
    /// Current, ESR loss and voltage ripple of the output capacitor; `None` for a topology
    /// without one. Its loss is included in `total_w` and `efficiency`.
    pub capacitor: Option<CapacitorLoss>,
    /// Model validity warnings, display text (format v6, `jouleon_io::loss_warning_message`):
    /// inductor core outside its Steinmetz fit range or saturated, analytic buck beyond the
    /// CCM boundary, junction temperature above T_j,max.
    /// The values are computed anyway.
    pub warnings: Vec<String>,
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
    /// Phase shift φ in rad (DAB).
    PhaseShift,
    /// Transformer turns ratio N_p/N_s, dimensionless (isolated templates).
    TurnsRatio,
    /// Series / leakage inductance in H referred to the primary (DAB `l_s`, full bridge and
    /// flyback `l_lk`, CLLC `l_r1`, bidirectional CLL `l_s`).
    SeriesInductance,
    /// Magnetizing inductance in H referred to the primary (flyback, CLLC, bidirectional CLL).
    MagnetizingInductance,
    /// Resonant capacitance in F on the primary side (CLLC `c_r1`, bidirectional CLL `c_s`).
    ResonantCapacitance,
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

/// Reads a `.jouleon` project file (any supported format version, migrated to v7) with its
/// embedded components; the simulation section is dropped (use [`project_file_from_json`] to
/// keep it).
#[flutter_rust_bridge::frb(sync)]
pub fn project_from_json(json: String) -> Result<ProjectDto, String> {
    let doc = jouleon_io::ProjectDocument::from_json(&json).map_err(|e| e.to_string())?;
    crate::convert::from_document(&doc)
}

/// `true` if `json` is a project file that this Jouleon cannot open because a newer Jouleon
/// wrote it (format version above the supported one, `jouleon_io::IoError::is_newer_version`).
/// The app shows "made with a newer Jouleon, please update" for it instead of the parse error.
#[flutter_rust_bridge::frb(sync)]
pub fn project_json_is_newer_version(json: String) -> bool {
    matches!(jouleon_io::ProjectDocument::from_json(&json), Err(e) if e.is_newer_version())
}

/// Writes `project` as `.jouleon` JSON (current format version, analytic mode, with its
/// embedded components). Errors if the DTO is inconsistent or the project fails the structural
/// checks of `jouleon_io`.
#[flutter_rust_bridge::frb(sync)]
pub fn project_to_json(project: ProjectDto) -> Result<String, String> {
    crate::convert::to_document(&project)?
        .to_json()
        .map_err(|e| e.to_string())
}

/// Structural checks of `project` (consistent DTO variants, unique and resolvable ids, finite
/// numbers, valid embedded components). Physical validity is checked by the core in
/// [`project_evaluate`].
#[flutter_rust_bridge::frb(sync)]
pub fn project_validate(project: ProjectDto) -> Result<(), String> {
    crate::convert::to_document(&project)?
        .validate()
        .map_err(|e| e.to_string())
}

/// Evaluates the project's study at its electro-thermal steady state via
/// `jouleon_io::evaluate_document` (placements resolve to the embedded components first, then
/// to the built-in library). `esr` in Ω and `c_out` in F: output capacitor of the file's
/// simulation settings ([`SimulationDto::esr`], [`SimulationDto::c_out`]), for its loss and
/// voltage ripple. Async on the Dart side.
pub fn project_evaluate(
    project: ProjectDto,
    esr: Option<f64>,
    c_out: Option<f64>,
) -> Result<LossBalance, String> {
    let mut doc = crate::convert::to_document(&project)?;
    doc.project.simulation.esr = esr;
    doc.project.simulation.c_out = c_out;
    let r = jouleon_io::evaluate_document(&doc).map_err(|e| e.to_string())?;
    Ok(crate::convert::balance(&doc.project, r))
}

/// The components embedded in `project`, for display (layout of [`list_components`]: MOSFETs,
/// IGBT records, then the antiparallel diode of every IGBT record; origin
/// [`ComponentOriginDto::Project`]). Errors: `components_json` is not a valid library.
#[flutter_rust_bridge::frb(sync)]
pub fn project_components(project: ProjectDto) -> Result<Vec<ComponentInfo>, String> {
    let lib = crate::components::to_io(&project.components_json)?;
    Ok(crate::components::infos(
        &lib,
        ComponentOriginDto::Project,
        true,
    ))
}

/// Every component a placement of `project` may use, for the part pickers, in the layout of
/// [`list_components`] per source: the built-in library, then the project's embedded
/// components, then the records of the user library `user_library_json` (`None`: none) that
/// the project does not embed yet (an embedded copy wins over the library record with the same
/// id). Every id is listed from one source only: a real part number can also be in the built-in
/// library, then the built-in part is left out, because the own record counts. The other way
/// round for a user record that `project` cannot use: the id of a built-in example part, or of a
/// built-in part that a placement uses. Errors: invalid `components_json` or user library.
#[flutter_rust_bridge::frb(sync)]
pub fn project_part_choices(
    project: ProjectDto,
    user_library_json: Option<String>,
) -> Result<Vec<ComponentInfo>, String> {
    let embedded = crate::components::to_io(&project.components_json)?;
    let mut user = match user_library_json {
        Some(json) => jouleon_library::read_library(&json).map_err(|e| e.to_string())?,
        None => jouleon_library::Library::default(),
    };
    user.parts.retain(|s| embedded.record(&s.id).is_none());
    user.igbts.retain(|r| embedded.record(&r.id).is_none());
    let mut out = list_components();
    let keeps_builtin = |id: &str| {
        out.iter().any(|c| {
            c.id == id && (c.is_example || project.parts.iter().any(|p| p.library_id == id))
        })
    };
    user.parts.retain(|s| !keeps_builtin(&s.id));
    user.igbts.retain(|r| !keeps_builtin(&r.id));
    out.retain(|c| embedded.record(&c.id).is_none() && user.record(&c.id).is_none());
    out.extend(crate::components::infos(
        &embedded,
        ComponentOriginDto::Project,
        true,
    ));
    out.extend(crate::components::infos(
        &user,
        ComponentOriginDto::UserLibrary,
        true,
    ));
    Ok(out)
}

/// Copy of `project` with the record `component_id` of the user library `user_library_json`
/// embedded (copied into `components_json`), so that a placement can use it and the project
/// file stays self-contained. Does not change any placement. A component the project already
/// embeds under this id is kept unchanged. Errors: invalid user library or `components_json`,
/// no such record, or a record the project format refuses (e.g. an id of a built-in example part).
#[flutter_rust_bridge::frb(sync)]
pub fn project_embed_component(
    project: ProjectDto,
    user_library_json: String,
    component_id: String,
) -> Result<ProjectDto, String> {
    let user = jouleon_library::read_library(&user_library_json).map_err(|e| e.to_string())?;
    crate::components::embed(&project, &user, &component_id)
}

/// Copy of `project` without the embedded components that no placement uses (the app calls
/// it before saving). Errors: invalid `components_json`.
#[flutter_rust_bridge::frb(sync)]
pub fn project_drop_unused_components(project: ProjectDto) -> Result<ProjectDto, String> {
    crate::components::drop_unused(&project)
}

/// Evaluates the project at `n` linearly spaced values of `param` from `from` to `to`
/// (both included; `n` = 1 gives `from` only), each by `jouleon_io::evaluate_document` with
/// the project's embedded components. A wrapper of the project sweep
/// (`jouleon_io::sweep_project_with`, one explicit-values axis), kept for one release; new code
/// uses `project_sweep_grid_controlled`. Async on the Dart side.
///
/// Errors (whole sweep): inconsistent or structurally invalid project, `param` not part of the
/// topology, non-finite `from`/`to`, `n` = 0 or `n` > 10 000. A calculation that fails at one
/// value is reported in that [`SweepPoint::error`] and the sweep continues.
///
/// `esr` in Ω: series resistance of the output capacitor ([`SimulationDto::esr`]), its loss
/// counts in every point.
pub fn project_sweep(
    project: ProjectDto,
    param: SweepParam,
    from: f64,
    to: f64,
    n: u32,
    esr: Option<f64>,
) -> Result<Vec<SweepPoint>, String> {
    if !(from.is_finite() && to.is_finite()) {
        return Err(format!("sweep range {from} … {to} is not finite"));
    }
    if n == 0 || n > MAX_SWEEP_POINTS {
        return Err(format!(
            "number of sweep points must be 1 … {MAX_SWEEP_POINTS}, got {n}"
        ));
    }
    let mut doc = crate::convert::to_document(&project)?;
    doc.project.simulation.esr = esr;
    doc.validate().map_err(|e| e.to_string())?;
    let base = &doc.project;
    // Fails early if the topology has no such parameter.
    crate::convert::with_param(base, param, from)?;
    // Linear spacing; the last point is `to` exactly.
    let values: Vec<f64> = (0..n)
        .map(|k| {
            if n > 1 && k + 1 == n {
                to
            } else {
                from + (to - from) * f64::from(k) / f64::from((n - 1).max(1))
            }
        })
        .collect();
    let sweep = jouleon_io::ProjectSweep {
        axes: vec![jouleon_io::ProjectSweepAxis {
            target: jouleon_io::SweepTarget::Project(crate::convert::sweep_param_to_io(param)),
            range: jouleon_io::SweepRange::Values(values),
        }],
        outputs: Vec::new(),
    };
    let r = jouleon_io::sweep_project_with(
        &doc,
        &sweep,
        None,
        &mut |_| jouleon_core::circuit::Control::Continue,
        &mut |_| jouleon_core::circuit::Control::Continue,
    )
    .map_err(|e| e.to_string())?;
    r.points
        .into_iter()
        .map(|pt| {
            let value = pt.x[0];
            Ok(match (pt.result, pt.error) {
                (Some(jouleon_io::SweepPointResult::Template(res)), None) => {
                    let p = crate::convert::with_param(base, param, value)?;
                    SweepPoint {
                        value,
                        balance: Some(crate::convert::balance(&p, *res)),
                        error: None,
                    }
                }
                (_, error) => SweepPoint {
                    value,
                    balance: None,
                    error: Some(error.unwrap_or_else(|| "not a template study".into())),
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
    /// Output capacitance in F (> 0): required in modes 2 and 3 (full bridge and push-pull:
    /// nominal value when `None`), for the output ripple and the schematic in mode 1.
    pub c_out: Option<f64>,
    /// Equivalent series resistance of the output capacitor in Ω (≥ 0, format v15), used in
    /// every mode; `None`: no ESR loss.
    pub esr: Option<f64>,
    /// B6, modes 2 and 3: output (fundamental) frequency in Hz (> 0), required there.
    pub f_out: Option<f64>,
}

/// A whole project file: project inputs with embedded components plus simulation section
/// (mirrors `jouleon_io::ProjectDocument`, format version 7).
#[derive(Debug, Clone, PartialEq)]
pub struct ProjectFileDto {
    /// Parts, thermal setup, study and embedded components.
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
    /// Wall-clock computation time of the run in s, measured on the Rust side around the
    /// evaluation (all electro-thermal iterations, waveforms included); `None` in the web
    /// demo (no clock on wasm32). Depends on the machine.
    pub compute_time_s: Option<f64>,
}

/// What a waveform signal measures.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SignalKind {
    /// Node voltage against ground in V.
    NodeVoltage,
    /// Element current (a → b) in A.
    ElementCurrent,
    /// Port current of a field device (into its + terminal) in A.
    PortCurrent,
    /// Port voltage of a field device (v_+ − v_−) in V.
    PortVoltage,
    /// Power in W (e.g. the ohmic loss of a field device).
    Power,
    /// Energy in J (e.g. the stored magnetic energy of a field device).
    Energy,
    /// Temperature in °C of a junction or of a thermal net.
    Temperature,
    /// Signal of a controller script: a measured value (V or A), a duty cycle or another number
    /// of the script (no unit), constant from sample to sample.
    Controller,
}

/// One signal of a [`PeriodicWaveforms`].
#[derive(Debug, Clone, PartialEq)]
pub struct SignalInfo {
    /// Display name, `V(<node>)` or `I(<element>)` with the template's names, `ctrl(<name>)`
    /// for a signal of a controller.
    pub name: String,
    /// SI unit of the signal, `V` or `A`; empty without a unit.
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
    /// Samples of the signals after the element currents (controller), on the same time base.
    pub(crate) more: Vec<Vec<f64>>,
    /// The circuit of the run, for a closer look at an edge ([`crate::detail`]).
    pub(crate) circuit: Option<jouleon_core::circuit::Circuit>,
    /// Its switching edges, listed at the first question ([`crate::detail`]).
    pub(crate) edges: std::sync::OnceLock<Vec<jouleon_io::detail::GateEdge>>,
}

impl PeriodicWaveforms {
    /// Period T in s (the x range is 0 … T).
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn period(&self) -> f64 {
        self.period
    }

    /// The signals, in index order of [`Self::decimate`]: node voltages, then element
    /// currents, then the signals of a controller.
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
        let y = self
            .signal(index as usize)
            .ok_or_else(|| format!("signal index {index} out of range"))?;
        let d =
            crate::decimate::decimate_min_max(&self.result.times, y, x_min, x_max, width as usize);
        Ok(series(d))
    }

    /// Samples of signal `k` (see [`Self::signals`]).
    fn signal(&self, k: usize) -> Option<&[f64]> {
        self.result
            .node_voltages
            .iter()
            .chain(&self.result.element_currents)
            .chain(&self.more)
            .nth(k)
            .map(Vec::as_slice)
    }

    /// Cursor read-out of signal `index`, like [`Waveform::readout`] (x in s). Errors for an
    /// index out of range.
    #[flutter_rust_bridge::frb(sync)]
    pub fn readout(
        &self,
        index: u32,
        x_a: Option<f64>,
        x_b: Option<f64>,
        x_min: f64,
        x_max: f64,
    ) -> Result<SignalReadout, String> {
        let y = self
            .signal(index as usize)
            .ok_or_else(|| format!("signal index {index} out of range"))?;
        Ok(crate::plot::readout(
            &self.result.times,
            y,
            x_a,
            x_b,
            x_min,
            x_max,
        ))
    }

    /// Every sample of signal `index` with `x_min ≤ t ≤ x_max` (s), undecimated, for export.
    #[flutter_rust_bridge::frb(sync)]
    pub fn samples_in(
        &self,
        index: u32,
        x_min: f64,
        x_max: f64,
    ) -> Result<DecimatedSeries, String> {
        let y = self
            .signal(index as usize)
            .ok_or_else(|| format!("signal index {index} out of range"))?;
        Ok(crate::plot::samples_in(&self.result.times, y, x_min, x_max))
    }

    /// Computed signal from `expr` over [`Self::signals`] (by name, e.g.
    /// `V(out) - V(out_n)`), on the same time base; see `jouleon_core::circuit::signal_expr`.
    /// Errors with the parser's message.
    #[flutter_rust_bridge::frb(sync)]
    pub fn compute_signal(&self, expr: String) -> Result<ComputedSignal, String> {
        crate::plot::compute(
            &self.result.times,
            &self.signals,
            |k| self.signal(k).unwrap_or(&[]),
            &expr,
        )
    }
}

pub(crate) fn series(d: crate::decimate::Decimated) -> DecimatedSeries {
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

// ---------------------------------------------------------------------------------------------
// Template registry (format v11, `jouleon_io::registry`): the app builds its project forms
// from it. Data only; the ranges are form hints, the core checks validity when it calculates.
// ---------------------------------------------------------------------------------------------

/// Group of a template in the "new project" dialog (mirrors `jouleon_io::TemplateGroup`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TemplateGroupDto {
    /// Non-isolated DC-DC converters (buck, boost, half bridge).
    NonIsolated,
    /// Isolated DC-DC converters (DAB, full bridge, flyback, push-pull).
    Isolated,
    /// Resonant isolated DC-DC converters (CLLC, bidirectional CLL).
    Resonant,
    /// DC-AC inverters (B6).
    Inverter,
}

/// One operating-point input of a template (mirrors `jouleon_io::TemplateParameter`).
#[derive(Debug, Clone, PartialEq)]
pub struct TemplateParameterDto {
    /// Field name in `study.operating_point` (e.g. `phase_shift`).
    pub key: String,
    /// Formula symbol, language neutral (e.g. `φ`, `V_in`).
    pub symbol: String,
    /// SI unit symbol (`V`, `A`, `Hz`, `H`, `F`, `rad`, `1` for dimensionless).
    pub unit: String,
    /// Lower bound of the valid range in `unit` (`-inf`: none).
    pub min: f64,
    /// `true` if `min` itself is valid.
    pub min_inclusive: bool,
    /// Upper bound of the valid range in `unit` (`inf`: none).
    pub max: f64,
    /// `true` if `max` itself is valid.
    pub max_inclusive: bool,
    /// Value of a new project in `unit`; `None`: absent (optional parameters only).
    pub default_value: Option<f64>,
    /// `true` if the value may be absent.
    pub optional: bool,
    /// Translation key `template.<topology>.<key>` (ARB key: its lowerCamelCase).
    pub label_key: String,
    /// The project parameter of sweeps, optimizer and load profiles for this field.
    pub parameter: Option<crate::params::ProjectParameterDto>,
    /// The allowed values of an enum parameter (e.g. `direction`: forward, reverse), empty for
    /// a numeric parameter. An enum parameter has no unit and range (`unit` is empty,
    /// `default_value` is `None`) and is stored in [`TemplateStudyDto::choices`].
    pub choices: Vec<TemplateChoiceDto>,
    /// Key of the default among `choices`; `None` for a numeric parameter.
    pub default_choice: Option<String>,
}

/// One allowed value of an enum parameter of a template (mirrors
/// `jouleon_io::TemplateChoice`).
#[derive(Debug, Clone, PartialEq)]
pub struct TemplateChoiceDto {
    /// The value in the project file (e.g. `reverse`).
    pub key: String,
    /// Translation key `template.<topology>.<parameter>.<key>` (ARB key: its lowerCamelCase).
    pub label_key: String,
}

/// One part role of a template (mirrors `jouleon_io::TemplateRole`).
#[derive(Debug, Clone, PartialEq)]
pub struct TemplateRoleDto {
    /// Field name in the study (e.g. `primary`).
    pub key: String,
    /// Position names in order (e.g. `a_upper`); empty: a single part.
    pub positions: Vec<String>,
    /// Number of parts (1 for a single part, else the number of positions).
    pub count: u32,
    /// Allowed device classes; the first one is the default.
    pub kinds: Vec<DeviceKind>,
    /// Library id of the parts of a new project (an `example-*` part).
    pub default_library_id: String,
    /// Translation key `template.<topology>.role.<key>`.
    pub label_key: String,
}

/// Registry entry of a converter template (mirrors `jouleon_io::TemplateInfo`).
#[derive(Debug, Clone, PartialEq)]
pub struct TemplateInfoDto {
    /// The topology of the template's studies.
    pub topology: Topology,
    /// The study's `type` tag in the project file (e.g. `full_bridge`).
    pub key: String,
    /// Group in the "new project" dialog.
    pub group: TemplateGroupDto,
    /// Translation key `template.<topology>.name`.
    pub label_key: String,
    /// Translation key of the group, `template.group.<group>`.
    pub group_label_key: String,
    /// Name of a new project (English).
    pub default_name: String,
    /// `false` while the model is not implemented: the study opens and saves, but evaluating
    /// it fails ("not available yet" in the app).
    pub implemented: bool,
    /// Id of the open task that implements the template, `None` once done.
    pub task: Option<String>,
    /// Simulation modes the template offers (planned ones while not implemented).
    pub modes: Vec<SimulationModeDto>,
    /// Operating-point inputs, in form order.
    pub parameters: Vec<TemplateParameterDto>,
    /// Part roles, in the device order of the results.
    pub roles: Vec<TemplateRoleDto>,
}

/// Every converter template of the registry (`jouleon_io::templates`), in dialog order:
/// buck, half bridge, B6, then the v2.3.0 templates.
#[flutter_rust_bridge::frb(sync)]
pub fn template_registry() -> Vec<TemplateInfoDto> {
    jouleon_io::templates()
        .iter()
        .map(crate::convert::template_info_dto)
        .collect()
}

/// The registry entry of `topology`; `None` for [`Topology::Circuit`].
#[flutter_rust_bridge::frb(sync)]
pub fn converter_template_info(topology: Topology) -> Option<TemplateInfoDto> {
    crate::convert::template_topology(topology).map(|t| crate::convert::template_info_dto(t.info()))
}

/// The schematic of the template study of `project`, laid out from its operating point and
/// parts, with the values of the library parts and the default simulation inputs
/// (`jouleon_io::schematic::templates::project_template_schematic`). It is what a template
/// project stores in [`StudyDto::schematic`] ([`project_file_refresh_template_schematic`] uses
/// the file's simulation inputs as well). Errors for an own-circuit study and, while the
/// layout of the template is not implemented yet, with "not supported: …".
#[flutter_rust_bridge::frb(sync)]
pub fn project_template_schematic(
    project: ProjectDto,
) -> Result<crate::schematic::SchematicDto, String> {
    let doc = crate::convert::to_document(&project)?;
    jouleon_io::schematic::templates::project_template_schematic(&doc.project, &doc.components)
        .map(|s| crate::schematic::from_io(&s))
        .map_err(|e| e.to_string())
}

/// `file` with the stored schematic of its template study laid out again from the operating
/// point, the parts and the simulation inputs (`jouleon_io::Project::refresh_template_schematic`):
/// the app calls it after every edit of a template project, so that `study.schematic` always
/// matches the study. An own-circuit project is returned unchanged. Errors (the project is
/// unchanged then): a template without a layout yet ("not supported: …"), or an operating point
/// the core rejects, e.g. no ripple given.
#[flutter_rust_bridge::frb(sync)]
pub fn project_file_refresh_template_schematic(
    file: ProjectFileDto,
) -> Result<ProjectFileDto, String> {
    let mut doc = crate::sim::to_document(&file)?;
    doc.refresh_template_schematic()
        .map_err(|e| e.to_string())?;
    crate::sim::from_document(&doc)
}

/// The own-circuit project made from the template project `file` ("edit as my own circuit",
/// `jouleon_io::Project::to_circuit_project`): its study is the template's schematic with a
/// periodic-steady-state analysis over the template period, the parts the schematic uses and
/// their thermal setup are kept. Errors for an own-circuit project, for a template without a
/// layout yet and for an operating point the core rejects.
#[flutter_rust_bridge::frb(sync)]
pub fn project_file_template_to_circuit(file: ProjectFileDto) -> Result<ProjectFileDto, String> {
    let doc = crate::sim::to_document(&file)?;
    let circuit = doc.to_circuit_document().map_err(|e| e.to_string())?;
    crate::sim::from_document(&circuit)
}

/// Reads a `.jouleon` file (any supported format version, migrated to v7) with its
/// simulation section and embedded components (older versions: analytic mode, no
/// components). For a file written by a newer Jouleon see [`project_json_is_newer_version`].
#[flutter_rust_bridge::frb(sync)]
pub fn project_file_from_json(json: String) -> Result<ProjectFileDto, String> {
    let doc = jouleon_io::ProjectDocument::from_json(&json).map_err(|e| e.to_string())?;
    crate::sim::from_document(&doc)
}

/// Writes `file` as `.jouleon` JSON (current format version), keeping the simulation
/// section and the embedded components. Errors like [`project_to_json`], or for a non-finite
/// simulation option.
#[flutter_rust_bridge::frb(sync)]
pub fn project_file_to_json(file: ProjectFileDto) -> Result<String, String> {
    crate::sim::to_document(&file)?
        .to_json()
        .map_err(|e| e.to_string())
}

/// Structural checks of `file`: [`project_validate`] plus finite simulation options.
#[flutter_rust_bridge::frb(sync)]
pub fn project_file_validate(file: ProjectFileDto) -> Result<(), String> {
    let doc = crate::sim::to_document(&file)?;
    doc.validate().map_err(|e| e.to_string())?;
    doc.project.simulation.validate().map_err(|e| e.to_string())
}

/// Evaluates `file` in its own mode via `jouleon_io::evaluate_document` (with its embedded
/// components): loss balance plus the solver statistics of the switching / shooting modes.
/// Async on the Dart side (bridge worker pool), so the UI never blocks.
pub fn project_run(file: ProjectFileDto) -> Result<SimulationRun, String> {
    let doc = crate::sim::to_document(&file)?;
    let clock = crate::run::RunClock::start();
    let r = jouleon_io::evaluate_document(&doc).map_err(|e| e.to_string())?;
    let compute_time_s = clock.elapsed_s();
    let mode = crate::sim::mode_from_io(r.mode);
    let periodic = r.periodic.as_ref().map(crate::sim::stats);
    Ok(SimulationRun {
        balance: crate::convert::balance(&doc.project, r),
        mode,
        periodic,
        compute_time_s,
    })
}

/// One period of the periodic steady state of `file` (switching or shooting mode): the core's
/// `PeriodicResult` of `jouleon_io::evaluate_document_with_waveforms`, i.e. the same
/// calculation as [`project_run`], run again. Errors for the analytic mode (it has no
/// waveforms) and with the errors of [`project_run`]. Async on the Dart side.
pub fn project_waveforms(file: ProjectFileDto) -> Result<PeriodicWaveforms, String> {
    let doc = crate::sim::to_document(&file)?;
    if doc.project.simulation.mode == jouleon_io::SimulationMode::Analytic {
        return Err("the analytic mode has no waveforms".into());
    }
    let e = jouleon_io::evaluate_document_with_waveforms(&doc).map_err(|e| e.to_string())?;
    e.periodic
        .map(crate::sim::waveforms)
        .ok_or_else(|| "the run returned no waveforms".into())
}

// ---------------------------------------------------------------------------------------------
// Cancellable runs (mode 2/3) with progress
//
// `RunControl` is shared between the run (bridge worker thread) and the UI isolate: the UI
// sets the cancel flag, the run's observer (`jouleon_io::evaluate_file_with_waveforms_observed`
// → the core's `simulate_periodic_observed`) reads it after every accepted step and stores
// its progress. The core stays thread-free; the atomics live here.
// ---------------------------------------------------------------------------------------------

/// Cancel flag and progress of one [`project_run_controlled`] call. Opaque in Dart; create
/// one per run.
#[flutter_rust_bridge::frb(opaque)]
#[derive(Debug)]
pub struct RunControl {
    pub(crate) state: crate::run::RunState,
}

/// Progress of a running switching / shooting simulation (from the core's `Progress`).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct RunProgress {
    /// Total simulated time since the run started in s (all period integrations).
    pub t_simulated: f64,
    /// Index of the current one-period integration, count.
    pub period: u64,
    /// Newton shooting iterations of the current steady-state solve, count (0 for brute force).
    pub shooting_iteration: u64,
    /// Number of observer calls (accepted steps) so far, count.
    pub steps: u64,
}

impl RunControl {
    /// New control: not cancelled, no progress.
    #[flutter_rust_bridge::frb(sync)]
    pub fn new() -> RunControl {
        RunControl {
            state: crate::run::RunState::default(),
        }
    }

    /// Asks the run to stop at its next step; it then returns the error "cancelled by the
    /// caller" and [`RunControl::is_cancelled`] is `true`.
    #[flutter_rust_bridge::frb(sync)]
    pub fn cancel(&self) {
        self.state.cancel();
    }

    /// `true` after [`RunControl::cancel`].
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn is_cancelled(&self) -> bool {
        self.state.is_cancelled()
    }

    /// Latest progress of the run (zeros before the first step and in the analytic mode).
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn progress(&self) -> RunProgress {
        self.state.progress()
    }
}

/// Result of [`project_run_controlled`]: the loss balance and, in the switching / shooting
/// modes, the one-period waveforms of the same run.
pub struct ProjectRunOutput {
    /// Loss balance, mode and solver statistics (as [`project_run`]).
    pub run: SimulationRun,
    /// Waveforms of the steady-state period; `None` in the analytic mode.
    pub waveforms: Option<PeriodicWaveforms>,
}

/// Evaluates `file` in its own mode by
/// `jouleon_io::evaluate_document_with_waveforms_observed` (with its embedded components):
/// the balance of [`project_run`] plus the waveforms of the same run (no second run), with
/// cancel and progress through `control`. Async on the Dart side. A cancelled run returns an
/// error and `control.is_cancelled` is `true`.
pub fn project_run_controlled(
    file: ProjectFileDto,
    control: &RunControl,
) -> Result<ProjectRunOutput, String> {
    let doc = crate::sim::to_document(&file)?;
    let clock = crate::run::RunClock::start();
    let e = jouleon_io::evaluate_document_with_waveforms_observed(&doc, &mut |p| {
        control.state.observe(p)
    })
    .map_err(|e| e.to_string())?;
    let compute_time_s = clock.elapsed_s();
    let mode = crate::sim::mode_from_io(e.result.mode);
    let periodic = e.result.periodic.as_ref().map(crate::sim::stats);
    Ok(ProjectRunOutput {
        run: SimulationRun {
            balance: crate::convert::balance(&doc.project, e.result),
            mode,
            periodic,
            compute_time_s,
        },
        waveforms: e.periodic.map(crate::sim::waveforms),
    })
}

// ---------------------------------------------------------------------------------------------
// 2D field templates (`jouleon-fem2d`)
//
// Field maps, R_ac(f) sweeps and capacitances are computed by `jouleon-fem2d`; the functions
// below build the template from the DTO, call the solver and copy its result. Mapping code in
// `crate::field`.
// ---------------------------------------------------------------------------------------------

/// Eddy-current conductor templates of `jouleon_fem2d::templates::eddy` (planar, per unit
/// length, loop current with return).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EddyTemplateKind {
    /// `round_wire(radius, r_return, …)`: solid wire with a coaxial return.
    RoundWire,
    /// `tube(r_inner, r_outer, r_return, …)`.
    Tube,
    /// `two_wire(radius, distance, …)`: two parallel wires (proximity effect).
    TwoWire,
    /// `foil_winding(layers, thickness, gap, width, …)`: Dowell's foil stack in a core window.
    FoilWinding,
    /// `busbar(width, thickness, r_return, …)`: rectangular bar with a coaxial return.
    Busbar,
    /// `busbar_pair(width, thickness, gap, …)`: two bars that face each other, with +I and −I.
    BusbarPair,
}

/// Parameters of an eddy-current template. The dimensions the template of `kind` uses must be
/// `Some`, all others `None`.
#[derive(Debug, Clone, PartialEq)]
pub struct EddyTemplateDto {
    /// Which template.
    pub kind: EddyTemplateKind,
    /// Wire radius in m (round wire, two wire).
    pub radius: Option<f64>,
    /// Radius of the coaxial return in m (round wire, tube, busbar).
    pub r_return: Option<f64>,
    /// Inner radius in m (tube).
    pub r_inner: Option<f64>,
    /// Outer radius in m (tube).
    pub r_outer: Option<f64>,
    /// Centre distance in m (two wire).
    pub distance: Option<f64>,
    /// Number of foil layers (foil winding, 1 … 32).
    pub layers: Option<u32>,
    /// Foil thickness or bar thickness in m (foil winding, busbar).
    pub thickness: Option<f64>,
    /// Insulation gap between foils in m (foil winding).
    pub gap: Option<f64>,
    /// Foil width (window height) or bar width in m (foil winding, busbar).
    pub width: Option<f64>,
    /// Conductivity of the conductor in S/m (> 0).
    pub sigma: f64,
    /// Relative permeability of the conductor, dimensionless (> 0).
    pub mu_r: f64,
    /// Mesh fineness, dimensionless ((0, 16], 1 = template default).
    pub fineness: f64,
}

/// Quantity of a field map (mirrors `jouleon_fem2d::FieldQuantity`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FieldQuantityDto {
    /// Current density magnitude |J| in A/m² (eddy: peak amplitude).
    CurrentDensity,
    /// Ohmic loss density in W/m³ (eddy: time average).
    LossDensity,
    /// Magnetic flux density |B| in T.
    FluxDensity,
    /// Magnetic vector potential A_z in Wb/m.
    VectorPotential,
    /// Electric field magnitude |E| in V/m.
    ElectricField,
    /// Electric potential φ in V.
    Potential,
    /// Temperature T in °C (heat conduction F6; contours are isotherms).
    Temperature,
    /// Heat flux density magnitude |q| = λ·|∇T| in W/m² (heat conduction F6).
    HeatFluxDensity,
    /// Magnetic flux Φ = 2π·r·A_φ in Wb through the circle of radius r (axisymmetric F2;
    /// contours are flux lines).
    MagneticFlux,
}

/// A scalar field on a triangle mesh for display, one value per triangle (from
/// `jouleon_fem2d::FieldMap`, decimated there).
#[derive(Debug, Clone, PartialEq)]
pub struct FieldMapDto {
    /// The quantity of `values`.
    pub quantity: FieldQuantityDto,
    /// Short symbol, e.g. `|J|`.
    pub symbol: String,
    /// SI unit of `values`, e.g. `A/m^2`.
    pub unit: String,
    /// x coordinate of every vertex in m.
    pub xs: Vec<f64>,
    /// y coordinate of every vertex in m.
    pub ys: Vec<f64>,
    /// Vertex indices, three per triangle.
    pub triangles: Vec<u32>,
    /// One value per triangle (unit `unit`).
    pub values: Vec<f64>,
    /// Region id of every triangle.
    pub regions: Vec<u32>,
    /// Smallest value (unit `unit`).
    pub min: f64,
    /// Largest value (unit `unit`).
    pub max: f64,
    /// Region outlines (edges between triangles of different regions and outer boundary
    /// edges) as segments x0, y0, x1, y1 in m, four numbers per segment.
    pub outlines: Vec<f64>,
    /// Triangles of the solved (fine) mesh, count; `triangles.len() / 3` after decimation.
    pub triangles_solved: u32,
}

/// One point of an R_ac(f) sweep (mirrors `jouleon_fem2d::templates::RacPoint`).
#[derive(Debug, Clone, PartialEq)]
pub struct RacPointDto {
    /// Frequency in Hz.
    pub f_hz: f64,
    /// AC resistance per unit length in Ω/m.
    pub r_ac_ohm_per_m: f64,
    /// AC inductance per unit length in H/m.
    pub l_ac_h_per_m: f64,
    /// Resistance factor F_R = R_ac/R_dc, dimensionless.
    pub f_r: f64,
    /// Skin depth in m; `None` at 0 Hz (infinite).
    pub delta_skin_m: Option<f64>,
}

/// Result of [`field2d_rac_sweep`].
#[derive(Debug, Clone, PartialEq)]
pub struct RacSweepDto {
    /// DC resistance per unit length in Ω/m (the f = 0 solve of the same model and level).
    pub r_dc_ohm_per_m: f64,
    /// One point per requested frequency, in request order.
    pub points: Vec<RacPointDto>,
}

/// Largest `max_triangles` of the field-map functions (count).
const MAX_FIELD_TRIANGLES: u32 = 200_000;

/// Field map of an eddy-current template at `f` (Hz, ≥ 0) for the loop current
/// `current_peak` (A, peak phasor): `jouleon_fem2d::templates::EddyCurrentModel::field_map`
/// on refinement level `refinement`, decimated by the solver crate to at most
/// `max_triangles` triangles (1 … 200 000). `quantity` must be CurrentDensity or
/// LossDensity. Async on the Dart side.
pub fn field2d_eddy_field_map(
    template: EddyTemplateDto,
    f: f64,
    quantity: FieldQuantityDto,
    current_peak: f64,
    refinement: u32,
    max_triangles: u32,
) -> Result<FieldMapDto, String> {
    if !(1..=MAX_FIELD_TRIANGLES).contains(&max_triangles) {
        return Err(format!(
            "max_triangles must be 1 … {MAX_FIELD_TRIANGLES}, got {max_triangles}"
        ));
    }
    let model = crate::field::eddy_model(&template)?;
    let full = model
        .field_map(
            f,
            refinement,
            crate::field::quantity_to_fem(quantity),
            current_peak,
            None,
        )
        .map_err(|e| e.to_string())?;
    let solved = full.triangles.len();
    let map = full
        .decimate(max_triangles as usize)
        .map_err(|e| e.to_string())?;
    Ok(crate::field::field_map(&map, solved))
}

/// R_ac(f) of an eddy-current template: `jouleon_fem2d::templates::rac_sweep` at f = 0 and
/// at `frequencies` (Hz, > 0, at most 255) on level `refinement`. Async on the Dart side.
pub fn field2d_rac_sweep(
    template: EddyTemplateDto,
    frequencies: Vec<f64>,
    refinement: u32,
) -> Result<RacSweepDto, String> {
    if frequencies.is_empty() {
        return Err("the sweep needs at least one frequency".into());
    }
    if let Some(f) = frequencies.iter().find(|&&f| !(f > 0.0 && f.is_finite())) {
        return Err(format!("frequency {f} Hz: must be finite and > 0"));
    }
    let model = crate::field::eddy_model(&template)?;
    let mut with_dc = Vec::with_capacity(frequencies.len() + 1);
    with_dc.push(0.0);
    with_dc.extend(frequencies);
    let pts = jouleon_fem2d::templates::rac_sweep(&model, &with_dc, refinement)
        .map_err(|e| e.to_string())?;
    Ok(crate::field::rac(&pts))
}

/// Electrostatic templates of `jouleon_fem2d::templates`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ElectrostaticTemplateKind {
    /// `coax_capacitance(r_inner, r_outer, eps_r, fineness)`: coaxial line.
    Coax,
    /// `microstrip(width, height, 0, eps_r, fineness)`: zero-thickness strip on a substrate.
    Microstrip,
}

/// Parameters of an electrostatic template; the dimensions of `kind` must be `Some`, the
/// others `None`.
#[derive(Debug, Clone, PartialEq)]
pub struct ElectrostaticTemplateDto {
    /// Which template.
    pub kind: ElectrostaticTemplateKind,
    /// Inner conductor radius in m (coax).
    pub r_inner: Option<f64>,
    /// Inner radius of the outer conductor in m (coax).
    pub r_outer: Option<f64>,
    /// Strip width in m (microstrip).
    pub width: Option<f64>,
    /// Substrate thickness in m (microstrip).
    pub height: Option<f64>,
    /// Relative permittivity of the dielectric, dimensionless (> 0).
    pub eps_r: f64,
    /// Mesh fineness, dimensionless ((0, 16]).
    pub fineness: f64,
}

/// Result of [`field2d_electrostatic`].
#[derive(Debug, Clone, PartialEq)]
pub struct ElectrostaticResultDto {
    /// Capacitance per unit length C' in F/m.
    pub c_f_per_m: f64,
    /// Effective permittivity, dimensionless (microstrip only).
    pub eps_eff: Option<f64>,
    /// Characteristic impedance Z0 in Ω (microstrip only).
    pub z0_ohm: Option<f64>,
    /// Field map with the conductor at `voltage` (microstrip: half model x ≥ 0, since
    /// BETA-AI-01); `None` where the template offers none.
    pub field_map: Option<FieldMapDto>,
}

/// Capacitance (and for the microstrip ε_eff, Z0) of an electrostatic template on
/// refinement level `refinement`, plus the field map (|E| or φ, `quantity` ElectricField or
/// Potential) with the conductor at `voltage` (V) where `jouleon-fem2d` provides one,
/// decimated to at most `max_triangles` triangles. Async on the Dart side.
pub fn field2d_electrostatic(
    template: ElectrostaticTemplateDto,
    quantity: FieldQuantityDto,
    voltage: f64,
    refinement: u32,
    max_triangles: u32,
) -> Result<ElectrostaticResultDto, String> {
    if !(1..=MAX_FIELD_TRIANGLES).contains(&max_triangles) {
        return Err(format!(
            "max_triangles must be 1 … {MAX_FIELD_TRIANGLES}, got {max_triangles}"
        ));
    }
    crate::field::electrostatic(
        &template,
        quantity,
        voltage,
        refinement,
        max_triangles as usize,
    )
}

// ---------------------------------------------------------------------------------------------
// Cancellable 2D field solves with progress, nodal potentials and contour lines (BETA-AI-01)
//
// `jouleon-fem2d`'s `*_observed` solves report a monotone fraction done and stop on request;
// the atomics of the control live here (the solver keeps no state).
// ---------------------------------------------------------------------------------------------

/// Cancel flag and progress of one controlled field solve or sweep. Opaque in Dart; create one
/// per call.
#[flutter_rust_bridge::frb(opaque)]
#[derive(Debug)]
pub struct FieldControl {
    pub(crate) state: crate::run::FieldRunState,
}

/// Progress of a running field solve (from `jouleon_fem2d::SolveProgress`).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct FieldProgress {
    /// Fraction of the call done, dimensionless 0 … 1, non-decreasing; 1 when finished.
    pub fraction: f64,
    /// Current step (sweep point, 0 = DC solve; 0 for a single solve), count.
    pub step: u64,
    /// Number of steps of the call, count (0 before the first report).
    pub steps: u64,
    /// Iterations of the current linear solve, count.
    pub iteration: u64,
}

impl FieldControl {
    /// New control: not cancelled, no progress.
    #[flutter_rust_bridge::frb(sync)]
    pub fn new() -> FieldControl {
        FieldControl {
            state: crate::run::FieldRunState::default(),
        }
    }

    /// Asks the solve to stop; it then returns the error "cancelled by the caller" and
    /// [`FieldControl::is_cancelled`] is `true`.
    #[flutter_rust_bridge::frb(sync)]
    pub fn cancel(&self) {
        self.state.cancel();
    }

    /// `true` after [`FieldControl::cancel`].
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn is_cancelled(&self) -> bool {
        self.state.is_cancelled()
    }

    /// Latest progress of the solve.
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn progress(&self) -> FieldProgress {
        self.state.progress()
    }
}

/// Nodal potential of a field solve on the vertices of the accompanying [`FieldMapDto`]
/// (mirrors `jouleon_fem2d::NodalField`): A_z in Wb/m (eddy current: Re(Â)·I at ωt = 0;
/// contours = flux lines) or φ in V (electrostatics; contours = equipotentials).
#[derive(Debug, Clone, PartialEq)]
pub struct NodalFieldDto {
    /// VectorPotential or Potential.
    pub quantity: FieldQuantityDto,
    /// SI unit of `values`, e.g. `Wb/m`.
    pub unit: String,
    /// One value per vertex of the map (`xs`, `ys`), unit `unit`.
    pub values: Vec<f64>,
    /// Smallest value (unit `unit`).
    pub min: f64,
    /// Largest value (unit `unit`).
    pub max: f64,
}

/// One contour level of a [`NodalFieldDto`] (`jouleon_fem2d::IsoLine`).
#[derive(Debug, Clone, PartialEq)]
pub struct IsoLineDto {
    /// Contour value (unit of the nodal field).
    pub level: f64,
    /// Segments x0, y0, x1, y1 in m, four numbers per segment.
    pub segments: Vec<f64>,
}

/// Field map, nodal potential and contour lines of one solve, all on the same decimated mesh.
#[derive(Debug, Clone, PartialEq)]
pub struct FieldMapsDto {
    /// Per-triangle quantity (as [`field2d_eddy_field_map`]).
    pub map: FieldMapDto,
    /// Nodal potential on the vertices of `map`.
    pub nodal: NodalFieldDto,
    /// Contours of `nodal` at evenly spaced levels inside [min, max]
    /// (`NodalField::iso_levels`).
    pub iso_lines: Vec<IsoLineDto>,
}

/// Result of [`field2d_electrostatic_controlled`].
#[derive(Debug, Clone, PartialEq)]
pub struct ElectrostaticMapsDto {
    /// Capacitance per unit length C' in F/m (microstrip: full line).
    pub c_f_per_m: f64,
    /// Effective permittivity, dimensionless (microstrip only).
    pub eps_eff: Option<f64>,
    /// Characteristic impedance Z0 in Ω (microstrip only).
    pub z0_ohm: Option<f64>,
    /// Field map, potential φ and equipotentials with the conductor at the given voltage
    /// (microstrip: half model x ≥ 0, symmetric about x = 0).
    pub maps: FieldMapsDto,
}

/// Largest number of contour lines of the controlled field-map functions (count).
const MAX_ISO_LINES: u32 = 100;

fn check_map_args(max_triangles: u32, iso_lines: u32) -> Result<(), String> {
    if !(1..=MAX_FIELD_TRIANGLES).contains(&max_triangles) {
        return Err(format!(
            "max_triangles must be 1 … {MAX_FIELD_TRIANGLES}, got {max_triangles}"
        ));
    }
    if iso_lines > MAX_ISO_LINES {
        return Err(format!(
            "iso_lines must be 0 … {MAX_ISO_LINES}, got {iso_lines}"
        ));
    }
    Ok(())
}

/// As [`field2d_eddy_field_map`], cancellable with progress through `control`
/// (`EddyCurrentModel::field_map_observed`), plus the nodal vector potential and `iso_lines`
/// flux lines (0 … 100). The map is decimated by `jouleon-fem2d` to at most `max_triangles`
/// (a cap below 64 for a larger mesh is an error). Async on the Dart side.
#[allow(clippy::too_many_arguments)]
pub fn field2d_eddy_field_map_controlled(
    template: EddyTemplateDto,
    f: f64,
    quantity: FieldQuantityDto,
    current_peak: f64,
    refinement: u32,
    max_triangles: u32,
    iso_lines: u32,
    control: &FieldControl,
) -> Result<FieldMapsDto, String> {
    check_map_args(max_triangles, iso_lines)?;
    let model = crate::field::eddy_model(&template)?;
    let maps = model
        .field_map_observed(
            f,
            refinement,
            crate::field::quantity_to_fem(quantity),
            current_peak,
            None,
            &mut |p| control.state.observe(p),
        )
        .map_err(crate::field::fem_error)?;
    let solved = maps.map.triangles.len();
    crate::field::field_maps(maps, solved, max_triangles as usize, iso_lines as usize)
}

/// As [`field2d_rac_sweep`], cancellable with progress through `control`
/// (`jouleon_fem2d::templates::eddy::rac_sweep_observed`, one step per frequency, step 0 the
/// DC solve). Async on the Dart side.
pub fn field2d_rac_sweep_controlled(
    template: EddyTemplateDto,
    frequencies: Vec<f64>,
    refinement: u32,
    control: &FieldControl,
) -> Result<RacSweepDto, String> {
    if frequencies.is_empty() {
        return Err("the sweep needs at least one frequency".into());
    }
    if let Some(f) = frequencies.iter().find(|&&f| !(f > 0.0 && f.is_finite())) {
        return Err(format!("frequency {f} Hz: must be finite and > 0"));
    }
    let model = crate::field::eddy_model(&template)?;
    let mut with_dc = Vec::with_capacity(frequencies.len() + 1);
    with_dc.push(0.0);
    with_dc.extend(frequencies);
    let pts = jouleon_io::field::rac_sweep(&model, &with_dc, refinement, &mut |p| {
        control.state.observe_sweep(p)
    })
    .map_err(crate::field::fem_error)?;
    Ok(crate::field::rac(&pts))
}

/// As [`field2d_electrostatic`] (coax or microstrip; both now with a field map), cancellable
/// with progress through `control` for the field solve, plus the nodal potential φ and
/// `iso_lines` equipotentials (0 … 100). Async on the Dart side.
pub fn field2d_electrostatic_controlled(
    template: ElectrostaticTemplateDto,
    quantity: FieldQuantityDto,
    voltage: f64,
    refinement: u32,
    max_triangles: u32,
    iso_lines: u32,
    control: &FieldControl,
) -> Result<ElectrostaticMapsDto, String> {
    check_map_args(max_triangles, iso_lines)?;
    let e =
        crate::field::electrostatic_observed(&template, quantity, voltage, refinement, &mut |p| {
            control.state.observe(p)
        })?;
    Ok(ElectrostaticMapsDto {
        c_f_per_m: e.c_f_per_m,
        eps_eff: e.eps_eff,
        z0_ohm: e.z0_ohm,
        maps: crate::field::field_maps(
            e.maps,
            e.solved,
            max_triangles as usize,
            iso_lines as usize,
        )?,
    })
}

// ---------------------------------------------------------------------------------------------
// Heat conduction (F6), transient magnetodynamics (F5), free geometry and Gmsh import
// (V12-APP-01)
//
// Every value comes from `jouleon-fem2d` / `jouleon-core`; the functions build the solver input
// from the DTO, call the solver and copy its result. Mapping code in `crate::field_v12`.
// ---------------------------------------------------------------------------------------------

/// Heat-conduction templates of `jouleon_fem2d::templates::thermal` (planar, per unit length).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ThermalTemplateKind {
    /// `insulated_round_wire`: round wire in an insulation annulus, convection on the outer
    /// surface.
    InsulatedRoundWire,
    /// `busbar_on_plate`: busbar on an insulation layer on a heat-spreading plate; the plate's
    /// bottom face is a heat sink, every other surface convects.
    BusbarOnPlate,
}

/// Parameters of a heat-conduction template. The values that the template of `kind` uses must
/// be `Some`, all others `None`.
#[derive(Debug, Clone, PartialEq)]
pub struct ThermalTemplateDto {
    /// Which template.
    pub kind: ThermalTemplateKind,
    /// Wire radius in m (round wire, > 0).
    pub r_wire: Option<f64>,
    /// Outer radius of the insulation in m (round wire, > `r_wire`).
    pub r_insulation: Option<f64>,
    /// Thermal conductivity of the wire in W/(m·K) (round wire, > 0).
    pub lambda_wire: Option<f64>,
    /// Busbar width in m (busbar, > 0).
    pub width: Option<f64>,
    /// Busbar thickness in m (busbar, > 0).
    pub thickness: Option<f64>,
    /// Thickness of the insulation layer under the busbar in m (busbar, > 0).
    pub insulation_thickness: Option<f64>,
    /// Plate width in m (busbar, > `width`).
    pub plate_width: Option<f64>,
    /// Plate thickness in m (busbar, > 0).
    pub plate_thickness: Option<f64>,
    /// Thermal conductivity of the busbar in W/(m·K) (busbar, > 0).
    pub lambda_bar: Option<f64>,
    /// Thermal conductivity of the plate in W/(m·K) (busbar, > 0).
    pub lambda_plate: Option<f64>,
    /// Temperature of the plate's bottom face (heat sink) in °C (busbar, finite).
    pub t_sink_c: Option<f64>,
    /// Thermal conductivity of the insulation in W/(m·K) (both, > 0).
    pub lambda_insulation: f64,
    /// Heat transfer coefficient of the convective surfaces in W/(m²·K) (> 0).
    pub h: f64,
    /// Ambient (fluid) temperature of the convective surfaces in °C (finite).
    pub t_amb_c: f64,
    /// Mesh fineness, dimensionless ((0, 16], 1 = template default).
    pub fineness: f64,
}

/// Heat source of a thermal solve.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ThermalSourceKind {
    /// Uniform heat source density `q_w_per_m3` in the conductor.
    Uniform,
    /// One-way coupling F3 → F6: the time-averaged ohmic loss density of an eddy-current solve
    /// on the thermal model's mesh (`jouleon_fem2d::thermal::eddy_heat_source`) for
    /// `current_rms` at `f_hz` with the conductivity `sigma` (fixed).
    Losses,
    /// Electro-thermal fixed point (`jouleon_fem2d::thermal::solve_electro_thermal`): as
    /// `Losses`, with σ(T) = `sigma`/(1 + `alpha`·(T − 20 °C)) at the conductor's mean
    /// temperature.
    ElectroThermal,
}

/// Heat source of [`field2d_thermal_controlled`]; the values of `kind` must be `Some`.
#[derive(Debug, Clone, PartialEq)]
pub struct ThermalSourceDto {
    /// Which source.
    pub kind: ThermalSourceKind,
    /// Heat source density in the conductor in W/m³ (Uniform, finite).
    pub q_w_per_m3: Option<f64>,
    /// RMS loop current in A (Losses, ElectroThermal; finite; at 0 Hz the DC current).
    pub current_rms: Option<f64>,
    /// Frequency in Hz (Losses, ElectroThermal; finite, ≥ 0).
    pub f_hz: Option<f64>,
    /// Conductivity of the conductor in S/m (Losses: fixed; ElectroThermal: σ_20 at 20 °C;
    /// finite, > 0).
    pub sigma: Option<f64>,
    /// Temperature coefficient of the resistivity at 20 °C in 1/K (ElectroThermal, finite).
    pub alpha: Option<f64>,
}

/// Type of a thermal boundary condition.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ThermalBoundaryKindDto {
    /// Fixed temperature (heat sink).
    FixedTemperature,
    /// Convection to an ambient temperature.
    Convection,
}

/// Heat flow through one boundary of a thermal solve
/// (`ThermalSolution::boundary_heat_w_per_m`).
#[derive(Debug, Clone, PartialEq)]
pub struct ThermalBoundaryHeatDto {
    /// Type of the boundary.
    pub kind: ThermalBoundaryKindDto,
    /// Fixed temperature or ambient temperature in °C.
    pub t_c: f64,
    /// Heat transfer coefficient in W/(m²·K) (convection only).
    pub h: Option<f64>,
    /// Heat flow out of the domain through this boundary in W/m (positive: leaving).
    pub heat_w_per_m: f64,
}

/// Result of [`field2d_thermal_controlled`].
#[derive(Debug, Clone, PartialEq)]
pub struct ThermalResultDto {
    /// Largest vertex temperature in °C.
    pub t_max_c: f64,
    /// Smallest vertex temperature in °C.
    pub t_min_c: f64,
    /// Area mean temperature of the conductor in °C.
    pub conductor_t_c: f64,
    /// Total heat source ∫q dA in W/m.
    pub source_w_per_m: f64,
    /// Energy balance ∫q dA − Σ boundary heat in W/m (solver residual, ≈ 0).
    pub energy_balance_error_w_per_m: f64,
    /// Heat flow per boundary, in the template's boundary order.
    pub boundaries: Vec<ThermalBoundaryHeatDto>,
    /// Loop resistance per unit length R' in Ω/m (Losses, ElectroThermal: at the last iterate).
    pub r_ohm_per_m: Option<f64>,
    /// Conductivity used in the last F3 solve in S/m (ElectroThermal).
    pub sigma_s_per_m: Option<f64>,
    /// Fixed-point iterations (ElectroThermal), count.
    pub iterations: Option<u32>,
    /// Temperature map (triangle mean, °C), nodal temperature and isotherms.
    pub maps: FieldMapsDto,
}

/// Steady-state temperature field of a heat-conduction template on refinement level
/// `refinement` (0 … 4) with the heat source `source`, cancellable with progress through
/// `control`: T_max/T_min, conductor mean temperature, heat flow per boundary and the
/// temperature map with `iso_lines` isotherms (0 … 100), decimated to at most
/// `max_triangles` (1 … 200 000). Async on the Dart side.
pub fn field2d_thermal_controlled(
    template: ThermalTemplateDto,
    source: ThermalSourceDto,
    refinement: u32,
    max_triangles: u32,
    iso_lines: u32,
    control: &FieldControl,
) -> Result<ThermalResultDto, String> {
    check_map_args(max_triangles, iso_lines)?;
    crate::field_v12::thermal(
        &template,
        &source,
        refinement,
        max_triangles as usize,
        iso_lines as usize,
        &control.state,
    )
}

/// Transient (F5) templates of `jouleon_fem2d::templates::transient`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TransientTemplateKind {
    /// `stranded_coax_loop`: stranded inner conductor and return (no eddy currents).
    StrandedCoaxLoop,
    /// `solid_round_wire`: solid wire with a coaxial return (skin effect).
    SolidRoundWire,
}

/// Parameters of a transient template; the values of `kind` must be `Some`, the others `None`.
#[derive(Debug, Clone, PartialEq)]
pub struct TransientTemplateDto {
    /// Which template.
    pub kind: TransientTemplateKind,
    /// Radius of the inner conductor in m (coax).
    pub r_inner: Option<f64>,
    /// Inner radius of the return conductor in m (coax).
    pub r_outer_inner: Option<f64>,
    /// Outer radius of the return conductor in m (coax).
    pub r_outer_outer: Option<f64>,
    /// Number of turns N (coax, > 0).
    pub turns: Option<f64>,
    /// DC resistance of the stranded winding in Ω (coax, ≥ 0).
    pub r_dc: Option<f64>,
    /// Wire radius in m (wire).
    pub radius: Option<f64>,
    /// Radius of the coaxial return in m (wire).
    pub r_return: Option<f64>,
    /// Conductivity of the wire in S/m (wire, > 0).
    pub sigma: Option<f64>,
    /// Relative permeability of the wire, dimensionless (wire, > 0).
    pub mu_r: Option<f64>,
    /// Design frequency of the skin-depth graded mesh in Hz (wire, ≥ 0).
    pub f_mesh: Option<f64>,
    /// Model depth l_z in m (> 0): voltages, energies and losses are for this length.
    pub length_z: f64,
    /// Mesh fineness, dimensionless ((0, 16]).
    pub fineness: f64,
}

/// Excitation of a transient run.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TransientDriveKind {
    /// Prescribed current i(t) = `amplitude`·sin(2π·`f_hz`·t) (A).
    CurrentSine,
    /// Prescribed current step to `amplitude` (A) at t = 0+.
    CurrentStep,
    /// Voltage step to `amplitude` (V) at t = 0+ through the series resistance
    /// `r_series_ohm` (Ω), solved with `Circuit::transient_coupled`.
    VoltageStep,
}

/// Excitation and time grid of [`field2d_transient_controlled`].
#[derive(Debug, Clone, PartialEq)]
pub struct TransientDriveDto {
    /// Which excitation.
    pub kind: TransientDriveKind,
    /// Current amplitude in A or step voltage in V (finite).
    pub amplitude: f64,
    /// Frequency of the sine in Hz (CurrentSine, finite, ≥ 0).
    pub f_hz: Option<f64>,
    /// Series resistance in Ω (VoltageStep, finite, > 0).
    pub r_series_ohm: Option<f64>,
    /// End time in s (finite, > 0).
    pub t_stop: f64,
    /// Fixed time step in s (finite, > 0).
    pub h: f64,
}

/// Size limits of a transient run, set by the app per platform (strategy §6.7: large F5 runs
/// on the desktop only).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct TransientLimitsDto {
    /// Largest number of time steps, count (≥ 1).
    pub max_steps: u32,
    /// Largest number of mesh triangles of the solved model, count (≥ 1).
    pub max_triangles: u32,
}

/// Size and end values of a transient run (from the device record).
#[derive(Debug, Clone, PartialEq)]
pub struct FieldTransientSummaryDto {
    /// Time steps of the run, count.
    pub steps: u32,
    /// Mesh vertices, count.
    pub vertices: u32,
    /// Mesh triangles, count.
    pub triangles: u32,
    /// Current at the end in A.
    pub i_end_a: f64,
    /// Port voltage at the end in V.
    pub v_end_v: f64,
    /// Ohmic loss of the last step in W.
    pub p_end_w: f64,
    /// Magnetic energy at the end in J.
    pub w_mag_end_j: f64,
    /// Cumulative numerical dissipation of backward Euler at the end in J.
    pub w_num_end_j: f64,
}

/// Waveforms of a transient field run, held on the Rust side. Opaque in Dart: only
/// [`FieldTransientRun::decimate`] results cross the bridge.
#[flutter_rust_bridge::frb(opaque)]
#[derive(Debug)]
pub struct FieldTransientRun {
    pub(crate) times: Vec<f64>,
    pub(crate) signals: Vec<SignalInfo>,
    pub(crate) data: Vec<Vec<f64>>,
    pub(crate) summary: FieldTransientSummaryDto,
}

impl FieldTransientRun {
    /// End time in s (the x range is 0 … t_end).
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn t_end(&self) -> f64 {
        self.times.last().copied().unwrap_or(0.0)
    }

    /// The signals in index order of [`Self::decimate`]: i(t) in A, v(t) in V, P(t) in W,
    /// W_mag(t) in J.
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn signals(&self) -> Vec<SignalInfo> {
        self.signals.clone()
    }

    /// Number of time points per signal (saturates at `u32::MAX`).
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn sample_count(&self) -> u32 {
        u32::try_from(self.times.len()).unwrap_or(u32::MAX)
    }

    /// Size and end values of the run.
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn summary(&self) -> FieldTransientSummaryDto {
        self.summary.clone()
    }

    /// Samples of signal `index` for the time range `[x_min, x_max]` in s on a plot `width`
    /// pixel columns wide, like [`Waveform::decimate`]. Errors for an index out of range.
    #[flutter_rust_bridge::frb(sync)]
    pub fn decimate(
        &self,
        index: u32,
        x_min: f64,
        x_max: f64,
        width: u32,
    ) -> Result<DecimatedSeries, String> {
        let y = self
            .data
            .get(index as usize)
            .ok_or_else(|| format!("signal index {index} out of range"))?;
        Ok(series(crate::decimate::decimate_min_max(
            &self.times,
            y,
            x_min,
            x_max,
            width as usize,
        )))
    }

    /// Cursor read-out of signal `index`, like [`Waveform::readout`] (x in s). Errors for an
    /// index out of range.
    #[flutter_rust_bridge::frb(sync)]
    pub fn readout(
        &self,
        index: u32,
        x_a: Option<f64>,
        x_b: Option<f64>,
        x_min: f64,
        x_max: f64,
    ) -> Result<SignalReadout, String> {
        let y = self
            .data
            .get(index as usize)
            .ok_or_else(|| format!("signal index {index} out of range"))?;
        Ok(crate::plot::readout(&self.times, y, x_a, x_b, x_min, x_max))
    }

    /// Every sample of signal `index` with `x_min ≤ t ≤ x_max` (s), undecimated, for export.
    #[flutter_rust_bridge::frb(sync)]
    pub fn samples_in(
        &self,
        index: u32,
        x_min: f64,
        x_max: f64,
    ) -> Result<DecimatedSeries, String> {
        let y = self
            .data
            .get(index as usize)
            .ok_or_else(|| format!("signal index {index} out of range"))?;
        Ok(crate::plot::samples_in(&self.times, y, x_min, x_max))
    }

    /// Computed signal from `expr` over [`Self::signals`] (e.g. `v(t) / i(t)`), see
    /// [`PeriodicWaveforms::compute_signal`].
    #[flutter_rust_bridge::frb(sync)]
    pub fn compute_signal(&self, expr: String) -> Result<ComputedSignal, String> {
        crate::plot::compute(
            &self.times,
            &self.signals,
            |k| self.data.get(k).map_or(&[][..], Vec::as_slice),
            &expr,
        )
    }
}

/// Transient run of an F5 template with the excitation `drive` on refinement level
/// `refinement` (0 … 3), cancellable with progress through `control` (one step per time
/// step). Current-driven runs use `jouleon_fem2d::transient::run_current_driven_observed`,
/// the voltage step `Circuit::transient_coupled` with the field as a device. Errors if the run
/// exceeds `limits` (the message names the limit). Async on the Dart side.
pub fn field2d_transient_controlled(
    template: TransientTemplateDto,
    drive: TransientDriveDto,
    refinement: u32,
    limits: TransientLimitsDto,
    control: &FieldControl,
) -> Result<FieldTransientRun, String> {
    crate::field_v12::transient(&template, &drive, refinement, limits, &control.state)
}

/// Region of a shape of a free-geometry model.
#[derive(Debug, Clone, PartialEq)]
pub struct CustomShapeRegionDto {
    /// Shape name.
    pub shape: String,
    /// Region id; `None` for a void (no material).
    pub region: Option<u32>,
}

/// Result of [`field2d_custom_check`]: the built model's mesh size and parts.
#[derive(Debug, Clone, PartialEq)]
pub struct CustomCheckDto {
    /// Mesh vertices, count.
    pub vertices: u32,
    /// Mesh triangles, count.
    pub triangles: u32,
    /// Every shape with its region, in shape order (an air box last).
    pub shapes: Vec<CustomShapeRegionDto>,
    /// Coil names in matrix order (F2/F3).
    pub coils: Vec<String>,
    /// Non-ground electrode names in matrix order (F4).
    pub electrodes: Vec<String>,
    /// `true` for a planar model.
    pub planar: bool,
}

/// Builds a free-geometry model (`jouleon_fem2d::custom::CustomModel` JSON, version 1, lengths
/// in m) with `CustomModel::build` and reports its mesh and parts; the error names the
/// offending item. Async on the Dart side.
pub fn field2d_custom_check(model_json: String) -> Result<CustomCheckDto, String> {
    crate::field_v12::custom_check(&model_json)
}

/// Formulation of a free-geometry solve.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CustomSolveKind {
    /// F2 magnetostatics: inductance matrix and a field map with every coil at
    /// `current_peak`. Planar: L' in H/m, map FluxDensity or VectorPotential (A_z). Axisymmetric
    /// (ψ = r·A_φ formulation): L in H of the whole body, map FluxDensity or MagneticFlux.
    Magnetostatic,
    /// F3 eddy currents of coil `coil` at `f_hz`: R', L' and |J| / p map.
    EddyCurrent,
    /// F4 electrostatics: capacitance matrix C' and |E| / φ map at the electrode voltages.
    Electrostatic,
    /// F6 steady heat conduction (planar or axisymmetric) with the model's λ, q and thermal
    /// boundary conditions (`BuiltModel::thermal` / `thermal_axisymmetric`): map Temperature
    /// (°C) or HeatFluxDensity (W/m²), T_max/T_min and the heat flow per boundary.
    Thermal,
    /// Non-linear F2 (Newton, the B-H curves of the model's materials): L(I) table of every
    /// coil at the currents `bh_currents` (`jouleon_fem2d::nonlinear::inductance_curve` /
    /// `inductance_curve_axisymmetric`); the map is |B| (FluxDensity) at the last current
    /// of the linear solve.
    InductanceCurve,
}

/// Request of [`field2d_custom_solve_controlled`].
#[derive(Debug, Clone, PartialEq)]
pub struct CustomSolveDto {
    /// Which formulation.
    pub kind: CustomSolveKind,
    /// Coil of the F3 solve (default: the first coil).
    pub coil: Option<String>,
    /// Frequency in Hz (F3, finite, ≥ 0).
    pub f_hz: Option<f64>,
    /// Coil current in A (F2: every coil; F3: peak loop current; finite).
    pub current_peak: f64,
    /// Quantity of the map: F2 FluxDensity or VectorPotential (axisymmetric: MagneticFlux),
    /// F3 CurrentDensity or LossDensity, F4 ElectricField or Potential, F6 Temperature or
    /// HeatFluxDensity.
    pub quantity: FieldQuantityDto,
    /// Coil currents in A of the L(I) table (InductanceCurve: 1 … 64 finite values; empty
    /// otherwise).
    pub bh_currents: Vec<f64>,
}

/// L(I) table of one coil from the non-linear F2 (`jouleon_fem2d::nonlinear::InductanceCurve`).
/// Planar models: per unit length (Wb/m, H/m); axisymmetric: whole body (Wb, H), like the other
/// `*_per_m` fields of [`CustomSolveResultDto`].
#[derive(Debug, Clone, PartialEq)]
pub struct InductanceCurveDto {
    /// Coil name.
    pub coil: String,
    /// Coil current in A, one per point.
    pub current_a: Vec<f64>,
    /// Flux linkage Ψ' in Wb/m (planar) or Ψ in Wb (axisymmetric).
    pub flux_linkage_wb_per_m: Vec<f64>,
    /// Apparent (secant) inductance Ψ/I in H/m (planar) or H (axisymmetric).
    pub l_apparent_h_per_m: Vec<f64>,
    /// Differential inductance dΨ/dI in H/m (planar) or H (axisymmetric).
    pub l_differential_h_per_m: Vec<f64>,
    /// Newton iterations of the whole table, count.
    pub newton_iterations: u32,
}

/// Heat flow through one named thermal boundary of a free-geometry or Gmsh F6 solve.
#[derive(Debug, Clone, PartialEq)]
pub struct NamedHeatFlowDto {
    /// Boundary name.
    pub name: String,
    /// Heat flow out of the domain in W/m (planar) or W (axisymmetric, whole body); positive:
    /// leaving.
    pub heat_w: f64,
}

/// Result of a free-geometry or Gmsh solve.
#[derive(Debug, Clone, PartialEq)]
pub struct CustomSolveResultDto {
    /// Coil names of `l_h_per_m` (F2).
    pub coil_names: Vec<String>,
    /// Inductance matrix L' in H/m, row-major n×n (F2; empty otherwise).
    pub l_h_per_m: Vec<f64>,
    /// Loop resistance per unit length R' in Ω/m (F3).
    pub r_ohm_per_m: Option<f64>,
    /// Loop inductance per unit length L' in H/m (F3).
    pub l_ac_h_per_m: Option<f64>,
    /// Electrode names of `c_f_per_m` (F4).
    pub electrode_names: Vec<String>,
    /// Maxwell capacitance matrix C' in F/m, row-major n×n (F4; empty otherwise).
    pub c_f_per_m: Vec<f64>,
    /// `true` for an axisymmetric model: `l_h_per_m` is L in H, `c_f_per_m` is C in F, heat
    /// flows in W and the L(I) tables in Wb/H of the whole body of revolution.
    pub axisymmetric: bool,
    /// L(I) tables, one per coil (InductanceCurve; empty otherwise).
    pub inductance_curves: Vec<InductanceCurveDto>,
    /// Largest vertex temperature in °C (F6).
    pub t_max_c: Option<f64>,
    /// Smallest vertex temperature in °C (F6).
    pub t_min_c: Option<f64>,
    /// Total heat source ∫q dA in W/m (planar) or W (axisymmetric) (F6).
    pub source_w: Option<f64>,
    /// Heat flow per thermal boundary, in model order (F6; empty otherwise).
    pub boundary_heat: Vec<NamedHeatFlowDto>,
    /// Field map, nodal potential and contour lines.
    pub maps: FieldMapsDto,
}

/// Solves a free-geometry model (JSON as [`field2d_custom_check`]) with F2, F3, F4, F6 or the
/// non-linear L(I) (planar or axisymmetric as the model's `model_kind`; F3 planar only),
/// cancellable through `control`, with a map decimated to at most `max_triangles`
/// (1 … 200 000) and `iso_lines` contour lines (0 … 100). Async on the Dart side.
pub fn field2d_custom_solve_controlled(
    model_json: String,
    solve: CustomSolveDto,
    max_triangles: u32,
    iso_lines: u32,
    control: &FieldControl,
) -> Result<CustomSolveResultDto, String> {
    check_map_args(max_triangles, iso_lines)?;
    crate::field_v12::custom_solve(
        &model_json,
        &solve,
        max_triangles as usize,
        iso_lines as usize,
        &control.state,
    )
}

/// Transient (F5) run of a free-geometry model (JSON as [`field2d_custom_check`]) with the
/// excitation `drive`: the coil `coil` (default: the first) is the winding, its stranded parts
/// in series with `r_dc` (Ω, ≥ 0); materials with a B-H curve are non-linear (Newton per step).
/// Planar models give values for the model depth l_z; axisymmetric models (ψ = r·A_φ, solid
/// regions outside the winding are closed rings) whole-body values. Cancellable through
/// `control`; errors if the run exceeds `limits`. Async on the Dart side.
pub fn field2d_custom_transient_controlled(
    model_json: String,
    coil: Option<String>,
    r_dc: f64,
    drive: TransientDriveDto,
    limits: TransientLimitsDto,
    control: &FieldControl,
) -> Result<FieldTransientRun, String> {
    crate::field_v12::custom_transient(&model_json, coil, r_dc, &drive, limits, &control.state)
}

/// A closed shape found in a DXF file (`jouleon_fem2d::dxf::DxfShape`).
#[derive(Debug, Clone, PartialEq)]
pub struct DxfShapeDto {
    /// DXF layer of the entities.
    pub layer: String,
    /// The shape geometry as free-geometry shape JSON (the `type` and its keys of a shape of
    /// [`field2d_custom_check`], lengths in m, without name and material).
    pub geometry_json: String,
}

/// Result of [`field2d_dxf_import`].
#[derive(Debug, Clone, PartialEq)]
pub struct DxfImportDto {
    /// The closed shapes, in file order.
    pub shapes: Vec<DxfShapeDto>,
    /// `$INSUNITS` of the header, if any (DXF unit code).
    pub insunits: Option<i32>,
    /// Scale to m that `$INSUNITS` suggests (e.g. 1e-3 for mm), if known.
    pub suggested_scale: Option<f64>,
    /// Open chains of lines/arcs that were not closed and were skipped, count.
    pub open_chains: u32,
    /// Skipped entities, one "TYPE: count" entry per entity type.
    pub skipped: Vec<String>,
}

/// Reads the closed outlines of a DXF text (`jouleon_fem2d::dxf::parse_dxf`: LINE, ARC,
/// CIRCLE, LWPOLYLINE, POLYLINE; chains joined within the default tolerance) with drawing
/// units multiplied by `scale` (finite, > 0; e.g. 1e-3 for mm) for the geometry editor. Async
/// on the Dart side.
pub fn field2d_dxf_import(text: String, scale: f64) -> Result<DxfImportDto, String> {
    crate::field_v12::dxf_import(&text, scale)
}

/// A region (2D physical group) of an imported Gmsh mesh.
#[derive(Debug, Clone, PartialEq)]
pub struct GmshRegionDto {
    /// Region id (= physical tag).
    pub id: u32,
    /// Name of the physical group, if any.
    pub name: Option<String>,
    /// Triangles of the region, count.
    pub triangles: u32,
}

/// A named boundary (1D physical group) of an imported Gmsh mesh.
#[derive(Debug, Clone, PartialEq)]
pub struct GmshBoundaryDto {
    /// Physical tag.
    pub tag: u32,
    /// Name of the physical group, if any.
    pub name: Option<String>,
    /// Edges of the group, count.
    pub edges: u32,
}

/// Result of [`field2d_gmsh_preview`]: the mesh for display (decimated) and its groups.
#[derive(Debug, Clone, PartialEq)]
pub struct GmshPreviewDto {
    /// File format version, "4.1" or "2.2".
    pub version: String,
    /// Mesh vertices of the file, count.
    pub vertices: u32,
    /// Mesh triangles of the file, count.
    pub triangles: u32,
    /// Regions, sorted by id.
    pub regions: Vec<GmshRegionDto>,
    /// Named boundaries, sorted by tag.
    pub boundaries: Vec<GmshBoundaryDto>,
    /// Skipped elements of other types, count.
    pub skipped_elements: u32,
    /// x of every vertex of the display mesh in m.
    pub xs: Vec<f64>,
    /// y of every vertex of the display mesh in m.
    pub ys: Vec<f64>,
    /// Display mesh triangles, three vertex indices each.
    pub mesh_triangles: Vec<u32>,
    /// Region id of every display triangle.
    pub mesh_regions: Vec<u32>,
    /// Region outlines as segments x0, y0, x1, y1 in m.
    pub outlines: Vec<f64>,
}

/// Parses a Gmsh `.msh` file text (ASCII 4.1 or 2.2, `jouleon_fem2d::gmsh::parse_msh`, x and y
/// multiplied by `scale`, finite and > 0, e.g. 1e-3 for mm) and returns the mesh decimated to
/// at most `max_triangles` (1 … 200 000) for display, with its regions and boundaries. Async
/// on the Dart side.
pub fn field2d_gmsh_preview(
    text: String,
    scale: f64,
    max_triangles: u32,
) -> Result<GmshPreviewDto, String> {
    check_map_args(max_triangles, 0)?;
    crate::field_v12::gmsh_preview(&text, scale, max_triangles as usize)
}

/// Role of a Gmsh region in an electrostatic solve.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GmshRegionRole {
    /// Dielectric with relative permittivity `eps_r`.
    Dielectric,
    /// Electrode (perfect conductor) at `voltage`; a row of the capacitance matrix.
    Electrode,
    /// Ground electrode (0 V reference).
    Ground,
}

/// Material and role of one Gmsh region (by id) for [`field2d_gmsh_electrostatic_controlled`].
#[derive(Debug, Clone, PartialEq)]
pub struct GmshRegionSetupDto {
    /// Region id (physical tag).
    pub id: u32,
    /// Role of the region.
    pub role: GmshRegionRole,
    /// Relative permittivity, dimensionless (dielectric, finite, > 0).
    pub eps_r: f64,
    /// Electrode voltage in V (electrode, finite).
    pub voltage: f64,
}

/// F4 electrostatics on an imported Gmsh mesh (as [`field2d_gmsh_preview`]) with a role per
/// region (every region needs one entry): Maxwell capacitance matrix C' (F/m) of the
/// electrodes (in `regions` order) and the |E| or φ map with the electrodes at their voltages,
/// cancellable through `control`. Async on the Dart side.
#[allow(clippy::too_many_arguments)]
pub fn field2d_gmsh_electrostatic_controlled(
    text: String,
    scale: f64,
    regions: Vec<GmshRegionSetupDto>,
    quantity: FieldQuantityDto,
    max_triangles: u32,
    iso_lines: u32,
    control: &FieldControl,
) -> Result<CustomSolveResultDto, String> {
    check_map_args(max_triangles, iso_lines)?;
    crate::field_v12::gmsh_electrostatic(
        &text,
        scale,
        &regions,
        quantity,
        max_triangles as usize,
        iso_lines as usize,
        &control.state,
    )
}

/// Formulation of [`field2d_gmsh_solve_controlled`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GmshSolveKind {
    /// F2 magnetostatics: inductance matrix of the coils and the |B| / A_z (axisymmetric:
    /// MagneticFlux) map with every coil at `current_peak`; A = 0 on the outer boundary.
    Magnetostatic,
    /// F6 steady heat conduction with λ and q per region and the boundary conditions per
    /// 1D physical group.
    Thermal,
}

/// Magnetic and thermal material of one Gmsh region (by id) for
/// [`field2d_gmsh_solve_controlled`].
#[derive(Debug, Clone, PartialEq)]
pub struct GmshMaterialDto {
    /// Region id (physical tag).
    pub id: u32,
    /// Relative permeability, dimensionless (F2; finite, > 0).
    pub mu_r: f64,
    /// Coil that the region belongs to (F2; `None`: no current). Regions of one coil are in
    /// series; coils in order of first appearance.
    pub coil: Option<String>,
    /// Turns of the region in its coil, dimensionless (F2 with `coil`; finite, > 0).
    pub turns: f64,
    /// Current direction of the region: `true` +z (axisymmetric +φ), `false` return (F2).
    pub positive: bool,
    /// Thermal conductivity in W/(m·K) (F6; finite, > 0).
    pub lambda: f64,
    /// Heat source density in W/m³ (F6; finite).
    pub q_w_per_m3: f64,
}

/// Type of a thermal boundary condition on a Gmsh 1D physical group.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GmshBoundaryRole {
    /// No condition (adiabatic, natural Neumann).
    Adiabatic,
    /// Fixed temperature `t_c` (Dirichlet).
    FixedTemperature,
    /// Convection with `h` to the ambient temperature `t_c` (Robin).
    Convection,
}

/// Thermal boundary condition of one Gmsh 1D physical group (by tag).
#[derive(Debug, Clone, PartialEq)]
pub struct GmshBoundarySetupDto {
    /// Physical tag of the group.
    pub tag: u32,
    /// The condition.
    pub role: GmshBoundaryRole,
    /// Fixed or ambient temperature in °C (finite).
    pub t_c: f64,
    /// Heat transfer coefficient in W/(m²·K) (Convection; finite, > 0).
    pub h: f64,
}

/// F2 or F6 on an imported Gmsh mesh (as [`field2d_gmsh_preview`]) with a material per region
/// (every region needs one entry) and, for F6, conditions on 1D physical groups (edges that
/// are no domain boundary are ignored). `axisymmetric`: the mesh is the r–z half plane
/// (x = r ≥ 0; nodes within 1e-9 of the mesh extent of the axis are put on it), values are
/// whole-body. Result as [`field2d_custom_solve_controlled`]. Async on the Dart side.
#[allow(clippy::too_many_arguments)]
pub fn field2d_gmsh_solve_controlled(
    text: String,
    scale: f64,
    axisymmetric: bool,
    kind: GmshSolveKind,
    regions: Vec<GmshMaterialDto>,
    boundaries: Vec<GmshBoundarySetupDto>,
    current_peak: f64,
    quantity: FieldQuantityDto,
    max_triangles: u32,
    iso_lines: u32,
    control: &FieldControl,
) -> Result<CustomSolveResultDto, String> {
    check_map_args(max_triangles, iso_lines)?;
    crate::field_v12::gmsh_solve(
        &crate::field_v12::GmshSolve {
            text: &text,
            scale,
            axisymmetric,
            kind,
            regions: &regions,
            boundaries: &boundaries,
            current_peak,
            quantity,
        },
        max_triangles as usize,
        iso_lines as usize,
        &control.state,
    )
}

/// Address of the MCP server hosted by the app (see [`mcp_start`]).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct McpServerInfo {
    /// TCP port the server listens on (on 127.0.0.1).
    pub port: u16,
    /// MCP endpoint URL, e.g. `http://127.0.0.1:8765/mcp`.
    pub url: String,
    /// Bearer token the server requires (`Authorization: Bearer <token>`, since v2.7.0, #214).
    pub token: String,
}

/// Default port of the app's MCP server (same as `jouleon mcp --http`).
#[flutter_rust_bridge::frb(sync)]
pub fn mcp_default_port() -> u16 {
    crate::mcp_host::DEFAULT_PORT
}

/// Starts the MCP server (Streamable HTTP, `jouleon-mcp`) on `127.0.0.1:port` on its own
/// thread; `port` 0 picks a free port. A running server is stopped first, so this also changes
/// the port. Only loopback is bound, and every request must carry `Authorization: Bearer
/// <token>` (#214): `token` is the one the app stored from an earlier start (kept so that
/// registered clients keep working), `None` creates a new random one
/// (`jouleon_mcp::generate_token`); the result names the token in use. Errors if the port
/// cannot be bound (e.g. in use) or `token` is invalid (`jouleon_mcp::validate_token`).
pub fn mcp_start(port: u16, token: Option<String>) -> Result<McpServerInfo, String> {
    crate::mcp_host::start(port, token)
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

// ---------------------------------------------------------------------------------------------
// Built-in assistant (`jouleon-ai::assistant`, backends from `jouleon-llm`)
//
// The assistant runs on the bridge's worker thread; every number it reports comes from the
// shared tools (`jouleon_ai::tools`), never from this layer. Mapping code in `crate::assistant`.
// ---------------------------------------------------------------------------------------------

/// Which language model backend the assistant uses.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AssistantBackendKind {
    /// No assistant (the default); [`assistant_create`] refuses.
    Off,
    /// A local GGUF model through llama.cpp; no data leaves the device.
    Local,
    /// The opt-in cloud backend (Anthropic Messages API, the user's own API key).
    Cloud,
}

/// Settings for [`assistant_create`].
#[derive(Debug, Clone, PartialEq)]
pub struct AssistantConfigDto {
    /// Backend to use.
    pub backend: AssistantBackendKind,
    /// Local backend: path of the `.gguf` model file.
    pub model_path: Option<String>,
    /// Local backend: context window in tokens (prompt + reply), > 0; 0 = default (12 288).
    pub n_ctx: u32,
    /// Local backend: CPU threads; 0 = number of available cores.
    pub n_threads: u32,
    /// Cloud backend: the user's API key (never logged).
    pub cloud_api_key: Option<String>,
    /// Cloud backend: model id; `None` or empty = `jouleon_llm::cloud::DEFAULT_MODEL`.
    pub cloud_model: Option<String>,
    /// Language of the system prompt and the answers, ISO 639-1 (`"de"` or `"en"`).
    pub language: String,
    /// Cloud backend: `true` only after the user ticked the opt-in in the settings dialog
    /// (conversation text and tool results are sent to the provider). Without it the cloud
    /// backend is refused.
    pub cloud_consent: bool,
}

/// One assistant conversation with its backend. Opaque in Dart; create with
/// [`assistant_create`], use with [`assistant_send`], stop with [`assistant_cancel`].
#[flutter_rust_bridge::frb(opaque)]
pub struct AssistantSession {
    pub(crate) inner: crate::assistant::Session,
}

impl AssistantSession {
    /// Display name of the backend, e.g. `"local: qwen2.5-1.5b-instruct-q4_k_m"`.
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn backend_name(&self) -> String {
        self.inner.backend_name.clone()
    }

    /// `true` if no data leaves the device (local backend).
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn is_local(&self) -> bool {
        self.inner.is_local
    }
}

/// Kind of an [`AssistantEventDto`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AssistantEventKind {
    /// A piece of streamed model text ([`AssistantEventDto::text`]).
    Token,
    /// A tool call is about to run: `tool_call_id`, `tool_name`, `json` = arguments.
    ToolCallStarted,
    /// A tool call finished: `tool_call_id`, `tool_name`, `json` = result (or the error text if
    /// `tool_error`).
    ToolCallFinished,
    /// The final answer: `text`, `unverified_numbers`. Last event of a successful turn.
    Answer,
    /// The turn ended without an answer: `text` = message. Last event of a failed turn.
    Error,
    /// The turn was cancelled ([`assistant_cancel`]). Last event of a cancelled turn.
    Cancelled,
    /// The text streamed for the last model turn is discarded and the model is asked again:
    /// `text` = reason, for logs. Causes: the model presented a tool result without calling a
    /// tool, answered from `list_components` without fetching the component the user named,
    /// reported that no tool fits while naming an offered tool, or answered while a failed
    /// tool call of the message was not repaired (local models only for the last three). The
    /// UI removes the streamed text.
    Retry,
}

/// One event of [`assistant_send`] (mirrors `jouleon_ai::assistant::AssistantEvent`, flattened
/// so that Dart gets a plain class). Fields that do not apply to `kind` are empty.
#[derive(Debug, Clone, PartialEq)]
pub struct AssistantEventDto {
    /// What happened.
    pub kind: AssistantEventKind,
    /// Token text, answer text or error message.
    pub text: String,
    /// Tool call id from the model.
    pub tool_call_id: String,
    /// Tool name.
    pub tool_name: String,
    /// Tool arguments or result as pretty-printed JSON, or the tool's error message.
    pub json: String,
    /// `true` if the tool returned an error (then `json` is its message).
    pub tool_error: bool,
    /// Numbers of the answer that no tool result or user message supports.
    pub unverified_numbers: Vec<UnverifiedNumberDto>,
}

/// A number in an answer that the guard could not trace to a tool result or the user's text.
#[derive(Debug, Clone, PartialEq)]
pub struct UnverifiedNumberDto {
    /// The number as it appears in the answer, with its unit if recognised (e.g. `"12.5 W"`).
    pub text: String,
    /// The value in the SI base unit of `text` (see `jouleon_ai::assistant::guard`).
    pub value: f64,
    /// Start of `text` in the answer, in UTF-16 code units (Dart string index).
    pub start: u32,
    /// End (exclusive) of `text` in the answer, in UTF-16 code units (Dart string index).
    pub end: u32,
}

/// Creates an assistant session. Loading a local model takes seconds and runs on the bridge's
/// worker thread (async in Dart). Errors: backend off, missing model path or file, a model
/// llama.cpp cannot load, cloud without consent or API key, unknown language.
pub fn assistant_create(config: AssistantConfigDto) -> Result<AssistantSession, String> {
    Ok(AssistantSession {
        inner: crate::assistant::create(&config)?,
    })
}

/// One generation request of a platform-provided model ([`assistant_create_platform`]).
#[derive(Debug, Clone, PartialEq)]
pub struct PlatformPromptDto {
    /// System instruction (system prompt, reply format, tool list).
    pub system: String,
    /// The conversation as plain text, ending with an open `Assistant:` turn.
    pub prompt: String,
    /// Upper bound on generated tokens.
    pub max_tokens: u32,
}

/// The platform model's reply to a [`PlatformPromptDto`].
#[derive(Debug, Clone, PartialEq)]
pub struct PlatformReplyDto {
    /// Generated text (ignored when `error` is set).
    pub text: String,
    /// User-facing error message of the platform, e.g. "AICore busy"; `None` on success.
    pub error: Option<String>,
}

/// Creates an assistant session on a model the operating system provides (V11-AND-02: Gemini
/// Nano through Android AICore). `generate` runs the model in Dart / Kotlin; the conversation
/// loop, the tools and the number guard stay in Rust (`jouleon_llm::prompted::PromptedBackend`).
/// The session counts as local. `model_name` is shown as `"local: <model_name>"`. `token_limit`
/// is the model's window in tokens (prompt and reply together), `None` if unknown; a small one
/// gets fewer tools. Errors: unknown language.
pub fn assistant_create_platform(
    language: String,
    model_name: String,
    token_limit: Option<u32>,
    generate: impl Fn(PlatformPromptDto) -> DartFnFuture<PlatformReplyDto> + Send + Sync + 'static,
) -> Result<AssistantSession, String> {
    let generate = move |r: &jouleon_llm::prompted::PromptRequest| {
        let reply = crate::assistant::block_on(generate(PlatformPromptDto {
            system: r.system.clone(),
            prompt: r.prompt.clone(),
            max_tokens: r.max_tokens,
        }));
        match reply.error {
            Some(e) => Err(e),
            None => Ok(reply.text),
        }
    };
    Ok(AssistantSession {
        inner: crate::assistant::create_platform(
            &language,
            &model_name,
            token_limit,
            Box::new(generate),
        )?,
    })
}

/// Creates an assistant session on the user's own, signed-in Claude Code CLI (issue #341:
/// desktop access through the Claude subscription instead of an API key). `generate` runs
/// `claude -p` in Dart; Jouleon never handles a Claude token. The conversation loop, the tools
/// and the number guard stay in Rust (`jouleon_llm::prompted::PromptedBackend`). The session is
/// not local (the CLI sends the conversation to Anthropic) and uses the full tool set.
/// `model` (e.g. `"claude-opus-5-5"`) is shown in the backend name. Errors: unknown language,
/// `cloud_consent` false.
pub fn assistant_create_claude_code(
    language: String,
    model: String,
    cloud_consent: bool,
    generate: impl Fn(PlatformPromptDto) -> DartFnFuture<PlatformReplyDto> + Send + Sync + 'static,
) -> Result<AssistantSession, String> {
    let generate = move |r: &jouleon_llm::prompted::PromptRequest| {
        let reply = crate::assistant::block_on(generate(PlatformPromptDto {
            system: r.system.clone(),
            prompt: r.prompt.clone(),
            max_tokens: r.max_tokens,
        }));
        match reply.error {
            Some(e) => Err(e),
            None => Ok(reply.text),
        }
    };
    Ok(AssistantSession {
        inner: crate::assistant::create_claude_code(
            &language,
            &model,
            cloud_consent,
            Box::new(generate),
        )?,
    })
}

/// Answers one user message, streaming [`AssistantEventDto`]s; the stream ends after the
/// `Answer`, `Error` or `Cancelled` event. One message at a time per session: a second call
/// waits until the first one has finished. Runs on the bridge's worker thread.
pub fn assistant_send(
    session: &AssistantSession,
    text: String,
    sink: crate::frb_generated::StreamSink<AssistantEventDto>,
) {
    session.inner.send(&text, &mut |e| sink.add(e).is_ok());
}

/// Cancels the running [`assistant_send`] of `session` (the stream then ends with a
/// `Cancelled` event). Does nothing when idle.
#[flutter_rust_bridge::frb(sync)]
pub fn assistant_cancel(session: &AssistantSession) {
    session.inner.cancel();
}

/// Gives `session` the project open in the app (`project_json`: the `.jouleon` text as
/// [`project_file_to_json`] writes it, with embedded components; `None`: no project). The
/// conversation is kept; the system prompt gets a short summary of the project, and
/// `validate_project` / `evaluate_project` use it when the model does not pass a project
/// (`jouleon_ai::assistant::Assistant::set_project`). Waits for a running message to end.
/// Errors: not JSON, not an object, or a malformed `components` section; the previous project
/// stays then.
pub fn assistant_set_project(
    session: &AssistantSession,
    project_json: Option<String>,
) -> Result<(), String> {
    session.inner.set_project(project_json.as_deref())
}

/// Clears the conversation of `session` (keeps the backend). Cancels a running message first
/// and waits for it to stop.
pub fn assistant_reset(session: &AssistantSession) {
    session.inner.reset();
}

/// A downloadable GGUF model for the local backend (`jouleon_llm::models`).
#[derive(Debug, Clone, PartialEq)]
pub struct RecommendedModelDto {
    /// Stable identifier, e.g. `"qwen2.5-1.5b-instruct-q4_k_m"`.
    pub id: String,
    /// Display name.
    pub name: String,
    /// File name on disk.
    pub file_name: String,
    /// Download URL (https).
    pub url: String,
    /// SHA-256 of the file as lower-case hex; `None` = not verified: the app must not offer a
    /// download, only the link for a manual download.
    pub sha256: Option<String>,
    /// File size in bytes, if known.
    pub size_bytes: Option<u64>,
    /// SPDX licence identifier of the weights.
    pub licence: String,
    /// Recommended minimum system RAM in bytes.
    pub min_ram_bytes: u64,
    /// Further files of a split model, downloaded into the same directory as `file_name`;
    /// llama.cpp opens `file_name` and finds them by name.
    pub extra_parts: Vec<ModelFilePartDto>,
    /// Size of all files (main file and extra parts) in bytes, if known.
    pub total_size_bytes: Option<u64>,
}

/// One further file of a split GGUF model (`jouleon_llm::models::ModelFilePart`).
#[derive(Debug, Clone, PartialEq)]
pub struct ModelFilePartDto {
    /// File name on disk.
    pub file_name: String,
    /// Download URL (https).
    pub url: String,
    /// SHA-256 of the file as lower-case hex.
    pub sha256: String,
    /// File size in bytes.
    pub size_bytes: u64,
}

/// The recommended local models, smallest first.
#[flutter_rust_bridge::frb(sync)]
pub fn recommended_models() -> Vec<RecommendedModelDto> {
    crate::assistant::recommended_models()
}

/// An example prompt for the assistant panel (`jouleon_ai::assistant::eval::builtin_prompts`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ExamplePromptDto {
    /// Short unique id, e.g. `"buck-losses"`.
    pub id: String,
    /// Language of the prompt, ISO 639-1 (`"de"` or `"en"`).
    pub language: String,
    /// The user message.
    pub prompt: String,
}

/// The built-in example prompts of the assistant, in both languages.
#[flutter_rust_bridge::frb(sync)]
pub fn assistant_example_prompts() -> Result<Vec<ExamplePromptDto>, String> {
    crate::assistant::example_prompts()
}

// ---------------------------------------------------------------------------------------------
// Datasheet import (`jouleon_library::datasheet`)
//
// The candidate crosses the bridge as its JSON text (`DatasheetCandidate`, serde); every edit
// goes through the library's own functions and returns the new candidate with a flat view for
// the dialog. Nothing here invents or converts values; mapping code in `crate::datasheet`.
// ---------------------------------------------------------------------------------------------

/// A test condition of a datasheet value (mirrors `jouleon_library::datasheet::Condition`).
#[derive(Debug, Clone, PartialEq)]
pub struct DatasheetConditionDto {
    /// Symbol as printed, e.g. `"VGS"`.
    pub symbol: String,
    /// Value in `unit_si` (°C for temperatures).
    pub value_si: f64,
    /// SI unit of `value_si`, empty if not recognised.
    pub unit_si: String,
    /// Unit as printed.
    pub unit_in_document: String,
}

/// One line of the import dialog: a key of the checklist with its value, if any.
#[derive(Debug, Clone, PartialEq)]
pub struct DatasheetFieldDto {
    /// Key name, e.g. `"r_ds_on_25"`.
    pub key: String,
    /// Display symbol, e.g. `"R_DS(on) (25 °C)"`.
    pub symbol: String,
    /// SI unit of the value (°C for temperatures).
    pub unit_si: String,
    /// `true` if the record needs this key.
    pub required: bool,
    /// `true` if the value is stored in the record.
    pub stored: bool,
    /// `true` if a datasheet table does not give the value (the user enters it).
    pub needs_user_input: bool,
    /// `missing`, `unconfirmed` or `confirmed`.
    pub state: String,
    /// Help text.
    pub hint: String,
    /// Value in `unit_si`; `None` while missing.
    pub value_si: Option<f64>,
    /// Unit as printed in the document (or as entered).
    pub unit_in_document: String,
    /// Table column: `min`, `typ`, `max`, `rating`, `condition` or `unknown`.
    pub statistic: String,
    /// Test conditions printed with the value.
    pub conditions: Vec<DatasheetConditionDto>,
    /// 1-based page of the value, `None` for user input.
    pub page: Option<u32>,
    /// The quoted datasheet line (or the user's note).
    pub quote: String,
    /// `heuristic`, `assistant` or `user`; empty while missing.
    pub origin: String,
    /// `unconfirmed`, `confirmed` or `edited`; empty while missing.
    pub status: String,
    /// Remark of the extractor, if any.
    pub note: Option<String>,
}

/// A datasheet candidate as the import dialog shows it.
#[derive(Debug, Clone, PartialEq)]
pub struct DatasheetViewDto {
    /// The candidate (`jouleon_library::datasheet::DatasheetCandidate` as JSON); pass it to the
    /// next `datasheet_*` call.
    pub candidate_json: String,
    /// `mosfet` or `igbt`.
    pub device_kind: String,
    /// Part number as printed.
    pub part_number: String,
    /// Manufacturer.
    pub manufacturer: String,
    /// Datasheet title.
    pub document_title: String,
    /// Manufacturer document number, if any.
    pub document_number: Option<String>,
    /// Revision as printed.
    pub revision: String,
    /// The checklist with values, required keys first.
    pub fields: Vec<DatasheetFieldDto>,
    /// Remarks of the extractor.
    pub notes: Vec<String>,
}

/// Result of [`datasheet_extract`].
#[derive(Debug, Clone, PartialEq)]
pub struct DatasheetExtractDto {
    /// The heuristic candidate.
    pub view: DatasheetViewDto,
    /// Number of pages read.
    pub page_count: u32,
    /// The lines of the document around the known keys (`relevant_excerpt`, at most
    /// `max_excerpt_chars` characters), for the optional assistant refinement.
    pub excerpt: String,
}

/// Reads the text of a PDF datasheet and proposes a candidate with the deterministic
/// extractor (no model). Every value is unconfirmed. Async in Dart. Errors: not a readable PDF,
/// larger than `jouleon_library::datasheet::MAX_PDF_BYTES`.
pub fn datasheet_extract(
    pdf: Vec<u8>,
    max_excerpt_chars: u32,
) -> Result<DatasheetExtractDto, String> {
    crate::datasheet::extract(&pdf, max_excerpt_chars as usize)
}

/// The dialog view of `candidate_json`.
#[flutter_rust_bridge::frb(sync)]
pub fn datasheet_view(candidate_json: String) -> Result<DatasheetViewDto, String> {
    crate::datasheet::view(crate::datasheet::parse(&candidate_json)?)
}

/// Marks the value of `key` as checked by the user. Errors: unknown key or no value.
#[flutter_rust_bridge::frb(sync)]
pub fn datasheet_confirm_field(
    candidate_json: String,
    key: String,
) -> Result<DatasheetViewDto, String> {
    crate::datasheet::confirm_field(&candidate_json, &key)
}

/// Sets the value of `key` as entered by the user (`value_si` in the key's SI unit; status
/// `edited`). `unit` is the unit the user typed it in, `note` how it was obtained (stored as the
/// quote of a new value). Errors: unknown key, value outside the key's plausible range.
#[flutter_rust_bridge::frb(sync)]
pub fn datasheet_set_user_value(
    candidate_json: String,
    key: String,
    value_si: f64,
    unit: String,
    note: String,
) -> Result<DatasheetViewDto, String> {
    crate::datasheet::set_user_value(&candidate_json, &key, value_si, &unit, &note)
}

/// Document metadata typed or corrected by the user.
#[derive(Debug, Clone, PartialEq)]
pub struct DatasheetMetaDto {
    /// Part number as printed.
    pub part_number: String,
    /// Manufacturer.
    pub manufacturer: String,
    /// Datasheet title as printed.
    pub document_title: String,
    /// Manufacturer document number, if any.
    pub document_number: Option<String>,
    /// Revision as printed.
    pub revision: String,
}

/// Replaces the document metadata of the candidate.
#[flutter_rust_bridge::frb(sync)]
pub fn datasheet_set_metadata(
    candidate_json: String,
    meta: DatasheetMetaDto,
) -> Result<DatasheetViewDto, String> {
    crate::datasheet::set_metadata(&candidate_json, meta)
}

/// Adds the values the assistant proposed (the result JSON of the `propose_component` tool, or
/// a bare candidate) to `candidate_json`: keys the candidate does not have yet are taken over
/// (unconfirmed, origin `assistant`), existing values stay; blank metadata is filled. Errors:
/// not a proposal, other device kind than a candidate that already has values.
#[flutter_rust_bridge::frb(sync)]
pub fn datasheet_merge_proposal(
    candidate_json: String,
    proposal_json: String,
) -> Result<DatasheetViewDto, String> {
    crate::datasheet::merge_proposal(&candidate_json, &proposal_json)
}

/// What the user types in the import dialog besides the values (mirrors
/// `jouleon_library::datasheet::ConfirmInput`).
#[derive(Debug, Clone, PartialEq)]
pub struct DatasheetConfirmDto {
    /// Library id of the new record (unique, not `example-*`).
    pub id: String,
    /// Description.
    pub description: String,
    /// Technology, e.g. `"SiC MOSFET"`.
    pub technology: String,
    /// IGBT package: `"discrete"` or `"module"` (required for IGBTs, ignored for MOSFETs).
    pub package: Option<String>,
    /// Who checked the values.
    pub reviewer: String,
    /// Where the datasheet was obtained, if known.
    pub url: Option<String>,
    /// Freewheeling device of the E_on test. For an IGBT only `recovery_free` counts: its antiparallel diode has no
    /// recovery.
    pub freewheel: FreewheelDto,
}

/// Kind of a freewheeling device (`jouleon_core::losses::FreewheelKind`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FreewheelKindDto {
    /// Body diode of a MOSFET or another pn diode.
    WithRecovery,
    /// SiC Schottky diode or GaN HEMT.
    WithoutRecovery,
}

/// What a datasheet says about freewheeling and recovery of a MOSFET (`jouleon_core::losses::FreewheelData`).
#[derive(Debug, Clone, PartialEq)]
pub struct FreewheelDto {
    /// Freewheeling device of the test that gave E_on; `None`: not stated.
    pub e_on_diode: Option<FreewheelKindDto>,
    /// E_on in J with the other kind of freewheeling device, at the same test point; needs `e_on_diode`.
    pub e_on_other: Option<f64>,
    /// The part conducts in reverse without recovery (GaN HEMT, IGBT with a SiC Schottky diode).
    pub recovery_free: bool,
}

/// Builds the library record from the reviewed candidate (`jouleon_library::datasheet::confirm`)
/// and adds it to the user library `user_library_json` (`None`: a new, empty one). Returns the
/// new library file text (`write_library`), which the app saves. Errors: values missing or not
/// confirmed (the message lists the keys), id already used (also by the built-in library),
/// metadata missing, validation errors.
pub fn datasheet_save_to_library(
    candidate_json: String,
    input: DatasheetConfirmDto,
    user_library_json: Option<String>,
) -> Result<String, String> {
    crate::datasheet::save(&candidate_json, input, user_library_json.as_deref())
}

/// The records of a user library file, for display (same shape as [`list_components`]: MOSFETs,
/// then IGBT records). Errors: the file is not a valid library.
#[flutter_rust_bridge::frb(sync)]
pub fn user_library_components(user_library_json: String) -> Result<Vec<ComponentInfo>, String> {
    let lib = jouleon_library::read_library(&user_library_json).map_err(|e| e.to_string())?;
    Ok(crate::components::infos(
        &lib,
        ComponentOriginDto::UserLibrary,
        false,
    ))
}

// ---------------------------------------------------------------------------------------------
// Git workspace (Git support G4/G5, jouleon/jouleon#355 and #356)
//
// A workspace is a Git repository with the layout of `jouleon_io::workspace` (projects,
// library record files, manifest). The work is done by `jouleon-vcs` (`src/vcs.rs` maps the
// data); every function opens the workspace at `root` again, so the bridge keeps no state.
// The functions without `sync` run on a worker thread of the bridge, never on the UI thread.
// Errors are texts that start with a code in brackets (`[network]`, `[auth]`, `[no_remote]`,
// `[not_fast_forward]`, `[rejected]`, `[uncommitted]`, `[conflicts]`, `[invalid]`,
// `[not_a_workspace]`, `[git]`, `[io]`, `[protocol]`, `[unavailable]`), so the app can tell
// "offline" from "sign in" without parsing the message. The web demo has no Git: every call
// fails with `[unavailable]` there and [`vcs_available`] is `false`. Credentials are never
// written to disk, into a workspace or into an error text.

/// Runs `$call` (a `Result<_, String>`) where Git is available; in the web demo (`wasm32`) the
/// arguments are dropped and the call fails with `[unavailable]`.
macro_rules! git_only {
    ($call:expr; $($arg:ident),*) => {{
        #[cfg(not(target_arch = "wasm32"))]
        return $call;
        #[cfg(target_arch = "wasm32")]
        {
            $(let _ = &$arg;)*
            return Err("[unavailable] Git is not available in the web demo".to_string());
        }
    }};
}

/// Credentials for an https remote: user name and token (personal access token or OAuth
/// token), sent as HTTP basic authentication. Kept in the operating system's key store by the
/// app; never written to a workspace, a log or an error text.
#[derive(Clone, PartialEq)]
pub struct VcsCredentialsDto {
    /// User name; for GitHub tokens any name works (`x-access-token`).
    pub username: String,
    /// The token.
    pub token: String,
}

impl std::fmt::Debug for VcsCredentialsDto {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("VcsCredentialsDto")
            .field("username", &self.username)
            .field("token", &"<redacted>")
            .finish()
    }
}

/// Author of commits and tags.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VcsAuthorDto {
    /// Display name.
    pub name: String,
    /// E-mail address (may be a no-reply address).
    pub email: String,
}

/// How a file differs.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum VcsChangeStatusDto {
    /// New file.
    Added,
    /// Changed content.
    Modified,
    /// Removed file.
    Deleted,
}

/// An uncommitted change of the working tree.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VcsFileStatusDto {
    /// Path relative to the workspace root, `/` separated.
    pub path: String,
    /// What changed.
    pub status: VcsChangeStatusDto,
}

/// State of a workspace.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VcsStatusDto {
    /// Workspace folder (absolute).
    pub root: String,
    /// Display name from the manifest.
    pub name: String,
    /// Current branch, `None` for a detached HEAD.
    pub branch: Option<String>,
    /// Current commit (hex), `None` before the first commit.
    pub head: Option<String>,
    /// Remote URL without credentials, `None` without a remote.
    pub remote_url: Option<String>,
    /// `true` if the remote-tracking branch of the current branch exists.
    pub has_upstream: bool,
    /// Local commits the remote lacks.
    pub ahead: u32,
    /// Remote commits the local branch lacks (as of the last fetch).
    pub behind: u32,
    /// Uncommitted changes, sorted by path.
    pub changes: Vec<VcsFileStatusDto>,
}

/// One readable change of a value: path in the file and the values with SI prefix and unit
/// (`jouleon_io::workspace::diff_files`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VcsFileChangeDto {
    /// Location in the file, e.g. `study.operating_point.f_sw`.
    pub path: String,
    /// The value before, e.g. `200 kHz`; `None` if it was added.
    pub old: Option<String>,
    /// The value after; `None` if it was removed.
    pub new: Option<String>,
}

/// A file that differs between two revisions.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VcsFileDiffDto {
    /// Path in the workspace.
    pub path: String,
    /// Added, modified or deleted.
    pub status: VcsChangeStatusDto,
    /// Readable changes (empty for added or deleted files and for files that are not project,
    /// library or manifest files).
    pub changes: Vec<VcsFileChangeDto>,
}

/// One commit.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VcsCommitDto {
    /// Full id (hex).
    pub id: String,
    /// First line of the message.
    pub summary: String,
    /// Whole message.
    pub message: String,
    /// Author name.
    pub author: String,
    /// Author e-mail.
    pub email: String,
    /// Author time in s since the Unix epoch (UTC).
    pub time: i64,
    /// Parent ids; two for a merge.
    pub parents: Vec<String>,
}

/// A commit with its changed files (against its first parent).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VcsCommitChangesDto {
    /// The commit.
    pub commit: VcsCommitDto,
    /// Its changed files with readable changes.
    pub files: Vec<VcsFileDiffDto>,
}

/// A branch.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VcsBranchDto {
    /// Short name, e.g. `main`.
    pub name: String,
    /// `true` for the checked-out branch.
    pub current: bool,
    /// `true` if the branch exists on the remote.
    pub has_upstream: bool,
    /// `true` if only the remote has it (switching to it creates the local branch).
    pub remote_only: bool,
}

/// A tag (a released version).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VcsTagDto {
    /// Tag name, e.g. `project/buck/v1.0.0`.
    pub name: String,
    /// The version part, e.g. `1.0.0`; `None` if the name does not end in `vX.Y.Z`.
    pub version: Option<String>,
    /// Commit id (hex).
    pub commit: String,
    /// Release notes.
    pub message: String,
    /// Tag time in s since the Unix epoch (UTC).
    pub time: i64,
}

/// SemVer suggestions for the next release of a project or the library.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VcsVersionSuggestionDto {
    /// The highest released version, `None` before the first release.
    pub last: Option<String>,
    /// Next patch version (`1.2.4` after `1.2.3`; `1.0.0` before the first release).
    pub patch: String,
    /// Next minor version (`1.3.0`; `1.0.0` before the first release).
    pub minor: String,
    /// Next major version (`2.0.0`; `1.0.0` before the first release).
    pub major: String,
}

/// Result of [`vcs_release`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VcsReleaseDto {
    /// The created tag.
    pub tag: String,
    /// `true` if the tag reached the remote.
    pub pushed: bool,
    /// Why the push failed (error text with code), `None` if pushed or without a remote.
    pub push_error: Option<String>,
}

/// A value changed differently on both sides of a merge.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VcsValueConflictDto {
    /// Location in the file; also the key of its resolution.
    pub path: String,
    /// Common ancestor's value with unit; `None` if both sides added it.
    pub base: Option<String>,
    /// Local value ("mine"); `None` if removed locally.
    pub ours: Option<String>,
    /// Incoming value ("theirs"); `None` if removed on the other side.
    pub theirs: Option<String>,
}

/// A file that needs the user's decision.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VcsConflictFileDto {
    /// Path in the workspace.
    pub path: String,
    /// Display name: project name or library part id from the file, else the path.
    pub title: String,
    /// Conflicting values (resolvable one by one); empty when only a whole-file choice works.
    pub values: Vec<VcsValueConflictDto>,
    /// Why the file cannot merge value by value, `None` when [`Self::values`] lists them.
    pub reason: Option<String>,
    /// The local side removed the file.
    pub removed_here: bool,
    /// The incoming side removed the file.
    pub removed_there: bool,
}

/// What a pull or a branch merge did.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum VcsPullKindDto {
    /// Nothing new.
    UpToDate,
    /// The branch moved forward to the incoming commit.
    FastForward,
    /// A merge commit joined both sides.
    Merged,
    /// Nothing changed; the conflicts need the user's choices.
    Conflicts,
}

/// Result of [`vcs_pull`] and [`vcs_merge_branch`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VcsPullOutcomeDto {
    /// What happened.
    pub kind: VcsPullKindDto,
    /// The new head for `FastForward` and `Merged`.
    pub head: Option<String>,
    /// The conflicts for `Conflicts`, else empty.
    pub conflicts: Vec<VcsConflictFileDto>,
}

/// One side of a conflicting value.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum VcsSideDto {
    /// The local value ("mine").
    Ours,
    /// The incoming value ("theirs").
    Theirs,
}

/// Choice for a whole conflicting file.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum VcsFileChoiceDto {
    /// Keep the local version.
    Ours,
    /// Take the incoming version.
    Theirs,
    /// Keep the local version and add the incoming one as a copy (`<name>-theirs`).
    Both,
}

/// The side chosen for one conflicting value.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VcsValueResolutionDto {
    /// File path in the workspace.
    pub file: String,
    /// Value path ([`VcsValueConflictDto::path`]).
    pub path: String,
    /// The chosen side.
    pub side: VcsSideDto,
}

/// The choice for one whole file.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VcsFileResolutionDto {
    /// File path in the workspace.
    pub file: String,
    /// The choice.
    pub choice: VcsFileChoiceDto,
}

/// The user's choices for a merge (empty: none yet).
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct VcsResolutionsDto {
    /// Sides per conflicting value.
    pub values: Vec<VcsValueResolutionDto>,
    /// Choices per whole file (win over `values` of the same file).
    pub files: Vec<VcsFileResolutionDto>,
}

/// Result of [`vcs_merge_project`]: the merged file, or why there is none.
#[derive(Clone, Debug, PartialEq)]
pub struct VcsSaveMergeDto {
    /// The merged project file, `None` if it needs a decision.
    pub json: Option<String>,
    /// Values that both sides changed, when no side was given.
    pub conflicts: Vec<VcsValueConflictDto>,
    /// Why the files cannot be merged value by value (e.g. one is not a valid project).
    pub reason: Option<String>,
}

/// Result of [`vcs_push`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VcsPushOutcomeDto {
    /// `false` if the remote already had the commit.
    pub pushed: bool,
    /// The pushed branch.
    pub branch: Option<String>,
}

/// A library workspace pinned at a tag in the manifest.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VcsPinnedLibraryDto {
    /// Short name (letters, digits, `-`, `_`, `.`), unique in the manifest.
    pub name: String,
    /// Clone URL (https or a local folder).
    pub url: String,
    /// The pinned tag, e.g. `library/v1.3.0`.
    pub tag: String,
}

/// The workspace manifest.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VcsManifestDto {
    /// Display name.
    pub name: String,
    /// Pinned team libraries.
    pub libraries: Vec<VcsPinnedLibraryDto>,
}

/// The parts of a pinned team library at its tag (read-only).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VcsTeamLibraryDto {
    /// The pin.
    pub pin: VcsPinnedLibraryDto,
    /// Library file text (`write_library` format) of the parts at the pinned tag; `None` if
    /// the tag has no parts.
    pub library_json: Option<String>,
    /// Highest `library/vX.Y.Z` tag on the remote above the pinned one, `None` if the pin is
    /// the newest (or the remote could not be reached).
    pub newer_tag: Option<String>,
    /// `true` if the remote could not be reached and the cached copy was used.
    pub offline: bool,
}

/// A started GitHub device sign-in.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VcsDeviceCodeDto {
    /// Secret code of this sign-in, passed back to [`vcs_device_poll`]; never shown.
    pub device_code: String,
    /// Code the user types on the verification page.
    pub user_code: String,
    /// Page where the user enters the code.
    pub verification_uri: String,
    /// Lifetime of the codes in s.
    pub expires_in: u32,
    /// Smallest wait between two polls in s.
    pub interval: u32,
}

/// State of a device sign-in.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum VcsDeviceStateDto {
    /// The user has not entered the code yet.
    Pending,
    /// Polled too fast; wait [`VcsDevicePollDto::interval`] s.
    SlowDown,
    /// Signed in; [`VcsDevicePollDto::credentials`] holds the token.
    Token,
    /// The user declined.
    Denied,
    /// The codes expired.
    Expired,
}

/// Answer of [`vcs_device_poll`].
#[derive(Debug, Clone, PartialEq)]
pub struct VcsDevicePollDto {
    /// The state.
    pub state: VcsDeviceStateDto,
    /// New poll interval in s for `SlowDown`.
    pub interval: Option<u32>,
    /// The credentials for `Token`.
    pub credentials: Option<VcsCredentialsDto>,
}

/// `true` where Git workspaces work (desktop and Android), `false` in the web demo.
#[flutter_rust_bridge::frb(sync)]
pub fn vcs_available() -> bool {
    cfg!(not(target_arch = "wasm32"))
}

/// Creates a workspace in the folder `root` (created if missing; must not hold a repository):
/// manifest named `name`, `.gitignore`, `.gitattributes` and a first commit by `author`.
pub fn vcs_init(root: String, name: String, author: VcsAuthorDto) -> Result<VcsStatusDto, String> {
    git_only!(crate::vcs::init(&root, &name, &author); root, name, author)
}

/// Clones the workspace at `url` (https or a local folder) into the empty or missing folder
/// `root`.
pub fn vcs_clone(
    url: String,
    root: String,
    credentials: Option<VcsCredentialsDto>,
) -> Result<VcsStatusDto, String> {
    git_only!(crate::vcs::clone(&url, &root, credentials.as_ref()); url, root, credentials)
}

/// Branch, head, remote, ahead/behind and uncommitted changes of the workspace at `root`.
/// Errors with `[not_a_workspace]` if `root` is none.
pub fn vcs_status(root: String) -> Result<VcsStatusDto, String> {
    git_only!(crate::vcs::status(&root); root)
}

/// Sets the remote of the workspace (credentials in the URL are dropped).
pub fn vcs_set_remote(root: String, url: String) -> Result<VcsStatusDto, String> {
    git_only!(crate::vcs::set_remote(&root, &url); root, url)
}

/// A commit message for the uncommitted changes, made from the readable changes: one line per
/// file, e.g. `Buck 48→12 V: f_sw 200 kHz → 250 kHz`. Empty if nothing changed.
pub fn vcs_commit_message(root: String) -> Result<String, String> {
    git_only!(crate::vcs::commit_message(&root); root)
}

/// Commits every change of the working tree; the new commit id, `None` if nothing changed.
pub fn vcs_commit_all(
    root: String,
    message: String,
    author: VcsAuthorDto,
) -> Result<Option<String>, String> {
    git_only!(crate::vcs::commit_all(&root, &message, &author); root, message, author)
}

/// Fetches and merges the remote's current branch by meaning. The working tree must be clean.
/// On conflicts nothing changes: call again with the user's `resolutions`.
pub fn vcs_pull(
    root: String,
    credentials: Option<VcsCredentialsDto>,
    author: VcsAuthorDto,
    resolutions: VcsResolutionsDto,
) -> Result<VcsPullOutcomeDto, String> {
    git_only!(crate::vcs::pull(&root, credentials.as_ref(), &author, &resolutions);
        root, credentials, author, resolutions)
}

/// Pushes the current branch. `[not_fast_forward]`: pull first.
pub fn vcs_push(
    root: String,
    credentials: Option<VcsCredentialsDto>,
) -> Result<VcsPushOutcomeDto, String> {
    git_only!(crate::vcs::push(&root, credentials.as_ref()); root, credentials)
}

/// Drops every uncommitted change (files go back to the last commit, new files are removed).
pub fn vcs_discard_changes(root: String) -> Result<VcsStatusDto, String> {
    git_only!(crate::vcs::discard_changes(&root); root)
}

/// Local branches and the remote's branches that have no local one yet, sorted by name.
pub fn vcs_branches(root: String) -> Result<Vec<VcsBranchDto>, String> {
    git_only!(crate::vcs::branches(&root); root)
}

/// Creates branch `name` at the current commit (does not switch).
pub fn vcs_create_branch(root: String, name: String) -> Result<(), String> {
    git_only!(crate::vcs::create_branch(&root, &name); root, name)
}

/// Switches to branch `name`. The working tree must be clean (`[uncommitted]`).
pub fn vcs_switch_branch(root: String, name: String) -> Result<VcsStatusDto, String> {
    git_only!(crate::vcs::switch_branch(&root, &name); root, name)
}

/// Deletes the local branch `name` (not the current one).
pub fn vcs_delete_branch(root: String, name: String) -> Result<(), String> {
    git_only!(crate::vcs::delete_branch(&root, &name); root, name)
}

/// Merges branch `name` into the current branch by meaning, like [`vcs_pull`].
pub fn vcs_merge_branch(
    root: String,
    name: String,
    author: VcsAuthorDto,
    resolutions: VcsResolutionsDto,
) -> Result<VcsPullOutcomeDto, String> {
    git_only!(crate::vcs::merge_branch(&root, &name, &author, &resolutions);
        root, name, author, resolutions)
}

/// The host's page for a pull/merge request from `branch` into `base` (GitHub, GitLab, Gitea
/// style hosts); `None` for other remotes.
pub fn vcs_pull_request_url(
    root: String,
    branch: String,
    base: String,
) -> Result<Option<String>, String> {
    git_only!(crate::vcs::pull_request_url(&root, &branch, &base); root, branch, base)
}

/// Tag prefix of the released versions of the workspace file `path` (relative):
/// `project/<slug>/` for `projects/<slug>.jouleon`, `library/` for the library (any path below
/// `library/` or an empty path).
#[flutter_rust_bridge::frb(sync)]
pub fn vcs_release_prefix(path: String) -> String {
    crate::vcs::release_prefix(&path)
}

/// Tags whose name starts with `prefix` (`""`: all), newest first.
pub fn vcs_tags(root: String, prefix: String) -> Result<Vec<VcsTagDto>, String> {
    git_only!(crate::vcs::tags(&root, &prefix); root, prefix)
}

/// SemVer suggestions from the highest `<prefix>vX.Y.Z` tag.
pub fn vcs_next_versions(root: String, prefix: String) -> Result<VcsVersionSuggestionDto, String> {
    git_only!(crate::vcs::next_versions(&root, &prefix); root, prefix)
}

/// Releases a version: annotated tag `<prefix>v<version>` (`version` = `X.Y.Z`) at the current
/// commit with `notes`, pushed if the workspace has a remote. Uncommitted changes are not part
/// of the release (commit first).
pub fn vcs_release(
    root: String,
    prefix: String,
    version: String,
    notes: String,
    author: VcsAuthorDto,
    credentials: Option<VcsCredentialsDto>,
) -> Result<VcsReleaseDto, String> {
    git_only!(crate::vcs::release(&root, &prefix, &version, &notes, &author, credentials.as_ref());
        root, prefix, version, notes, author, credentials)
}

/// History of the current branch, newest first, at most `limit` commits; with `path`, only
/// commits that changed that file, each with its readable changes.
pub fn vcs_history(
    root: String,
    path: Option<String>,
    limit: u32,
) -> Result<Vec<VcsCommitChangesDto>, String> {
    git_only!(crate::vcs::history(&root, path.as_deref(), limit); root, path, limit)
}

/// Files that differ from revision `from` to revision `to` (`None`: the working tree),
/// optionally only `path`, with readable changes. Revisions: branch, tag or commit id.
pub fn vcs_diff(
    root: String,
    from: String,
    to: Option<String>,
    path: Option<String>,
) -> Result<Vec<VcsFileDiffDto>, String> {
    git_only!(crate::vcs::diff(&root, &from, to.as_deref(), path.as_deref()); root, from, to, path)
}

/// The text of `path` at revision `rev`, `None` if it did not exist there.
pub fn vcs_file_at(root: String, rev: String, path: String) -> Result<Option<String>, String> {
    git_only!(crate::vcs::file_at(&root, &rev, &path); root, rev, path)
}

/// Every value of a project, library or manifest file as a readable row (path and value with
/// unit in [`VcsFileChangeDto::new`]), for the read-only view of a released version.
#[flutter_rust_bridge::frb(sync)]
pub fn vcs_values(json: String) -> Result<Vec<VcsFileChangeDto>, String> {
    crate::vcs::values(&json)
}

/// Restores `path` to its state at `rev` as a new commit (history is never rewritten); the new
/// commit id, `None` if the file was already in that state.
pub fn vcs_restore(
    root: String,
    rev: String,
    path: String,
    author: VcsAuthorDto,
) -> Result<Option<String>, String> {
    git_only!(crate::vcs::restore(&root, &rev, &path, &author); root, rev, path, author)
}

/// Absolute path for saving the project `name` in the workspace: `projects/<slug>.jouleon`, or
/// `projects/<slug>-2.jouleon` … if that file exists. `current` (the project's file) is kept
/// if it is already in the workspace's project folder.
#[flutter_rust_bridge::frb(sync)]
pub fn vcs_project_path(root: String, name: String, current: Option<String>) -> String {
    crate::vcs::project_path(&root, &name, current.as_deref())
}

/// Merges two states of one project file by meaning before a save: `ours` from the editor and
/// `theirs` from the disk, which a sync changed after the editor had read `base`. `side`
/// decides the values that both changed; without it they are returned as conflicts. The stored
/// schematic of a template study is left out of the result (it follows from the study).
#[flutter_rust_bridge::frb(sync)]
pub fn vcs_merge_project(
    base: String,
    ours: String,
    theirs: String,
    side: Option<VcsSideDto>,
) -> VcsSaveMergeDto {
    crate::vcs::merge_project(&base, &ours, &theirs, side)
}

/// `path` relative to the workspace `root` (`/` separated), `None` if it is outside.
#[flutter_rust_bridge::frb(sync)]
pub fn vcs_relative_path(root: String, path: String) -> Option<String> {
    crate::vcs::relative_path(&root, &path)
}

/// Workspace path of the record file of library part `id` (`library/parts/<file name>`).
#[flutter_rust_bridge::frb(sync)]
pub fn vcs_library_record_path(id: String) -> String {
    jouleon_io::workspace::library_record_path(&id)
}

/// The workspace's own library (`library/parts/*.json`) as one library file text
/// (`write_library` format), `None` if it has no parts.
pub fn vcs_library_load(root: String) -> Result<Option<String>, String> {
    git_only!(crate::vcs::library_load(&root); root)
}

/// Writes the library file text `library_json` as record files to `library/parts/`: changed
/// records are rewritten, removed ones deleted, unchanged files left alone.
pub fn vcs_library_save(root: String, library_json: String) -> Result<(), String> {
    git_only!(crate::vcs::library_save(&root, &library_json); root, library_json)
}

/// The manifest of the workspace.
pub fn vcs_manifest(root: String) -> Result<VcsManifestDto, String> {
    git_only!(crate::vcs::manifest(&root); root)
}

/// Adds the pinned library `library` to the manifest, or replaces the one with its name (e.g.
/// a new tag). Not committed.
pub fn vcs_pin_library(
    root: String,
    library: VcsPinnedLibraryDto,
) -> Result<VcsManifestDto, String> {
    git_only!(crate::vcs::pin_library(&root, &library); root, library)
}

/// Removes the pinned library `name` from the manifest. Not committed.
pub fn vcs_unpin_library(root: String, name: String) -> Result<VcsManifestDto, String> {
    git_only!(crate::vcs::unpin_library(&root, &name); root, name)
}

/// The parts of the pinned library `name` at its tag (clone or fetch below
/// `.jouleon-cache/libraries/`, offline the cached copy) and a newer tag on its remote. `url` is
/// the address that `credentials` belong to; if the pin has another one by now, nothing is
/// contacted and the call fails.
pub fn vcs_team_library(
    root: String,
    name: String,
    url: String,
    credentials: Option<VcsCredentialsDto>,
) -> Result<VcsTeamLibraryDto, String> {
    git_only!(crate::vcs::team_library(&root, &name, &url, credentials.as_ref()); root, name, url, credentials)
}

/// Joins library file texts for the part pickers: `own` first, then `others`; a record whose id
/// an earlier library already has is left out. `None` if all are empty.
#[flutter_rust_bridge::frb(sync)]
pub fn vcs_join_libraries(
    own: Option<String>,
    others: Vec<String>,
) -> Result<Option<String>, String> {
    crate::vcs::join_libraries(own.as_deref(), &others)
}

/// Starts a GitHub device sign-in for the OAuth app `client_id` (scope `repo`).
pub fn vcs_device_start(client_id: String) -> Result<VcsDeviceCodeDto, String> {
    git_only!(crate::vcs::device_start(&client_id); client_id)
}

/// Asks GitHub once whether the device sign-in `device_code` is done. Wait the interval
/// between calls.
pub fn vcs_device_poll(client_id: String, device_code: String) -> Result<VcsDevicePollDto, String> {
    git_only!(crate::vcs::device_poll(&client_id, &device_code); client_id, device_code)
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
        include_str!("../tests/shared/jouleon-io/data/v4_buck_switching.jouleon");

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
        let (esr, c_out) = (a.simulation.esr, a.simulation.c_out);
        assert_eq!(ra.balance, project_evaluate(a.project, esr, c_out).unwrap());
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
