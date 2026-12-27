//! Import of a hand-drawn circuit from a photo (jouleon/jouleon#407): the photo, the draft the user
//! edits, and the review of `jouleon_io::sketch`.
//!
//! This module is a `rust_input` of `flutter_rust_bridge` (see `app/flutter_rust_bridge.yaml`);
//! the generated Dart code lives in `app/lib/src/rust/sketch.dart`.
//!
//! Only mapping. Finding the parts, tracing, pins, values, questions, layout and the recognition
//! of converters are `jouleon-io`; reading the photo with a language model is
//! `jouleon_ai::sketch`. Coordinates are px of the photo given to [`SketchImage::new`].

use std::sync::{Mutex, PoisonError};

use flutter_rust_bridge::DartFnFuture;
use jouleon_ai::sketch::{read_sketch, MAX_PICTURE_EDGE};
use jouleon_ai::{LlmBackend, Picture};
use jouleon_io::sketch::{
    find_parts, review, trace_draft, CrossingChoice, DraftPart, GrayImage, IssueLevel, PinRef,
    Point, Rect, Side, SketchDraft, Trace, ValueSource,
};
use jouleon_io::{recognise_templates, template_project, SymbolParameter, TemplateHint};

use crate::api::{
    AssistantConfigDto, PlatformPromptDto, PlatformReplyDto, ProjectFileDto, RunControl, Topology,
};
use crate::schematic::{kind_from_io, kind_to_io, SchematicDto, SchematicSymbolKind};

/// The photo of a drawing: brightness only, in memory only. Opaque in Dart.
#[flutter_rust_bridge::frb(opaque)]
pub struct SketchImage {
    image: GrayImage,
    /// The last trace with what it depends on: boxes, writing and crossings.
    traced: Mutex<Option<(SketchDraft, Trace)>>,
}

impl SketchImage {
    /// The photo from its pixels, RGBA with 8 bits each, row by row; `width` and `height` in px.
    /// Data around the pixels (camera, position) never gets here.
    pub fn new(width: u32, height: u32, rgba: Vec<u8>) -> Result<SketchImage, String> {
        let image = GrayImage::from_rgba(width, height, &rgba).map_err(|e| e.to_string())?;
        Ok(SketchImage {
            image,
            traced: Mutex::new(None),
        })
    }

    /// The wires for `draft`; followed again only if something changed that they depend on.
    fn trace(&self, draft: &SketchDraft) -> Trace {
        let mut key = SketchDraft::default();
        (key.width, key.height) = (draft.width, draft.height);
        key.parts = draft
            .parts
            .iter()
            .map(|p| DraftPart::new("", None, p.area))
            .collect();
        key.texts.clone_from(&draft.texts);
        key.crossings.clone_from(&draft.crossings);
        let mut last = self.traced.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some((k, t)) = last.as_ref() {
            if *k == key {
                return t.clone();
            }
        }
        let t = trace_draft(&self.image, draft);
        *last = Some((key, t.clone()));
        t
    }

    /// The photo as it is sent to a language model: grey, at most [`MAX_PICTURE_EDGE`] px, PNG.
    fn picture(&self) -> Result<Picture, String> {
        let (small, _) = self.image.reduced(MAX_PICTURE_EDGE);
        let mut data = Vec::new();
        let mut png = png::Encoder::new(&mut data, small.width(), small.height());
        png.set_color(png::ColorType::Grayscale);
        png.set_depth(png::BitDepth::Eight);
        let written = png
            .write_header()
            .and_then(|mut w| w.write_image_data(small.pixels()));
        written.map_err(|e| e.to_string())?;
        Ok(Picture::new(
            "image/png",
            data,
            small.width(),
            small.height(),
        ))
    }
}

/// A place in the photo, px.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SketchPointDto {
    /// px from the left edge.
    pub x: f64,
    /// px from the top edge.
    pub y: f64,
}

/// A box in the photo, px.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SketchRectDto {
    /// Left edge, px.
    pub x0: f64,
    /// Top edge, px.
    pub y0: f64,
    /// Right edge, px.
    pub x1: f64,
    /// Bottom edge, px.
    pub y1: f64,
}

/// A side of a part box (mirrors `jouleon_io::sketch::Side`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SketchSide {
    /// Upper edge.
    Top,
    /// Right edge.
    Right,
    /// Lower edge.
    Bottom,
    /// Left edge.
    Left,
}

/// A part of the draft (mirrors `jouleon_io::sketch::DraftPart`).
#[derive(Debug, Clone, PartialEq)]
pub struct SketchPartDto {
    /// Name, unique in the draft.
    pub name: String,
    /// Kind; `None` for a symbol Jouleon has no part for. A transformer is
    /// [`SchematicSymbolKind::Transformer`] whatever its number of windings.
    pub kind: Option<SchematicSymbolKind>,
    /// Box around the symbol, px.
    pub area: SketchRectDto,
    /// Side with the first pin (plus, anode, drain, collector, tail of the arrow, output).
    pub first_pin: Option<SketchSide>,
    /// Transformer: per winding true if the dot is at the lower or right end; empty: not known.
    pub dots_reversed: Vec<bool>,
    /// The writing next to the part, or the name of a net label.
    pub text: Option<String>,
    /// Value entered by the user in the SI unit of the kind (Ω, F, H, V, A).
    pub value: Option<f64>,
    /// How sure the recogniser was, 0 to 1.
    pub confidence: Option<f64>,
    /// What an unknown symbol looks like.
    pub label: Option<String>,
}

/// A pin by the names of part and pin.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SketchPinDto {
    /// Part name.
    pub part: String,
    /// Pin name, e.g. `drain`.
    pub pin: String,
}

/// Two pins the user connected.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SketchJoinDto {
    /// One pin.
    pub a: SketchPinDto,
    /// The other pin.
    pub b: SketchPinDto,
}

/// The user's decision about a crossing of two wires.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SketchCrossingDto {
    /// Place, px.
    pub at: SketchPointDto,
    /// True: connected.
    pub connected: bool,
}

/// The pins of a net as the language model read them.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SketchReadNetDto {
    /// Pins on the net.
    pub pins: Vec<SketchPinDto>,
}

/// What was found in the photo and what the user decided (mirrors
/// `jouleon_io::sketch::SketchDraft`).
#[derive(Debug, Clone, PartialEq)]
pub struct SketchDraftDto {
    /// Width of the photo, px.
    pub width: u32,
    /// Height of the photo, px.
    pub height: u32,
    /// Parts.
    pub parts: Vec<SketchPartDto>,
    /// Boxes around writing.
    pub texts: Vec<SketchRectDto>,
    /// Decisions about crossings.
    pub crossings: Vec<SketchCrossingDto>,
    /// Pins the user connected.
    pub joins: Vec<SketchJoinDto>,
    /// Keys of the issues the user accepted.
    pub accepted: Vec<String>,
    /// Pin on the reference net where no ground is drawn.
    pub ground: Option<SketchPinDto>,
    /// Connections as the language model read them, only compared.
    pub read_nets: Vec<SketchReadNetDto>,
}

/// Where the value of a part comes from.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SketchValueSource {
    /// Read from the photo.
    Read,
    /// Entered by the user.
    Entered,
    /// Starting value of the editor: nobody wrote it.
    Default,
}

/// A pin of a reviewed part.
#[derive(Debug, Clone, PartialEq)]
pub struct SketchPinViewDto {
    /// Pin name.
    pub name: String,
    /// Place, px.
    pub at: SketchPointDto,
    /// Index of its net in [`SketchReviewDto::nets`]; `None` for an open pin.
    pub net: Option<u32>,
}

/// A part as it will be placed, in the order of the draft.
#[derive(Debug, Clone, PartialEq)]
pub struct SketchPartViewDto {
    /// Pins.
    pub pins: Vec<SketchPinViewDto>,
    /// Value in `unit`; `None` for a kind without a single value.
    pub value: Option<f64>,
    /// SI unit of the value.
    pub unit: Option<String>,
    /// Origin of the value or the parameters.
    pub value_source: Option<SketchValueSource>,
}

/// A line in the photo.
#[derive(Debug, Clone, PartialEq)]
pub struct SketchLineDto {
    /// Points, px.
    pub points: Vec<SketchPointDto>,
}

/// A net found by following the wires.
#[derive(Debug, Clone, PartialEq)]
pub struct SketchNetDto {
    /// `0` for ground, the name of a label, else `n1`, `n2`, ….
    pub name: String,
    /// Pins on it.
    pub pins: Vec<SketchPinDto>,
    /// The wires as followed.
    pub lines: Vec<SketchLineDto>,
}

/// How much an issue matters.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SketchIssueLevel {
    /// To be answered before the circuit is taken over.
    Question,
    /// Worth a look.
    Check,
    /// For information.
    Info,
}

/// An open question about the draft.
#[derive(Debug, Clone, PartialEq)]
pub struct SketchIssueDto {
    /// Key for [`SketchDraftDto::accepted`].
    pub key: String,
    /// Code, snake case (`jouleon_io::sketch::IssueCode`), e.g. `open_pin`.
    pub code: String,
    /// How much it matters.
    pub level: SketchIssueLevel,
    /// English text.
    pub message: String,
    /// Part concerned.
    pub part: Option<String>,
    /// Place, px.
    pub at: Option<SketchPointDto>,
    /// A connection that would settle it.
    pub join: Option<SketchJoinDto>,
    /// A pin that is probably on ground.
    pub ground: Option<SketchPinDto>,
}

/// A difference or note of a [`TemplateMatchDto`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TemplateHintDto {
    /// Code, snake case (`jouleon_io::TemplateHintCode`), e.g. `swapped`.
    pub code: String,
    /// Names of the symbols concerned.
    pub parts: Vec<String>,
}

/// A converter template that a circuit matches (mirrors `jouleon_io::TemplateMatch`).
#[derive(Debug, Clone, PartialEq)]
pub struct TemplateMatchDto {
    /// The template.
    pub topology: Topology,
    /// Differences; empty for an exact match, the only one with a `project`.
    pub differences: Vec<TemplateHintDto>,
    /// What the template calculates otherwise than drawn.
    pub notes: Vec<TemplateHintDto>,
    /// Symbols that are not part of the converter.
    pub left_out: Vec<String>,
    /// Keys of the operating point that the circuit does not tell: defaults of the template.
    pub missing: Vec<String>,
    /// The template project with the values of the circuit.
    pub project: Option<ProjectFileDto>,
}

/// Result of [`sketch_review`].
#[derive(Debug, Clone, PartialEq)]
pub struct SketchReviewDto {
    /// Parts in the order of the draft.
    pub parts: Vec<SketchPartViewDto>,
    /// Nets.
    pub nets: Vec<SketchNetDto>,
    /// Open questions, the most important first.
    pub issues: Vec<SketchIssueDto>,
    /// The circuit as a schematic.
    pub schematic: SchematicDto,
    /// Converters it matches.
    pub templates: Vec<TemplateMatchDto>,
}

fn point(p: Point) -> SketchPointDto {
    SketchPointDto {
        x: f64::from(p.x),
        y: f64::from(p.y),
    }
}

fn rect(r: &SketchRectDto) -> Rect {
    Rect::new(r.x0 as f32, r.y0 as f32, r.x1 as f32, r.y1 as f32)
}

fn rect_dto(r: &Rect) -> SketchRectDto {
    SketchRectDto {
        x0: f64::from(r.x0),
        y0: f64::from(r.y0),
        x1: f64::from(r.x1),
        y1: f64::from(r.y1),
    }
}

fn pin(p: &SketchPinDto) -> PinRef {
    PinRef {
        part: p.part.clone(),
        pin: p.pin.clone(),
    }
}

fn pin_dto(p: &PinRef) -> SketchPinDto {
    SketchPinDto {
        part: p.part.clone(),
        pin: p.pin.clone(),
    }
}

/// The serde name of an enum value (`"open_pin"`).
fn code<T: serde::Serialize>(v: &T) -> String {
    match serde_json::to_value(v) {
        Ok(serde_json::Value::String(s)) => s,
        _ => String::new(),
    }
}

fn to_draft(d: &SketchDraftDto) -> Result<SketchDraft, String> {
    let mut out = SketchDraft::default();
    (out.width, out.height) = (d.width, d.height);
    out.parts = d
        .parts
        .iter()
        .map(|p| {
            let mut q = DraftPart::new(p.name.trim(), p.kind.map(kind_to_io), rect(&p.area));
            q.first_pin = p.first_pin.map(|s| match s {
                SketchSide::Top => Side::Top,
                SketchSide::Right => Side::Right,
                SketchSide::Bottom => Side::Bottom,
                SketchSide::Left => Side::Left,
            });
            q.dots_reversed.clone_from(&p.dots_reversed);
            q.text.clone_from(&p.text);
            q.value = p.value;
            q.confidence = p.confidence;
            q.label.clone_from(&p.label);
            q
        })
        .collect();
    out.texts = d.texts.iter().map(rect).collect();
    out.crossings = d
        .crossings
        .iter()
        .map(|c| CrossingChoice {
            at: Point::new(c.at.x as f32, c.at.y as f32),
            connected: c.connected,
        })
        .collect();
    out.joins = d.joins.iter().map(|j| [pin(&j.a), pin(&j.b)]).collect();
    out.accepted.clone_from(&d.accepted);
    out.ground = d.ground.as_ref().map(pin);
    out.read_nets = d
        .read_nets
        .iter()
        .map(|n| n.pins.iter().map(pin).collect())
        .collect();
    // The limits of a draft.
    let text = serde_json::to_string(&out).map_err(|e| e.to_string())?;
    SketchDraft::from_json(&text).map_err(|e| e.to_string())
}

/// `d` with its boxes in px of the photo of `image`.
fn from_draft(d: &SketchDraft, image: &SketchImage) -> SketchDraftDto {
    let (w, h) = (image.image.width(), image.image.height());
    let kx = f64::from(w) / f64::from(d.width.max(1));
    let ky = f64::from(h) / f64::from(d.height.max(1));
    let area = |r: &Rect| {
        let r = rect_dto(r);
        SketchRectDto {
            x0: r.x0 * kx,
            y0: r.y0 * ky,
            x1: r.x1 * kx,
            y1: r.y1 * ky,
        }
    };
    SketchDraftDto {
        width: w,
        height: h,
        parts: d
            .parts
            .iter()
            .map(|p| SketchPartDto {
                name: p.name.clone(),
                kind: p.kind.map(kind_from_io),
                area: area(&p.area),
                first_pin: p.first_pin.map(|s| match s {
                    Side::Top => SketchSide::Top,
                    Side::Right => SketchSide::Right,
                    Side::Bottom => SketchSide::Bottom,
                    Side::Left => SketchSide::Left,
                }),
                dots_reversed: p.dots_reversed.clone(),
                text: p.text.clone(),
                value: p.value,
                confidence: p.confidence,
                label: p.label.clone(),
            })
            .collect(),
        texts: d.texts.iter().map(area).collect(),
        crossings: Vec::new(),
        joins: Vec::new(),
        accepted: Vec::new(),
        ground: None,
        read_nets: d
            .read_nets
            .iter()
            .map(|n| SketchReadNetDto {
                pins: n.iter().map(pin_dto).collect(),
            })
            .collect(),
    }
}

fn templates(
    schematic: &jouleon_io::schematic::Schematic,
    assumed: &dyn Fn(&str, SymbolParameter) -> bool,
) -> Vec<TemplateMatchDto> {
    let hints = |h: &[TemplateHint]| {
        h.iter()
            .map(|h| TemplateHintDto {
                code: code(&h.code),
                parts: h.parts.clone(),
            })
            .collect()
    };
    recognise_templates(schematic, assumed)
        .iter()
        .map(|m| TemplateMatchDto {
            topology: crate::convert::topology_of(m.topology),
            differences: hints(&m.differences),
            notes: hints(&m.notes),
            left_out: m.left_out.clone(),
            missing: m.missing.clone(),
            project: template_project(m, &schematic.title)
                .ok()
                .and_then(|p| crate::sim::from_document(&p.into()).ok()),
        })
        .collect()
}

/// Follows the wires for `draft` in the photo and lists nets, values and open questions. Async on
/// the Dart side (some 0.1 s). Errors: more parts or entries than a draft may have.
pub fn sketch_review(
    image: &SketchImage,
    draft: SketchDraftDto,
    title: String,
) -> Result<SketchReviewDto, String> {
    let draft = to_draft(&draft)?;
    let r = review(&draft, Some(&image.trace(&draft)));
    let schematic = r.to_schematic(title.trim());
    Ok(SketchReviewDto {
        parts: r
            .parts
            .iter()
            .map(|p| SketchPartViewDto {
                pins: p
                    .pins
                    .iter()
                    .map(|q| SketchPinViewDto {
                        name: q.name.clone(),
                        at: point(q.at),
                        net: q.net.and_then(|n| u32::try_from(n).ok()),
                    })
                    .collect(),
                value: p.value,
                unit: p.unit.clone(),
                value_source: p.value_source.map(|s| match s {
                    ValueSource::Read => SketchValueSource::Read,
                    ValueSource::Entered => SketchValueSource::Entered,
                    _ => SketchValueSource::Default,
                }),
            })
            .collect(),
        nets: r
            .nets
            .iter()
            .map(|n| SketchNetDto {
                name: n.name.clone(),
                pins: n.pins.iter().map(pin_dto).collect(),
                lines: n
                    .lines
                    .iter()
                    .map(|l| SketchLineDto {
                        points: l.iter().copied().map(point).collect(),
                    })
                    .collect(),
            })
            .collect(),
        issues: r
            .issues
            .iter()
            .map(|i| SketchIssueDto {
                key: i.key.clone(),
                code: code(&i.code),
                level: match i.level {
                    IssueLevel::Question => SketchIssueLevel::Question,
                    IssueLevel::Info => SketchIssueLevel::Info,
                    _ => SketchIssueLevel::Check,
                },
                message: i.message.clone(),
                part: i.part.clone(),
                at: i.at.map(point),
                join: i.join.as_ref().map(|[a, b]| SketchJoinDto {
                    a: pin_dto(a),
                    b: pin_dto(b),
                }),
                ground: i.ground.as_ref().map(pin_dto),
            })
            .collect(),
        templates: templates(&schematic, &|part, parameter| r.assumed(part, parameter)),
        schematic: crate::schematic::from_io(&schematic),
    })
}

/// The converter templates that `schematic` matches (jouleon/jouleon#410), for the schematic
/// editor; every parameter counts as chosen by the user. Rules on the nets, no AI.
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_templates(schematic: SchematicDto) -> Result<Vec<TemplateMatchDto>, String> {
    let s = crate::schematic::to_io(&schematic)?;
    Ok(templates(&s, &|_, _| false))
}

/// Finds the parts and the writing in the photo on this device (jouleon/jouleon#409); the photo
/// goes nowhere. Boxes, kinds and directions only: values are not read. Async on the Dart side
/// (one to two seconds on a desktop computer). No parts if nothing is found.
pub fn sketch_find_parts(image: &SketchImage) -> SketchDraftDto {
    from_draft(&find_parts(&image.image), image)
}

/// Shows the photo to `backend`; the draft comes back in px of the photo.
fn read(
    image: &SketchImage,
    backend: &mut dyn LlmBackend,
    control: &RunControl,
) -> Result<SketchDraftDto, String> {
    let picture = image.picture()?;
    let draft = read_sketch(backend, &picture, &mut || !control.is_cancelled())
        .map_err(|e| e.to_string())?;
    Ok(from_draft(&draft, image))
}

/// Reads parts, writing and connections with the cloud model of `config` (the user's API key). The
/// photo leaves the device: `config.cloud_consent` must be the user's consent. `control` cancels.
/// Errors: no consent, no key, network, no circuit in the photo.
pub fn sketch_read_cloud(
    image: &SketchImage,
    config: AssistantConfigDto,
    control: &RunControl,
) -> Result<SketchDraftDto, String> {
    let mut backend = crate::assistant::cloud_backend(&config)?;
    read(image, backend.as_mut(), control)
}

/// Like [`sketch_read_cloud`] through the user's Claude Code CLI (Claude subscription, desktop).
/// `generate` gets the prompt and the photo as PNG data and runs the CLI in Dart.
pub fn sketch_read_claude_code(
    image: &SketchImage,
    model: String,
    cloud_consent: bool,
    control: &RunControl,
    generate: impl Fn(PlatformPromptDto, Vec<u8>) -> DartFnFuture<PlatformReplyDto>
        + Send
        + Sync
        + 'static,
) -> Result<SketchDraftDto, String> {
    if !cloud_consent {
        return Err("the cloud assistant needs your consent (Settings → Assistant → Cloud)".into());
    }
    use jouleon_llm::prompted::{PromptRequest, PromptedBackend};
    let blind = |_: &PromptRequest| Err("the photo is missing".to_string());
    let mut backend =
        PromptedBackend::remote(format!("cloud: {model} (Claude Code)"), Box::new(blind))
            .with_pictures(Box::new(move |r: &PromptRequest, p: &Picture| {
                let prompt = PlatformPromptDto {
                    system: r.system.clone(),
                    prompt: r.prompt.clone(),
                    max_tokens: r.max_tokens,
                };
                let reply = crate::assistant::block_on(generate(prompt, p.data.clone()));
                match reply.error {
                    Some(e) => Err(e),
                    None => Ok(reply.text),
                }
            }));
    read(image, &mut backend, control)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A buck converter drawn with lines of 4 px on white, 1200 x 800 px, part boxes left empty.
    ///
    /// ```text
    ///   V1+ ---- M1 ---+--- L1 ---+----+
    ///                  D1         C1   R1
    ///   V1- -----------+----------+----+-- GND1
    /// ```
    fn drawing() -> (SketchImage, SketchDraftDto) {
        let (w, h) = (1200usize, 800usize);
        let mut px = vec![255u8; w * h * 4];
        let mut line = |x0: usize, y0: usize, x1: usize, y1: usize| {
            for y in y0..=y1 + 3 {
                for x in x0..=x1 + 3 {
                    px[(y * w + x) * 4..][..3].fill(20);
                }
            }
        };
        line(100, 200, 100, 350); // V1 plus, up
        line(100, 200, 300, 200); // to M1
        line(380, 200, 600, 200); // M1 to L1, over the switching node
        line(500, 200, 500, 350); // down to D1
        line(700, 200, 1100, 200); // L1 to R1, over the output
        line(850, 200, 850, 350); // down to C1
        line(1100, 200, 1100, 350); // down to R1
        line(100, 450, 100, 600);
        line(500, 450, 500, 600);
        line(850, 450, 850, 600);
        line(1100, 450, 1100, 600);
        line(100, 600, 1100, 600); // return
        line(300, 600, 300, 660); // to the ground symbol
        let image = SketchImage::new(w as u32, h as u32, px).unwrap();
        let part = |name: &str, kind, area: [f64; 4], first: Option<SketchSide>, text: &str| {
            SketchPartDto {
                name: name.into(),
                kind: Some(kind),
                area: SketchRectDto {
                    x0: area[0],
                    y0: area[1],
                    x1: area[2],
                    y1: area[3],
                },
                first_pin: first,
                dots_reversed: Vec::new(),
                text: (!text.is_empty()).then(|| text.to_string()),
                value: None,
                confidence: None,
                label: None,
            }
        };
        use SchematicSymbolKind as K;
        use SketchSide as S;
        let parts = vec![
            part(
                "V1",
                K::VoltageSource,
                [70., 350., 130., 450.],
                Some(S::Top),
                "48V",
            ),
            part("M1", K::Mosfet, [300., 170., 380., 230.], Some(S::Left), ""),
            part(
                "D1",
                K::Diode,
                [470., 350., 530., 450.],
                Some(S::Bottom),
                "",
            ),
            part("L1", K::Inductor, [600., 170., 700., 230.], None, "47uH"),
            part("C1", K::Capacitor, [820., 350., 880., 450.], None, "100uF"),
            part("R1", K::Resistor, [1070., 350., 1130., 450.], None, "2R4"),
            part("GND1", K::Ground, [270., 660., 330., 700.], None, ""),
        ];
        let draft = SketchDraftDto {
            width: w as u32,
            height: h as u32,
            parts,
            texts: Vec::new(),
            crossings: Vec::new(),
            joins: Vec::new(),
            accepted: Vec::new(),
            ground: None,
            read_nets: Vec::new(),
        };
        (image, draft)
    }

    #[test]
    fn a_drawn_buck_is_traced_recognised_and_becomes_a_project() {
        let (image, draft) = drawing();
        let r = sketch_review(&image, draft.clone(), "Buck".into()).unwrap();
        // By the drawing: input, switching node, output, return.
        let mut nets: Vec<usize> = r.nets.iter().map(|n| n.pins.len()).collect();
        nets.sort_unstable();
        assert_eq!(nets, [2, 3, 3, 5]);
        assert!(r.nets.iter().all(|n| !n.lines.is_empty()));
        assert_eq!(r.parts[0].value, Some(48.0));
        assert_eq!(r.parts[0].value_source, Some(SketchValueSource::Read));
        assert_eq!(r.parts[1].value_source, Some(SketchValueSource::Default));
        assert_eq!(r.schematic.title, "Buck");
        assert_eq!(r.schematic.symbols.len(), 7);
        let t = &r.templates[0];
        assert_eq!(t.topology, Topology::Buck);
        assert!(t.differences.is_empty());
        let p = t.project.as_ref().unwrap();
        assert_eq!(p.project.study.topology, Topology::Buck);
        assert_eq!(p.project.study.buck.as_ref().unwrap().v_in, 48.0);
        // The schematic alone is recognised, too.
        let again = schematic_templates(r.schematic).unwrap();
        assert_eq!(again[0].topology, Topology::Buck);
    }

    /// A loop with a box in every side. How well parts are found is measured in jouleon-io; here
    /// they only have to arrive in px of the photo.
    #[test]
    fn drawn_boxes_are_found_where_they_are() {
        let (w, h) = (1600usize, 1200usize);
        let mut px = vec![255u8; w * h * 4];
        let mut fill = |[x0, y0, x1, y1]: [usize; 4], grey: u8| {
            for y in y0..y1 {
                for x in x0..x1 {
                    px[(y * w + x) * 4..][..3].fill(grey);
                }
            }
        };
        fill([400, 300, 1206, 306], 20);
        fill([400, 900, 1206, 906], 20);
        fill([400, 300, 406, 906], 20);
        fill([1200, 300, 1206, 906], 20);
        let boxes = [
            [700, 273, 900, 333],
            [700, 873, 900, 933],
            [373, 500, 433, 700],
            [1173, 500, 1233, 700],
        ];
        for b in boxes {
            fill(b, 20);
            fill([b[0] + 6, b[1] + 6, b[2] - 6, b[3] - 6], 255);
        }
        let image = SketchImage::new(w as u32, h as u32, px).unwrap();
        let draft = sketch_find_parts(&image);
        assert_eq!((draft.width, draft.height), (1600, 1200));
        let found = |b: [usize; 4]| {
            let c = ((b[0] + b[2]) as f64 / 2.0, (b[1] + b[3]) as f64 / 2.0);
            draft.parts.iter().any(|p| {
                let a = &p.area;
                let near = ((a.x0 + a.x1) / 2.0 - c.0).hypot((a.y0 + a.y1) / 2.0 - c.1) < 40.0;
                near && p.confidence.is_some()
            })
        };
        assert!(boxes.into_iter().any(found), "{:?}", draft.parts);
        let inside = |a: &SketchRectDto| a.x0 >= 0. && a.y0 >= 0. && a.x1 <= 1600. && a.y1 <= 1200.;
        assert!(draft.parts.iter().all(|p| inside(&p.area)));
        sketch_review(&image, draft, String::new()).unwrap();
    }

    #[test]
    fn only_what_the_wires_depend_on_is_traced_again() {
        let (image, mut draft) = drawing();
        let key = |i: &SketchImage| i.traced.lock().unwrap().as_ref().unwrap().0.clone();
        sketch_review(&image, draft.clone(), String::new()).unwrap();
        let first = key(&image);
        draft.parts[5].value = Some(3.0);
        draft.parts[5].name = "Rload".into();
        let r = sketch_review(&image, draft.clone(), String::new()).unwrap();
        assert_eq!(key(&image), first);
        assert_eq!(r.parts[5].value_source, Some(SketchValueSource::Entered));
        draft.parts[5].area.x1 += 5.0;
        sketch_review(&image, draft, String::new()).unwrap();
        assert_ne!(key(&image), first);
    }

    #[test]
    fn a_reading_comes_back_in_px_of_the_photo() {
        // The photo is larger than the picture that is sent.
        let image = SketchImage::new(3136, 1568, vec![255; 3136 * 1568 * 4]).unwrap();
        let picture = image.picture().unwrap();
        assert_eq!((picture.width, picture.height), (1568, 784));
        assert!(picture.data.starts_with(b"\x89PNG"));
        let reply = r#"{"tool": "propose_schematic", "arguments": {
            "image_width": 1568, "image_height": 784, "nets": [["R1.a", "GND1.gnd"]],
            "parts": [ { "name": "R1", "kind": "resistor", "box": [100, 200, 150, 300], "text": "10" },
                       { "name": "GND1", "kind": "ground", "box": [100, 400, 150, 440] } ] } }"#;
        let seen = std::sync::Arc::new(Mutex::new(0));
        let size = seen.clone();
        let ask = move |p: PlatformPromptDto, png: Vec<u8>| -> DartFnFuture<PlatformReplyDto> {
            assert!(p.system.contains("propose_schematic"));
            *size.lock().unwrap() = png.len();
            Box::pin(async move {
                PlatformReplyDto {
                    text: reply.into(),
                    error: None,
                }
            })
        };
        let control = RunControl::new();
        let d = sketch_read_claude_code(&image, "m".into(), true, &control, ask.clone()).unwrap();
        assert_eq!(*seen.lock().unwrap(), picture.data.len());
        assert_eq!((d.width, d.height), (3136, 1568));
        assert_eq!(d.parts[0].area.x1, 300.0);
        assert_eq!(d.parts[0].area.y0, 400.0);
        assert_eq!(d.read_nets.len(), 1);

        assert!(sketch_read_claude_code(&image, "m".into(), false, &control, ask.clone()).is_err());
        control.cancel();
        let e = sketch_read_claude_code(&image, "m".into(), true, &control, ask).unwrap_err();
        assert_eq!(e, "cancelled");
    }
}
