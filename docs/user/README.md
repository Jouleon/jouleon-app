# Jouleon user guide

Jouleon calculates the losses and temperatures of power electronic converters: conduction,
switching and reverse-recovery losses of every semiconductor, inductor core and winding losses,
junction and heat-sink temperatures, and 2D field solutions for conductors and lines. Everything
runs on your computer; nothing needs an account or a network connection.

This guide covers the desktop application for Windows and Linux; the Android app is the same
in a phone layout. The app is available in **German and English** (see "Language" at the end of
[section 2](#2-first-project)). This guide names controls by their English label in quotes.

Contents:

1. [Install](#1-install)
2. [First project](#2-first-project)
3. [Topologies and converter templates](#3-topologies)
4. [Thermal model](#4-thermal-model)
5. [Simulation modes and waveforms](#5-simulation-modes-and-waveforms)
6. [Results, warnings and parameter sweep](#6-results-warnings-and-parameter-sweep)
7. [Inductor](#7-inductor)
8. [Field page (2D)](#8-field-page-2d)
9. [Reports](#9-reports)
10. [Datasheet import and your own part library](#10-datasheet-import-and-your-own-part-library)
11. [Assistant and models](#11-assistant-and-models)
12. [MCP server for AI agents](#12-mcp-server-for-ai-agents)
13. [Files and folders](#13-files-and-folders)
14. [Troubleshooting](#14-troubleshooting)
15. [Schematic editor](#15-schematic-editor)
16. [Magnetics designer](#16-magnetics-designer)
17. [Load profiles (mode 4)](#17-load-profiles-mode-4)
18. [Optimizer](#18-optimizer)
19. [Sync and versions with Git](#19-sync-and-versions-with-git)
20. [Conversation, side tabs and commands](#20-conversation-side-tabs-and-commands)

The same topics are summarised in the app: **F1** (or "Help" at the bottom of the sidebar) opens
the help of the current page as a tab, with a link to the matching section of this guide.

---

## 1. Install

Download the files from the [GitHub release](https://github.com/jouleon/jouleon/releases) of the
version you want, and download `SHA256SUMS` from the same release to check them.

### Check the download

Every release has a file `SHA256SUMS` with the SHA-256 checksum of each package. Download only
from the GitHub release page, then compare the checksum before you install:

- **Windows** (PowerShell, in the download folder):

  ```powershell
  Get-FileHash .\jouleon-<version>-windows-x64.msi -Algorithm SHA256
  Select-String -Path .\SHA256SUMS -Pattern "windows-x64.msi"
  ```

  The two hexadecimal values must be the same (upper/lower case does not matter).
- **Linux** (in the download folder):

  ```bash
  sha256sum -c --ignore-missing SHA256SUMS
  ```

  Every file you downloaded must show `OK`.

If a checksum differs, delete the file and download it again; do not run it.

### Windows (10 and 11, x86-64)

**Installer (recommended):** `jouleon-<version>-windows-x64.msi`

1. Double-click the MSI. Jouleon is **not code-signed**, so Windows SmartScreen first shows
   "Windows protected your PC". Click
   **More info**, check that the file name is the one you downloaded
   and that the publisher reads "Unknown publisher", then click **Run anyway**. Windows asks this once per downloaded file. If your organisation's policy blocks
   unsigned programs, the button is missing; ask your IT department or use the zip.
2. The setup shows a welcome page, the licence (GNU AGPL v3) and the **install
   folder**. The default is `%LOCALAPPDATA%\Programs\Jouleon` (inside your user profile).
3. Keep the default or choose another folder you can write to. The installer installs **for your
   user only and never asks for administrator rights**; a folder such as `C:\Program Files`
   therefore fails. A later update installs into the folder you chose the first time.
4. Start *Jouleon* from the Start menu.

Silent install (for scripts): `msiexec /i jouleon-<version>-windows-x64.msi /qn`, optionally with
`INSTALLFOLDER="D:\Tools\Jouleon"`.

**Uninstall:** Settings → Apps → Installed apps → *Jouleon* → Uninstall (or "Apps & features" on
Windows 10). This removes the program folder, the Start-menu entry and the installer's registry
key. Your projects, settings, downloaded models and own part library stay (see
[Files and folders](#13-files-and-folders)); delete those folders by hand to remove everything.

**Portable zip:** `jouleon-<version>-windows-x64.zip`. Unpack it anywhere and start
`Jouleon.exe`. Nothing is registered; delete the folder to remove it. Before unpacking you can
remove the download mark (file *Properties* → tick *Unblock* → OK); otherwise SmartScreen asks as
described above when you first start `Jouleon.exe`.

**Why unsigned?** Code-signing certificates cost money every year, and Jouleon is a free
project. Signed packages (or a version in the Microsoft Store) may follow later. Until then,
the checksum in `SHA256SUMS` is the way to make sure the file is the one built by the release
workflow on GitHub.

### Linux (x86-64)

Jouleon needs GTK 3 (installed on every common desktop distribution).

**AppImage (recommended):** `jouleon-<version>-linux-x64.AppImage`

```bash
chmod +x jouleon-<version>-linux-x64.AppImage
./jouleon-<version>-linux-x64.AppImage
```

The AppImage needs FUSE 2 (`libfuse2`, on Ubuntu 24.04 and newer `libfuse2t64`). Without it,
start it with `--appimage-extract-and-run`. To get a menu entry with the Jouleon icon, use an
AppImage integration tool such as AppImageLauncher or Gear Lever; the AppImage carries the
desktop entry and the icons in all sizes, and the running window is matched to that entry.

**Tarball:** `jouleon-<version>-linux-x64.tar.gz`. Unpack it and start `./Jouleon` inside the
folder `jouleon-<version>/`. The tarball has no menu entry.

### Android (9 and newer)

Jouleon for Android comes from **Google Play** (closed test first, public listing after it) or as
`jouleon-<version>-android.apk` from the GitHub release. To install the APK, allow your browser
or file manager to *install unknown apps* when Android asks, then open the file. Play and APK
installs are signed with the same key only if both come from the release workflow; switching
between them may need an uninstall first (the app data is removed with it, so save your
projects outside the app before).

Since 3.17.6, on a phone or a narrow tablet the **tabs** with the pages fill the screen, and the **conversation** opens from a round
button that floats above every tab. Drag the button to where it is not in the way: it moves to the
nearer side and stays there, also after a restart. A dot on it says that the assistant asks whether
to apply a change. A tap opens a card over the tab. It starts with
the conversation and its input line; "Help" shows the help of the tab behind it, and "Articles" explains how Jouleon
calculates. The cross, a tap next to the card or Android's "back" closes it. From the tabs, "back"
leaves the app and asks first if the project has unsaved changes. Leaving the app this way ends a
running calculation; the home button keeps it running. "+" opens a page. The menu button
in the conversation opens the sidebar with "New…", "Open…", the recent projects, the conversations,
help and settings. Until a project is open, the conversation with the start page fills the screen.
Tablets with enough width show conversation and tabs side by side like the desktop, see
[section 20](#20-conversation-side-tabs-and-commands). The MCP server and choosing your own model
file are desktop features.

- **Files:** "Open" and "Save as" use the Android file dialog, so projects can be in
  *Downloads*, on an SD card or in a cloud drive app. Jouleon keeps access to files you opened
  or saved, so they stay in the recent list.
- **Long calculations:** when you switch to another app during a transient run or a field
  sweep, Jouleon shows a notification "Jouleon is calculating" and keeps calculating, also with the
  screen off, until the run ends or you cancel it (since 2.8.0; before, Android stopped it
  after about three minutes).
- **Limits on phones:** the 2D field transient follows the memory and processor cores of the
  device (at least 2 000 time steps and 20 000 triangles, at most the desktop values). Below
  the inputs the app shows the step count and an estimated duration, measured from the last
  run on the device; a run over the limit is blocked with a hint. The optimizer's grid is
  limited to 125 points per core (500 to 2 000 points); runs can be cancelled.
- **Assistant:** on Android, "Local model" uses **Gemini Nano** of the operating system (Android
  AICore, for example on Pixel 9/10 and Galaxy S25/S26) by default: choose the model (stable,
  or Gemini Nano 4 Fast/Full with the AICore Developer Preview), tap *Check availability*
  and, if needed, *Download model* (the system downloads it). Nothing leaves the phone. On phones
  without AICore choose *GGUF model*: Jouleon downloads a model from Hugging Face and runs it
  on the CPU with llama.cpp (use the 1.5B model, about 1.1 GB download and 2 to 3 GB of free
  memory). Gemini Nano only answers while Jouleon is in the foreground. It reads
  little text at once, so it gets a short list of tools: it operates the app and answers about
  the open project and simple loss questions. The cloud assistant works as on desktop.

### Web demo (no installation)

The **web demo** runs Jouleon in the browser: conversation with typed commands
([section 20](#commands)), the tabs "Project", "Results", "Schematic", "Plot", "Switching edge", "EMC", "Report" and "Help",
the loss balance (mode 1 and the other simulation modes of the templates), parameter sweep, own
circuits in the schematic editor, opening and saving `.jouleon` files and the PDF report. To see a
schematic with its curves, open the example "Controlled buck 48 V → 12 V with a load step"
and then the tab "Plot". The demo uses the **same calculation core** as the desktop app,
compiled to WebAssembly, and everything is calculated in your browser: it sends your data nowhere
and loads nothing from other sites unless you load the language model (below). Open a project with
"Open…" in the sidebar; "Save", the PDF report and the exports of schematic and plot become
downloads. Nothing but the language model is kept between visits; the browser asks before you leave the
page with unsaved changes.

**Free questions** ("Create a buck converter from 36 V to 5 V with 10 A") need a language model
that runs in your browser. Press **"Load model"** below the input line, or send your question and
press **"Load and ask"**. The model is downloaded once (1.4 GB) and stays in the browser; the next
visit only prepares it. It needs a browser with WebGPU and about 2 GB of
graphics memory; on phones the demo offers it only if the browser reports 8 GB of memory. Where it
cannot run, the demo says why, and typed commands still work. The bin button in the sidebar deletes
the model. It is a small model: it operates the app and answers simple questions about losses. It
never calculates; as in the desktop app, every number comes from the calculation core.

The demo lives on the project's GitHub Pages site (address in the release notes) and works in
current desktop versions of Chrome, Edge and Firefox. On the first visit the page reloads once or
twice (it installs a small service worker that enables the multi-threaded WebAssembly core). The
2D field page, the magnetics designer, load profiles and the optimizer are only in the desktop
and Android app, and so are the cloud assistant and other local models; the MCP server is only in
the desktop app. Each release also has
`jouleon-<version>-web.zip`, the same site for your own web server (see
[docs/web-demo.md](../web-demo.md)).

### Hardware

Any 64-bit x86 computer that runs the desktop works for the calculations. The optional local
assistant model needs a CPU with AVX2 (Intel from 2013, AMD from 2015) and 4 to 10 GiB of free
memory, depending on the model (see [Assistant and models](#11-assistant-and-models)).

Android needs version 9 or newer (arm64, 32-bit ARM or x86-64). macOS and iOS will follow
once the desktop application is finished (version 4.0, not yet scheduled).

---

## 2. First project

When Jouleon starts, the conversation shows the start page ("Welcome to Jouleon") with example
projects and the steps of a project. As soon as a project is open, its inputs and results are tabs
next to the conversation (on a phone: behind it); how tabs and conversation work is in
[section 20](#20-conversation-side-tabs-and-commands).

| Example | What it shows |
|---------|---------------|
| "Buck 48 V → 12 V with storage inductor" | 20 A, 200 kHz, two Si MOSFETs each with its own cooling, ferrite inductor with foil winding (core and winding losses) |
| "SiC half bridge 800 V → 400 V" | 20 A, 50 kHz, two SiC MOSFETs |
| "B6 inverter on a common heat sink" | 600 V, 100 A peak, 16 kHz, six IGBTs and six diodes on one heat sink |
| "Boost converter 12 V → 48 V" | 5 A, 200 kHz, MOSFET switch and synchronous rectifier |
| "Dual active bridge 800 V → 400 V" | 100 kHz, phase shift 30°, SiC primary, GaN secondary |
| "Isolated full-bridge converter 800 V → 400 V" | 25 A (10 kW), 100 kHz, SiC MOSFETs G3R40MT12K (primary) and G3F25MT06K (synchronous rectifier), transformer with leakage inductance |
| "Flyback converter 48 V → 12 V" | 2 A, 100 kHz, RCD clamp with its own row in the loss table |
| "Push-pull converter 24 V → 12 V" | 10 A, 100 kHz, centre-tapped primary and secondary |
| "CLLC converter 400 V ↔ 380 V" | symmetric bidirectional resonant converter, 140 kHz, forward; the direction can be switched |
| "Bidirectional CLL converter 450 V ↔ 36 V" | resonant converter for battery charging, 102 kHz, n = 12.5; the direction can be switched |

Further examples (own part in the project, drive cycle, optimizer, inductor design, mains rectifier) are on the
start page too. The files are in `examples/projects/` of the repository [jouleon/jouleon](https://github.com/jouleon/jouleon) (one project per
template, [README](https://github.com/jouleon/jouleon/blob/main/examples/projects/README.md)).

An example opens the tab it belongs to: the drive cycle "Load profile", the optimizer example
"Optimizer", the inductor design "Magnetics", all others "Project" or their results. Examples in
analytic mode are calculated right away, so the loss balance is visible at once; examples in
the switching or steady-state mode wait for "Calculate".

**More pages.** "+" above the tabs (Ctrl+T) lists every page: schematic, plot, 2D field, magnetics,
load profile, optimizer, measurement chain, report, versions and so on. Nothing has to be switched
on first.

Open an example ("Open an example") to see a complete project, or create your
own:

1. **Topology:** "New…" (Ctrl+N, or `/new buck` in the input line) and choose a template. The dialog groups
   them: "Non-isolated", "Isolated", "Resonant" and
   "Inverter"; every template is a tile with its schematic and one sentence on what it is
   for (see [section 3](#3-topologies)). "Cancel" or Esc closes the dialog.
2. **"Operating point":** enter voltages, currents and the switching frequency.
3. **"Parts":** choose a library part for every position.
4. **"Thermal":** thermal resistances per part or a shared heat sink.
5. **Calculate:** "Calculate" (Ctrl+Enter). The tab "Results" opens with the loss
   balance, junction temperatures and the parameter sweep, and the conversation gets a card with
   the main numbers.
6. **Report:** "Export report as PDF…" above the loss balance.

**Entering numbers.** Every field takes SI units (V, A, Hz, Ω, H, F, K/W, m) with SI prefixes:
`200k`, `4.7µ` or `4.7u`, `10m`, `1.5M`, `100n`. Temperatures are in °C. Hover over a field to see
its meaning, unit and valid range. Invalid input turns the field red, the problem is listed at
the top of the form, and "Calculate" stays disabled until it is fixed. This includes values
outside the valid range (for example a negative V_in or 0 turns): the field names the range
right away, not only after "Calculate". Checks that relate two fields (for example V_out below
V_in) still come from the calculation core after "Calculate".

**Lengths in mm (since 2.17.0).** Length fields on the field, magnetics and load-profile
pages (radius, gap, thickness, coordinates, bond-wire diameter) show and take millimetres
without a prefix (`0.5` is 0.5 mm, the field shows the unit "mm"). The files and the
calculation still use metres.

**Undo (since 2.17.0).** Ctrl+Z undoes the last change in the project form, Ctrl+Shift+Z or
Ctrl+Y redoes it; the menu button above the conversation has the same entries. Typing in one field, without other
changes in between, counts as one step. Opening or creating a project clears the history.

**Help.** F1 opens the help page of the shown tab; "Help" at the bottom of the sidebar does the same. Every help page starts with "First steps" (a few numbered steps for that
page) and ends with a link to the matching section of this guide, which opens in the browser
(if no browser can be opened, the address is copied to the clipboard).

**How was this calculated?** (since 3.17.5) The book symbols next to the results explain the calculation that was made.
With the mouse over a symbol you see a short description; a click (a tap on a touch screen) opens the whole
article with the formulas, the assumptions and limits, and the sources. Below the total losses (for an own circuit at the top of its results), "How it was calculated"
lists the steps that led to them. All articles, also about the solution methods, are in the help under
"How Jouleon calculates". They are part of the application and need no network.

**Empty pages.** A page without content says what it is for and offers the next step: the
optimizer and the load profile offer to open their example, the magnetics page offers a new
buck project or the inductor example, and the empty schematic canvas shows how to place a part
(click a part in the palette, click into the canvas, W draws a wire).

**Saving.** Ctrl+S saves, Ctrl+Shift+S saves under a new name, Ctrl+O opens. Projects are
`.jouleon` files (JSON). The sidebar lists the projects opened last. When you
close a changed project, Jouleon asks whether to save it. Files from older Jouleon versions are
converted when opened; a file from a newer version is refused with a message to update Jouleon.

Parts named `example-*` are **generic example parts**, not real products. Their values are
plausible but do not come from a datasheet. Use them to learn the program, and use real parts for
design decisions: from your own library (see
[section 10](#10-datasheet-import-and-your-own-part-library)) or the built-in SiC MOSFETs
**G3R40MT12K** (1200 V) and **G3F25MT06K** (650 V) of Navitas GeneSiC. Their values come from the
datasheets. The switching energies hold for the gate resistor, the gate voltages and the 25 °C that
the description names.

**Colour theme.** (since 3.17.6) "Settings" → "Colour theme" offers "System", "Light", "Dark" and "Future".
"Future" is the default: the colours of the Android app Jouleon Simple Schematic (navy, gold and
ivory), also for the curves of the plots. With "System" Jouleon is light or dark as the operating
system is set. The choice applies immediately and is remembered. The PDF report always has its own
colours on white; a plot saved as an image has the background of the chosen theme, so choose
"Light" for a picture in a white document. In the web demo the palette button offers the same
choice for the visit.

**Language.** "Settings" → "Language" offers "System", "Deutsch" and
"English". The choice applies immediately and is remembered in the settings. With "System"
Jouleon follows the language of the operating system; if that is neither German nor English, it
shows English. The setting changes the texts of the app, the PDF report and the assistant's
language, the messages of the calculation engine (German translation in German, the engine's
English text in English) and the number format (decimal comma in German, decimal point in
English; in the input fields a decimal point is accepted in both languages, a comma only in
German). Typed commands take a decimal comma in both languages (`f_sw 0,3M`) and refuse only what
can be read in two ways, such as `1,500`. SI prefixes are the same in both.
**Project files do not depend on the language:** a project saved
in one language opens unchanged in the other. Names you typed (project name, part names) stay as
typed, and a text that was stored in a result (for example a validity note) keeps the language
it was created in until you calculate again.

---

## 3. Topologies

Ten templates are available. The form of every template is built from the same description
(the template registry of the calculation engine): one field per operating-point value with its
unit, a tooltip with the valid range, one part picker per switch position. Every template has
all three simulation modes (section 5) and a stored **schematic** (below).

| Group | Template |
|-------|----------|
| Non-isolated | "Buck (synchronous)" |
| | "Half bridge (DC-DC)" |
| | "Boost converter" |
| Isolated | "Dual active bridge (DAB)" |
| | "Full bridge (phase shift, isolated)" |
| | "Flyback converter" |
| | "Push-pull converter" |
| Resonant | "CLLC (resonant, bidirectional)" |
| | "Bidirectional CLL (resonant)" |
| Inverter | "B6 inverter" |

**Turns ratio.** In every isolated template **n = N_p/N_s**: primary turns over secondary turns.
n = 4 therefore steps 400 V down to about 100 V (before duty cycle). Inductances of the
transformer (leakage L_lk, series L_s, magnetizing L_m, L_p) are given **referred to the
primary**, except the secondary resonant elements L_r2 and C_r2 of the CLLC, which are given on
the secondary side. In the push-pull converter n is the ratio of one primary half winding to one
secondary half winding.

**Stored schematic.** The page "Schematic" shows the circuit of a template project
read-only, generated from its operating point and parts; it is stored in the project file and
updated when you change values or parts. "Continue editing as own circuit" turns the project into an own-circuit project that you can edit and
simulate as drawn ([section 15](#15-schematic-editor)); "Open free schematic editor" opens
the free editor. The drawing is for orientation and editing: the template is always calculated
from its operating point, not from the drawing.

### Synchronous buck ("Buck (synchronous)")

Inputs: V_in, V_out, I_out, f_sw, and either the inductor ripple **ΔI_L (peak to peak)** or the
inductance **L** ("Specify ΔI_L" / "Specify L"). With L given, Jouleon calculates ΔI_L and
shows it under the field. Two switch positions: high side and low side.

If half the ripple is larger than I_out, the converter runs in discontinuous conduction mode
(DCM). The analytical mode assumes forced continuous conduction and says so in a warning; use the
switching-cycle or steady-state mode (section 5) for the real DCM behaviour.

Buck, half bridge, boost, full bridge and push-pull can have an **inductor** model with core and
winding losses (section 7).

### Half-bridge DC-DC ("Half bridge (DC-DC)")

Inputs: V_dc, V_out, the average inductor current I_L,avg (negative: boost mode), ΔI_L (peak to
peak) and f_sw. Two switch positions.

### Boost converter

Inputs: V_in, V_out (> V_in), I_out, the inductor ripple ΔI_L (peak to peak, from which the
inductance follows in CCM) and f_sw. Two positions: the high-side rectifier and the low-side
switch. The rectifier is a **synchronous MOSFET** (forced continuous conduction) or a **boost
diode**; with a diode the converter runs in DCM when the inductor current reaches zero, which the
analytical mode calculates (zero-current turn-on, no diode recovery loss in DCM).

### Dual active bridge (DAB)

Two MOSFET full bridges connected by a series inductance and a transformer, single phase shift
(SPS). Inputs: V_1, V_2, n, the series inductance L_s (referred to the primary), the phase shift
φ in rad (−π/2 … π/2; **φ > 0 transfers power from the primary to the secondary side**, φ < 0
back) and f_sw. The power is P = n·V_1·V_2·φ·(π − |φ|)/(2π²·f_sw·L_s). Positions: the four
primary and the four secondary switches (leg A upper, leg A lower, leg B upper, leg B lower).
The results show whether each bridge switches at zero voltage; at a voltage mismatch (n·V_2 ≠ V_1)
and a small phase shift one bridge loses it. Other modulation schemes (triple phase shift) are
not available.

### Isolated phase-shifted full bridge ("Full bridge (phase shift, isolated)")

Primary full bridge, transformer with leakage inductance, rectifier (diodes or synchronous
MOSFETs), output inductor. Inputs: V_in, V_out, I_out, n, the leakage inductance L_lk (referred
to the primary), the output-inductor ripple ΔI_L and f_sw. n·V_out must be below V_in, and the
output inductor must stay in CCM (I_out ≥ ΔI_L/2). Jouleon finds the primary duty that delivers
V_out, including the **duty-cycle loss** caused by L_lk, and the zero-voltage conditions of the
leading and lagging leg. Positions: four primary switches and four rectifier devices.

### Flyback converter

Coupled inductor with RCD clamp. Inputs: V_in, V_out, I_out, n, the magnetizing inductance L_m
and the leakage inductance L_lk (both referred to the primary), the clamp voltage V_cl (> n·V_out)
and f_sw. **CCM and DCM** follow from L_m. The leakage energy (and the magnetizing energy that
the reset diverts into the clamp) is dissipated in the clamp resistor; the loss balance shows it
as its own row. With L_lk = 0 there is no clamp loss. Optional: the output capacitance C_oss of the
switch, whose energy is lost at every turn-on. In CCM the switch has a turn-on loss, lowered by the
leakage (an estimate), and a rectifier diode a recovery loss. Positions: the primary switch and the
output rectifier (diode or synchronous MOSFET).

### Push-pull converter

Centre-tapped primary with two switches, centre-tapped secondary with two rectifiers and an
output inductor. Inputs: V_in, V_out, I_out, n, ΔI_L of the output inductor and f_sw (of each
switch; the inductor sees 2·f_sw). V_out must be below V_in/n (duty below ½) and the output
inductor must stay in CCM. Optional: the leakage inductance L_lk; without it Jouleon assumes a small
value. It lowers the turn-on loss of the switches (an estimate), and its energy goes to the drain
clamps, which have their own row. Positions: switches a and b, rectifiers a
and b.

### CLLC and bidirectional CLL (resonant)

Two full bridges and a resonant tank, both DC sides fixed, power set by the switching frequency
(frequency control).

- **CLLC:** symmetric tank with L_r1, C_r1 on the primary side, L_r2, C_r2 on the secondary
  side (not referred) and the magnetizing inductance L_m. Inputs also V_1, V_2, n, f_sw.
- **Bidirectional CLL:** series C_s–L_s with the parallel inductance L_p as magnetizing
  inductance, after Hillers, Christen, Biela, "Design of a Highly Efficient Bidirectional
  Isolated LLC Resonant Converter", EPE-PEMC 2012 (DOI 10.1109/EPEPEMC.2012.6397282; the paper
  calls it a bidirectional LLC converter). Inputs: V_dc (V_1), V_bat (V_2), n, C_s, L_s, L_p, f_sw.
- **"Power direction":** forward (V_1 → V_2) or reverse (the secondary bridge
  drives). For the example "CLLC converter 400 V ↔ 380 V" the tank is symmetric.
- Positions: four primary and four secondary switches; the receiving bridge rectifies
  synchronously through its MOSFET channels. The schematic draws both bridges as MOSFETs; the
  receiving bridge is marked "(SR)" (synchronous rectifier: the channel conducts as an ideal
  diode with R_DS(on), without a gate signal). The same switch ("Synchronous rectifier (no gate)") is
  available for every MOSFET in your own circuits.

**Limits of the resonant templates.** Since v3.17.1 the analytical mode of these two templates calculates
the **exact steady state** of the switched tank with the on-resistances of the switches. Before, it
used the first-harmonic approximation (FHA), whose losses are far off away from the resonance. An operating point
that the tank cannot reach is reported as an error. "Steady state" and "Switching cycle" simulate
the circuit. Those modes contain a small numerical snubber across the
receiving bridge (see the [release notes](https://github.com/jouleon/jouleon/blob/main/docs/releases/v2.3.0.md#known-limitations)); the
power can be a few percent above the snubber-free value (about 7 % for the tank of the example
CLLC at 162 kHz, above its 150 kHz resonance, a sensitive point; smaller below resonance).

### B6 "B6 inverter"

Inputs: V_dc, the phase current amplitude Î, the modulation index m, the power factor cos φ and
f_sw. Twelve positions: six switches (IGBTs or MOSFETs) and six antiparallel diodes.
"B6 from one IGBT + one diode …" sets all twelve positions at once from one IGBT and one diode;
each position can still be changed afterwards.

---

## 4. Thermal model

Under "Thermal" choose how the parts are cooled:

- **"Per part":** every part has its own thermal resistance case → ambient,
  R_th,ca in K/W.
- **"Common heat sink":** every part has a resistance case → heat sink,
  R_th,cs, and the heat sink has one resistance to ambient, R_th,sa. All losses heat the sink.

T_amb is the ambient temperature in °C. The junction-to-case path uses the part's thermal
impedance Z_th,jc from the library ("Junction-to-case Z_th: from the library"); a project file
can also carry its own Foster or Cauer network for a part, which the form then shows as
"Junction-to-case Z_th: own … network".

The loss models depend on temperature (for example R_DS(on) rises with T_j). Jouleon therefore
iterates losses and temperatures until they agree, and reports the junction temperature T_j of
every part and, for a shared heat sink, the sink temperature T_sink.

---

## 5. Simulation modes and waveforms

Under "Simulation" choose how the operating point is calculated:

| Mode | Label | What it does | Speed |
|------|-------|--------------|-------|
| Analytical | "Analytic" | Closed-form loss equations from the datasheet curves (mode 1); for CLLC and bidirectional CLL the exact steady state of the tank | instant |
| Switching cycle | "Switching cycle" | Simulates the circuit in the time domain, period by period, until it has settled (mode 2) | seconds |
| Steady state | "Steady state" | Finds the periodic steady state directly with a shooting method, including the thermal coupling (mode 3) | seconds |

The two circuit modes need the output capacitor **C_out** (buck, half bridge, boost and flyback;
for the full bridge and the push-pull it is optional, empty = a value derived from the operating
point) or the fundamental output frequency **f_out** (B6; f_sw must be an integer multiple of
f_out). DAB, CLLC and bidirectional CLL simulate between two fixed DC voltages and need neither.
In the circuit modes every part needs its own cooling path ("Per part"); a shared
heat sink is calculated in the analytical mode only.

**Output capacitor.** Buck, half bridge, boost, full bridge, flyback and push-pull take the
capacitance C_out in every mode, and optionally its series resistance **ESR**. The results then show
the RMS current of the capacitor, its loss ESR·I_rms² (part of the total loss and the efficiency)
and the output voltage ripple including the voltage across the ESR. The ESR is one value for all
frequencies and temperatures; read it from the datasheet at the ripple frequency. The capacitor
loss is not part of a load profile.

The "Advanced solver options" set the relative tolerance, the steady-state
tolerance, the maximum time step h_max (empty = 1/(100·f_sw)), the simulated time t_stop and the
maximum number of periods; leave them empty for the defaults.

While a circuit mode runs, the results pane shows its progress (simulated time, period, Newton
iteration). "Cancel" stops the calculation. When it has finished, the pane shows:

- the loss balance with an extra column comparing every part with the analytical result,
- **waveforms of one period** ("Waveforms (one period)"), for example the inductor current
  I(L), with zoom and pan,
- the solver statistics (period T, Newton / period / thermal iterations, energy residual),
  below the losses in the collapsed section "Calculation details" (since 2.17.0).

**What the controller sees (measurement chain).** In the app the page "Measurement chain"
(since 2.14.1; open it with "+" next to the tabs) runs a generated test signal (DC,
fundamental and ripple tone) through the same sensor and converter and plots the samples and
the frequency response. Through the assistant and MCP the tool
`measurement_chain` passes a computed signal, for example the inductor current of
`transient_simulate` (times `t` and values `x`; variable steps are resampled), through a
sensor and a converter:

- sensor: sensitivity S in V per input unit (V/A), offset in V, one pole f_bw, output noise in
  V rms, a linear input range and output rails (both clamp);
- converter: data rate f_data, sinc filter of order N (0 = sample and hold, 3 = the sinc³ of a
  delta-sigma converter) with decimation, input range v_min … v_max, bits, noise in V rms.

It returns the converter samples (codes, volts, and the estimate referred back to the input,
e.g. in A), the LSB in V and in input units, the quantisation noise LSB/√12, the noise after
the filter, the group delay N·T/2 and, for given frequencies, the chain gain and phase and the
frequency at which a tone appears after the decimation (a 20.1 kHz ripple sampled at 25.6 kHz
shows up at 5.5 kHz). Noise is drawn from a seeded generator (`seed`; without it no noise).
With sensor noise the input step must be at most 1/(8π·f_bw) (a quarter of the pole's time
constant; a variable-step signal is resampled to that), otherwise the noise after the filter
comes out too high and the tool reports an error.
The sinc filter is modelled in continuous time on the input grid: a tone at f loses
N·(2πf·h)²/12 of its amplitude, so the input step h has to be small against 1/(2πf); folding at
the modulator rate of a real delta-sigma converter is not modelled. All values are generic
parameters; there are no part presets.

---

## 6. Results, warnings and parameter sweep

After "Calculate" the tab "Results" shows:

- **Total losses** ("Total losses"), **efficiency** ("Efficiency") and, with a shared heat
  sink, **T_sink**.
- A stacked bar chart and a table per part: "Conduction", "Switching",
  "Recovery", "Total", junction temperature T_j and share of the
  total ("Share"). Each loss column uses one SI prefix, chosen from its largest value
  (`0.4998 W` above `7.526 W` instead of `499.8 mW`), so the values line up.
  "Recovery" says where the reverse recovery of a MOSFET with a hard turn-on is counted. "included in
  switching": its turn-on energy was measured with a body diode and contains the recovery. "none": the
  freewheeling device stores no charge (SiC Schottky diode, GaN). "missing": the turn-on energy was
  measured without a recovery, but the converter has one. "not known": the data of the parts do not say. A rectifier diode with a recovery energy shows
  the heat in the diode as a value of its own. [Section 10](#10-datasheet-import-and-your-own-part-library) tells how a part gets both
  turn-on energies.
- The inductor losses (section 7).
- The output capacitor: RMS current, ESR loss and voltage ripple (section 5).

**"Validity notes".** Jouleon always calculates, but it tells you when a
model is used outside its valid range, for example core losses outside the Steinmetz fit range of
the material, an F_R table used outside its frequency range, or a buck beyond the DCM boundary in
the analytical mode. Treat such values as extrapolated.

**Changed inputs.** The results and the report stay those of the last "Calculate". When you change an
input afterwards, a note above them says that they belong to other inputs.

**"Parameter sweep".** Choose one parameter (load current, switching frequency,
input voltage, output voltage, ripple current, modulation index, cos φ, ambient temperature, and
for the transformer templates the phase shift, the turns ratio n, the series or leakage
inductance, the magnetizing inductance or the resonant capacitance, depending on the topology), a range "From" < "To" and the number of points, then
"Calculate sweep". Two plots show the losses per part and the junction temperatures over the
parameter. Points that cannot be calculated are left as gaps and listed below the plots. The sweep
always uses the analytical mode.

### Plot page

The **Plot** page shows the waveforms of a run in larger plots with measurement tools, on desktop,
tablet and phone.

- **"Data".** The last project calculation (switching or steady-state mode, or an own
  circuit), the last run of the schematic editor, the last 2D field transient run, or the last
  parameter sweep. When the page opens, or when a new run finishes while the chosen source has
  no data, the plot switches to the most recent run; a source you chose yourself stays chosen.
  Sources without data are greyed out and marked "(no data)". Tick the signals to show; signals of one unit share a plot, and all plots zoom
  together (mouse wheel, dragging, double click shows everything).
- **"Computed signals".** Type an expression and an optional name, then
  "Add signal". Examples: `V(out) - V(out_n)`, `V(out) / I(V_1)`, `I(V_1) * 10`,
  `V(sw) * I(L)`. Operators `+ - * / ^` and brackets, numbers with a decimal point and SI prefix
  (`10k`, `2m`, `4.7u`), `t` for the time, functions `abs sqrt exp ln log10 sin cos tan atan
  sign min(a, b) max(a, b) pow(a, b) deriv(x) integ(x) avg(x) rms(x)`. The unit is derived (V/A
  gives Ω); a sum of different units shows `?`.
- **Cursors.** With the tool "A" a click places cursor A, a right click (or Shift+click)
  cursor B; with the tool "B" a click places cursor B. On touch screens a long press places
  cursor B; drag a cursor line to move it. The table below the plots shows for every signal the
  values at A and B, Δ (B − A), Δ/Δt, and mean, RMS, min, max and peak-to-peak between A and B
  (without both cursors: over the visible range). Above the table: Δt and 1/Δt. The frame
  button zooms to A…B.
- **"Notes".** With the tool "Note" a click pins a text to that point of the plot;
  the list on the left edits or deletes it. The text field holds general notes. Notes and
  computed signals stay while the app runs; they are not saved in the project file.
- **Export.** The download button saves the shown signals as CSV (every sample of the visible
  range, decimal point, comma separated; expressions, cursors and notes as `#` lines at the top)
  or the plots as a PNG image. On Android, "Share plot" sends the CSV or PNG to another app
  (mail, messenger, cloud storage).
- **Phone and narrow windows.** The plots use the full width; the button "Signals" opens a sheet
  with data source, signal list, computed signals and notes.

#### Spectrum and power

Since 3.14.0 the switch "Time | Spectrum | Power" at the top of the page evaluates the same signals. The example
"Mains rectifier: harmonics and power factor" on the start page shows both.

- **What is evaluated.** Whole periods of the fundamental at the end of the range between the cursors A and B, or
  of the visible range without cursors. Zoom to the end of a run, where the signals repeat. "Fundamental" takes a
  frequency in Hz; without one the whole range counts as one period.
- **"Spectrum".** RMS value of every harmonic, linear or in dB, also for computed signals. The table gives the RMS
  value, the mean, the fundamental and the total harmonic distortion: THD_F relative to the fundamental, THD_R
  relative to the RMS value of the whole signal, the mean included. The download button saves the harmonics as CSV or the chart as PNG.
- **"Power".** Choose voltage and current of one to three phases. The table gives active power P, apparent power S,
  reactive power of the fundamental Q1, cos φ1 and the power factor λ = P/S, and the sum of the phases. The current
  of a source counts into its positive terminal; "Reverse current" makes the power that your device draws positive.
- **Limits for the mains current.** Classes A to D of IEC 61000-3-2 and two tables of IEC 61000-3-12, with
  the source of every table. Each harmonic up to order 40 is listed with its limit and the margin. The values were
  taken from published tables, not from the standard itself: check them against the edition that applies to you.
  The comparison is calculated and does not replace a test according to the standard.

### Switching edges with real MOSFETs

A simulation uses ideal switches: they turn on and off without a delay and have no capacitances.
The view **"Switching edge"** ("+" menu) calculates a short window around one edge again with real
MOSFETs and shows V_DS, I_D and V_GS.

1. Simulate a schematic, or a project in the mode "Switching cycle" or "Steady state".
2. On the Plot page, or above the curves of the run, press **"Switching edge"** and tap close to
   an edge. Jouleon calculates the closest one at once. The arrows go to the edges before and
   after it. The line below the edge names the run: the project or the schematic editor.
3. Choose the MOSFET, the gate voltages, the gate resistors and the stray inductance, and press
   **"Calculate"**.

The chosen MOSFET replaces every MOSFET of the circuit, also the part of a project. The table
shows the heat in each chip over the window and the peaks of V_DS, I_D and V_GS.

- **Double-pulse test.** The second choice of the view needs no schematic. It turns a MOSFET in a
  half bridge on and off at a fixed bus voltage and load current and shows E_on, E_off, the
  recovery energy, the slopes and the peaks. "Ringing" is the loss after the edge that a datasheet
  measurement does not count. "Loss per period" is the switching loss with hard switching. It is
  less than the sum of the columns, because the energy at turn-off and the ringing overlap. For
  zero-voltage switching it is too large.
- **Built-in MOSFETs.** `example-detailed-sic-1200v` has invented values. G3R40MT12K and G3F25MT06K
  have datasheet values; the line below the choice says where the result does not fit: at 175 °C the
  switching loss comes out about 40 % too low, for the G3F25MT06K also with large gate resistors.
  With a small one (2.2 Ω) compare only the loss per period of the G3F25MT06K with the datasheet: the
  calculated edge is too fast, so most of the turn-on loss appears as ringing instead of E_on, and the
  overshoot is too high.
- **Your own MOSFET.** "New MOSFET" takes the values of a datasheet: two points of the transfer
  characteristic, the capacitance curves, the internal gate resistance, R_DS(on), the body diode
  and the package. The fields start empty; the grey numbers only show how to write a value. SPICE
  models of manufacturers cannot be loaded. The devices are kept in `detailed_mosfets.json` on this
  computer, not in the project; in the web demo only until you close the page.
- **Stray inductance** comes from the layout and decides the overshoot. With two MOSFETs enter
  half of the commutation loop for each, with a MOSFET and a diode all of it. Do not draw it in the
  schematic: an ideal switch that interrupts the current of an inductor gives a voltage without a
  limit.
- **Dead time.** If the schematic has none, enter an extra dead time; real MOSFETs would otherwise
  short the bus.
- A drawn diode stays as drawn, without capacitance and reverse recovery. The turn-on loss of the
  MOSFET is then too small.
- Not possible yet: circuits with transformers or IGBTs. The recovery charge does not change with
  the temperature: enter the datasheet value at your junction temperature. The losses of the
  normal simulation do not use these results.

### Frequency response (Bode)

Since 3.17.0: the view **"Bode plot"** ("+" menu) calculates curves of the circuit in the schematic over the
frequency, with the real switching and not with an averaged model.

- **"Response from an input to signals".** A small sine on a source, on the duty cycle of chosen switches, on their phase shift
  (thyristors: the firing angle) or on the switching frequency, and the voltages and currents that follow. "Read once per period, as in a
  microcontroller" takes the duty cycle or phase at the start of each period; without it the comparison is analogue.
- **"Input impedance"** that a voltage source sees, and **"Output impedance"** of a net, load included.
- **"Loop gain of the controller"** with crossover frequency, phase margin, gain margin and maximum sensitivity. Jouleon adds a small
  test signal to one output of the controller script and measures in the simulation, which takes longer. "Time to settle" is the
  time that the circuit needs to reach its steady state first.
- **Chart.** Magnitude and phase over a logarithmic frequency axis. Impedances are drawn in Ω, everything else in dB. The table
  button saves all curves as CSV.
- **What it needs.** A periodic steady state: sources that are constant, a sine or a pulse. A switch that steps the load slowly makes
  the period long and disturbs the loop gain; Jouleon points to it, take it out first. The first three quantities use the duty cycles of the drawing and
  leave the controller out.
- **Read the margins with care.** Jouleon shows them only if the loop gain had settled at the end of the measurement. Positive margins mean a stable loop only if the loop also settles in the simulation. Above half the
  switching frequency the curves depend on when the modulator switches.

The settings are saved with the project.

### Conducted emission (EMC)

Since 3.12.0: the view **"EMC"** ("+" menu) calculates the disturbance voltage that a converter puts
on its supply line, from 150 kHz to 30 MHz, and compares it with limits and with a measured curve. It uses
the circuit in the schematic. The example "EMC: disturbance voltage of a half bridge" on the start page
shows the whole way.

1. Draw or open an own circuit. A project with a template becomes one in the schematic.
2. Press **"Insert artificial network"**: 50 µH for equipment at the mains, 5 µH for vehicles. The
   network (LISN) sits between the supply and the converter, and the receiver measures at it. It is
   also a part of the palette, with values of your own.
3. Enter the parasitic values of the parts in the schematic, below the heading in the properties:
   the series inductance (ESL) of capacitors, the winding capacitance of inductors and the
   capacitance of switches and diodes to the heat sink. The last one is usually the main path of the
   common mode. They act only here: the losses and the normal simulation do not use them.
4. Choose the limits and the switching edges, and press **"Calculate"**.

- **Curves.** Line 1 and line 2 are what a receiver measures. Common mode is half of their sum,
  differential mode half of their difference. The levels are RMS values in dBµV, one point for each
  multiple of the switching frequency.
- **Limits.** Classes A and B of CISPR 11, group 1, and of 47 CFR 15.107 (FCC) are built in. Check
  them against the edition of the standard that applies to your equipment. "Own limit (CSV)" reads a
  table with frequency, quasi-peak limit and average limit. The table below the chart shows the
  smallest margin to every limit; a negative margin is above the limit.
- **Ideal switches or real edges.** Ideal switches are fast to calculate, but their edges have no
  duration, nothing rings and the ESL of capacitors does not act. Use them for the range below some
  MHz only: above it the levels can be far too high or far too low, mostly too low in the
  differential mode. "Real edges" calculates whole periods
  with the MOSFET you choose, which replaces every MOSFET of the circuit (except
  those with values of their own in the project; the list shows them). The gate resistors and the
  stray inductance work as in the view "Switching edge". Since 3.13.0 real edges also work for IGBTs
  (with their tail current) and for circuits with a transformer. Enter the capacitance between its
  windings in the schematic: it carries common-mode current. A thermal resistance lets the junction
  temperature follow from the calculated losses.
- **Measured curve.** "Load measured curve (CSV)" lays a measurement over the calculation. The first
  column is the frequency, every further column a level in dBµV, dBmV or dBm. If the file does not
  name the unit of the frequency, Jouleon asks.
- **"What the calculation lacks"** lists what is missing in your drawing, for example capacitors
  without ESL. Cables, the circuit board and the coupling between parts are included only if you
  draw them as parts. For the radiation there is an estimate of its own, see below.
- **"SPICE netlist"** saves the circuit with network and parasitic values to compare it in ngspice.
- **Inverters, PFC and mains rectifiers.** Since 3.14.0 the circuit may repeat as slowly as 10 times per second, for
  example a sine PWM with a fundamental of 50 Hz. Below 20 kHz a receiver sees several spectral lines at once, so
  Jouleon calculates one: bandwidth 9 kHz, detectors according to CISPR 16-1-1, band B. "Detector" above the
  chart switches between peak, quasi-peak and average, and every limit is compared with its own detector. These
  runs take longer, with real edges up to many minutes.

The levels are calculated, not measured. Only a measurement shows whether the equipment meets a
standard.

#### Filter and losses

Since 3.13.0 the lower part of the view "EMC" leads from a level above the limit to a filter. The example
"EMC: half bridge with a filter" on the start page shows a result.

- **"Filter assistant".** It estimates a filter from the margin to the limit: capacitors between the lines
  (C_X), capacitors from each line to the reference (C_Y), a common-mode choke and, if needed, an inductor
  in each line. The largest C_Y follows from the leakage current that your safety standard allows, or you
  enter the capacitance; capacitors to the reference that you have already drawn count too. "Design filter" draws the filter between the artificial network and the converter
  and calculates again **with the same edges**; the chart shows both curves. "Put into the schematic" keeps
  it. The parasitic values are assumptions until you enter those of the parts you buy.
- **Stability.** A converter with a control loop draws constant power, so its input behaves like a
  negative resistance. If the output impedance of the filter comes near it, the two can oscillate. The
  assistant adds a damping branch (a resistor in series with a capacitor) and shows the distance that is
  left.
- **"Frequency response of the filter".** Insertion loss of the common and the differential mode and the output impedance
  of the drawn filter, with its parasitic values, between 50 Ω on both sides. The
  curves can be saved as CSV. The insertion loss between 50 Ω is a value to compare filters; the
  calculation above decides how much a filter helps your converter.
- **Losses of the filter.** "Losses of inductors and capacitors" (here and in the project of an own circuit) takes the winding,
  the core, the ESR and the thermal resistance of each part. Losses and temperatures appear in a table of
  their own and in the report; the view "EMC" also shows the sum with the semiconductors and its share of the
  input power. A message appears when the core of a choke is close to saturation.
- **"Disturbance against switching losses".** Calculates every gate resistor with every switching frequency
  and shows losses against the margin to the limit. Filled points are the best ones: no other point has
  lower losses and more margin at the same time. "Use" puts a point into the project.

#### Radiated emission (estimate)

Since 3.15.0 the section **"Radiated (estimate)"** at the end of the view "EMC" tells how much current a cable or a
current loop may carry from 30 MHz to 300 MHz until its field strength reaches a limit. It needs no artificial network
and no calculated disturbance voltage, unless the current comes from the schematic. The example "EMC: disturbance voltage of a half bridge" holds a cable of
1.5 m.

1. Press **"Add cable"** and enter its length, or **"Add loop"** and enter its area. A cable carries common-mode
   current, a loop differential-mode current, for example the commutation loop.
2. Enter the far end, the route and the height if you know them. If you leave them open, Jouleon calculates all cases and
   shows the best and the worst one.
3. Choose the limits and press **"Estimate"**. Jouleon calculates 1 m, 3 m and 10 m; choose the distance above the chart.

- **Allowed current.** The most reliable result, and it needs no measurement. Compare it with the reading of a current
  probe around **all** conductors of the cable. Move the probe along the cable and take the largest reading. The strong
  curve holds for the worst case, the pale one for the best case. Do not use narrow peaks of the curve: they come
  from the ideal cable.
- **Bandwidth of the probe reading.** The limits apply to a receiver with a bandwidth of 120 kHz. Read the current with
  120 kHz too. A smaller bandwidth, or a list of single harmonics, can show more than 10 dB too little.
- **Field strength.** "Load current (CSV)" reads a measured current: the frequency and a level in dBµA, or the voltage of
  the current probe in dBµV together with its transfer impedance in dBΩ. A column title with "QP" or "AVG" sets the detector, any
  other title means peak. Jouleon then shows the field strength and the smallest
  margin to every limit. A negative margin is above the limit.
- **Current from the schematic** (since 3.15.1). "Take from the schematic" calculates the common-mode current of the supply cable
  between the artificial network and the converter, or for a loop the current of a part that you choose, for example the
  capacitor of the commutation loop. It needs an artificial network and real switching edges, a constant duty cycle and DC
  sources. The view "Current" shows the readings of a receiver with 120 kHz bandwidth. The calculation takes from seconds to
  some minutes; a long cable takes longest, and 1 m needs a calculation of its own because the cable lies lower there. Use the
  result to compare two designs: it depends on parasitic values that nobody knows exactly, and 20 dB of difference to a measurement are
  possible. At 3 m and 10 m the peaks at the resonances of the cable are too high by 10 dB and more, because the
  power that it radiates is not taken from it.
- **1 m, 3 m and 10 m.** 1 m is the distance of the component tests for vehicles, on a bench with a metal plane; 3 m and
  10 m belong to test sites with a reflecting floor. At 1 m the near field of the cable still acts. Jouleon
  therefore calculates every distance for itself and never converts a limit to another distance.
- **Limits.** Built in are UN Regulation No. 10 for components (1 m), CISPR 11 group 1 (3 m and 10 m) and
  47 CFR 15.109 of the FCC (class B at 3 m, class A at 10 m). Check them against the edition that applies to your equipment.
  CISPR 25 has to be bought: load its limits as a CSV file with "Own limit in dBµV/m (CSV)".

This is a rough estimate for a decision before the test: enclosure, shields, bends, other cables and the
reflections of the chamber are missing, and the real level can be 10 dB or more above or below. Only a measurement shows whether the equipment meets a standard.

---

## 7. Inductor

Projects of the buck, half bridge, boost, full bridge and push-pull can include their filter
inductor in the loss balance: the output inductor, or the input inductor of the boost. Its current
follows from the operating point (for the boost I_L = I_out·V_out/V_in; at the full bridge and the
push-pull the ripple has twice the switching frequency), so ΔI_L must be above 0. The coupled
inductor of the flyback has no loss model. Inputs:

- **Core:** effective volume V_e (m³), effective cross-section A_e (m²), number of turns N, and
  either a core material from the library ("Core material from library", with its frequency and
  flux-density fit range shown) or your own Steinmetz parameters k, α, β ("Custom
  Steinmetz parameters"; f in Hz, B̂ in T, k in W/m³). `example-*` materials have invented values,
  `magnetics-*` materials those of the manufacturer's catalogue; the line below the choice says
  where they do not hold.
- **Winding:** DC resistance R_dc,20 at 20 °C, temperature coefficient α_T (empty = copper,
  3.93·10⁻³ 1/K) and the AC factor **F_R(f) = R_ac/R_dc**: none (F_R = 1), a Dowell model, a
  table, or a field calculation. Tables and field calculations come from the field page
  ("Apply to project", section 8).
- **Thermal:** R_th from the winding to its reference node, in K/W.
- L ("L (information only)") is for the record only; the losses use ΔI_L.

Results: core and winding losses, winding temperature and the inductor's share of the total.

### L/C calculator

The calculator button next to an inductance or capacitance field (buck L, flyback L_m, leakage
and resonant L and C of the templates, C_out of the simulation section) computes the value
instead of typing it:

- **"From component data":** a winding on a core with an air gap (A_e, l_e, μ_r, total gap l_g,
  turns N, and optionally the window height of the gapped leg), A_L value and turns, round wire, wire pair, coaxial line, PCB trace above a ground
  plane, or a plate / MLCC capacitor (area, dielectric thickness, ε_r, layers).
- **"From current ripple"** (inductor of buck, half bridge, boost, full bridge and
  push-pull, flyback L_m) and **"From voltage ripple"** (C_out): the
  inductance for a peak-to-peak ripple ΔI, or the output capacitance for a ripple ΔV, at the
  project's operating point (ideal components; an ESR of the output capacitor adds to ΔV and is
  not included). The inductance at the CCM/DCM boundary is shown
  too.

At an air gap the field widens and the inductance rises. With the window height the calculator
applies McLyman's fringing factor F and shows it, as the magnetics designer (section 16) does with
"fringing factor (McLyman)"; without it a note says that fringing is left out.

"Apply" writes the value into the field as shown, with four significant digits. A value from a ripple
target is rounded up, so the ripple stays within the target. The numbers come from the same tools the assistant
uses (`lc_from_parameters`, `converter_filter_design`).

---

## 8. Field page (2D)

The page "Field 2D" solves two-dimensional field problems with the finite element method. Choose a
template, enter its geometry and material, and press "Calculate field".

This guide abbreviates the problem classes: F2 magnetostatics (inductance L), F3 eddy currents
(R' and L' at f), F4 electrostatics (capacitance C'), F5 transient field calculation and F6 heat
conduction. Since 2.16.0 the app names them in words only (for example "Heat conduction T").

**Eddy-current templates** (at frequency f and current amplitude Î): "Round wire",
"Tubular conductor", "Two-wire line" (proximity effect), "Foil winding" (in a core
window) and "Busbar". The map shows current density |J|, loss
density p, flux density |B| or the vector potential A_z, with field lines (lines of constant A_z,
"Field lines" on/off). Field lines are on by default for the flux density and the vector
potential and off over the current and loss density, which they would cover. The first
current-density or loss-density map is zoomed to the conductors (with a margin), not to the
whole return-conductor space; double-click or `0` shows everything.

**Electrostatic templates** (at voltage U): "Coaxial line" and "Microstrip". The results are the capacitance per length C', and for the microstrip also
ε_eff and Z0; the coaxial map shows |E| or the potential φ with equipotential lines. The
microstrip has no field map yet.

**Field probe (since 2.14.1).** A click or tap in the 2D field image adds a numbered probe
with its position, region (and material for own models), potential (A_z in Wb/m or φ in V),
both field components and the magnitude (B in T or E in V/m; eddy-current results as peak
phasors). The values come from the recovered gradient of the solution (`jouleon-fem2d`
probe) and stay inside one material. Probes work for template, own-model and Gmsh results,
including axisymmetric electrostatics; F6 and axisymmetric magnetostatics have no probe yet.

**Mesh.** "Mesh fineness" scales the mesh (1 = default); each refinement step ("Refinement")
divides every triangle into four. Finer meshes are more accurate and slower. The map shows at
most 10 000 triangles; the label says how many were solved.

**Navigation.** Mouse wheel zooms, drag pans, double-click (or `0`) shows everything.
"Cancel" stops a running calculation.

**3D view.** The switch "2D | 3D" above every field map (templates, thermal tab, own models,
Gmsh meshes) shows the same result as a body: a planar cross-section is extruded along z (by
l_z of an own model; per-length results by the size of the cross-section; a length far out of
proportion is shortened or stretched for the view, the caption says so) with the field image on
the end faces; an axisymmetric model is turned about the axis with a 90° cut-away, and the field
image lies on the two cut faces. "Hide surroundings" hides the regions that reach the outer
boundary (air box, surrounding dielectric), so conductors and cores stand free. Drag rotates,
mouse wheel or two fingers zoom, double-click or `0` returns to the starting view, arrow keys
rotate. The view adds no number: colours and legend are those of the 2D image, and values are
read in the 2D image. Faces are drawn back to front without a depth buffer, so strongly
interlocking bodies can show small drawing errors.

**Stray field.** Since 3.14.0 the card "Stray field" for the templates "Two-wire line" and "Pair of busbars" and for own models with
coils shows the flux density along a line between two points and the distance from which it stays below a value
you enter. "Loop of conductors at 1 and 2" has two points of its own: Jouleon gives the flux linkage, the mutual
inductance and the induced voltage of the loop between them. In a body of revolution it is a coaxial turn through point 1. The template "Pair of busbars" is meant for this.
The model is two-dimensional. In a planar model the conductors are straight and endless, so the field of a real, short
arrangement falls faster with the distance. Enclosures and ground planes count only if they are in the model.

**R_ac(f) sweep.** For eddy-current templates, "Calculate R_ac(f)" solves a logarithmic frequency
range and plots R'_ac (Ω/m) and F_R = R_ac/R_dc. **"Apply to project"** writes the F_R(f)
table into the inductor of the open project (section 7); for the foil winding it stores the field
calculation itself, which is then solved again at every project calculation.


The field page has four tabs: **Templates** (the templates above), **Thermal**, **Transient**
and **Geometry** (since 1.2.0).

**"Thermal" tab (2D heat conduction).** Solves the steady temperature field
−∇·(λ∇T) = q of an insulated round wire or a busbar on a heat-spreading plate. Enter the
dimensions, the thermal conductivities λ (W/(m·K)), the convection coefficient h (W/(m²·K)) and
the ambient temperature. The heat source is either a uniform loss density q (W/m³), a DC current,
the eddy-current losses of the conductor at a frequency ("from losses"), or a coupled
calculation in which the copper conductivity follows the temperature
(σ(T) = σ_20/(1 + α·(T − 20 °C)), repeated until the temperature no longer changes). The map
shows T in °C with isotherms; the results list T_max, T_min and the heat flow through every
boundary (W/m). Currents on this tab are RMS values.

**Transient tab.** Simulates the magnetic field over time (backward Euler steps) for a solid round
wire (eddy currents, skin effect) or a stranded coaxial winding. Drive it with a sine or step
current, or with a voltage step through a series resistor: then the field region is a component
of the circuit simulation and the current rises with the time constant of the winding. The plots
show current i(t), voltage v(t), loss P(t) and magnetic energy W(t). For a sine current the
result also gives R' and ωL' of the fundamental; quote R' from the mean loss, because the
time stepping adds a small numerical damping to the voltage. Use at least 100 steps per period.
On phones the number of steps and triangles is limited.

**"Geometry" tab (free geometry).** Build your own cross-section from rectangles,
circles and polygons (lengths in mm, entered without a prefix). Each shape gets a material (σ, μ_r, ε_r,
λ) and optionally a role: conductor of a coil (solid or stranded with turns), or electrode
(voltage or ground). A shape inside another one cuts a hole into it; partly overlapping shapes
are an error that names both shapes. The preview updates while you type, errors show next to the
table. Since 3.10.1 a list of more than eight shapes, or more than eight conductors, shows closed
rows: tap a row to open its inputs, the arrow in the card closes it. At first you see eight rows;
"Show all" adds the rest. A new entry and an entry with an error open by themselves. The card of a
conductor then lists only its own shapes until you tap its "Show all". "Calculate" gives the
inductance and resistance (or, for electrodes, the capacitance matrix) with a field map. Models are
saved as JSON files (`.json`), not inside the project.
Since 2.9.0:

- **Model kind:** planar (cross-section with a depth l_z) or **axisymmetric** (the r–z half
  plane of a body of revolution, x = r ≥ 0, y = z; coils, pot cores, cylindrical parts). For
  axisymmetric models the inductance is in H of the whole body, the field map shows |B| or the
  magnetic flux Φ (its contour lines are flux lines), and electrostatics (F4) gives the
  capacitance matrix C in F of the whole body; eddy currents (F3) stay planar, and so does F4
  on a Gmsh mesh. The axis always has A = 0. Without a Dirichlet A boundary the other outer faces
  are a "magnetic wall" (no flux lines cross them, B is parallel to the face); for an open coil
  draw a large air region (four or more times the coil size) or set A = 0 on its outline.
- **Conductors** are a list of their own: one conductor (one coil part) can consist of several
  shapes, e.g. the turns of a winding drawn as separate rectangles.
- **Boundary conditions** per shape or per straight segment (from point to point): Dirichlet
  A (magnetics), fixed temperature, convection (h, T_amb) or adiabatic (heat flows only through
  the other boundaries).
- **B-H curve per material:** a table of H (A/m) and B (T), filled by hand or from a CSV file
  (two columns, `;`, tab or `,` as separator, optional header line). A material with a curve
  is non-linear; "Non-linear L(I) (B-H curve)" gives the flux linkage, the apparent inductance Ψ/I and
  the differential inductance dΨ/dI from I = 0 to I_max as a table and a plot.
- **Heat conduction (F6)** on the own model, planar or axisymmetric, with the map T or the heat
  flux density |q| = λ·|∇T| (W/m²); the results list T_max, T_min, the heat source and the heat
  flow per boundary (W/m, or W for axisymmetric models).
- **Transient (F5)** on the own model: choose the coil, its resistance R_dc and a sine or step
  current or a voltage step through a series resistor, as on the Transient tab. Conducting
  regions outside the winding carry eddy currents (in an axisymmetric model they are closed
  rings), materials with a B-H curve saturate.
- **DXF import** ("Import DXF"): reads the closed outlines (lines, arcs, circles,
  polylines) of a DXF drawing as polygons and circles. The unit comes from the file
  (`$INSUNITS`) or the unit menu; open chains and other entities are skipped and listed.

**Gmsh import.** "Import Gmsh mesh…" reads a mesh file written by the free mesher Gmsh
(`.msh`, ASCII format 4.1 or 2.2, triangles only). Choose the file's length unit (m, mm, µm);
the physical surfaces of the file become the regions. Assign each region a material and a role:
for electrostatics (F4) a permittivity or an electrode, for magnetostatics (F2) μ_r and
optionally a coil with turns and direction (A = 0 on the outer boundary), for heat conduction
(F6) λ and a heat source q; the 1D physical groups (lines) of the file become boundaries with a
fixed temperature, convection or no condition. F2 and F6 also run axisymmetric (the mesh is the
r–z half plane). Gmsh itself is not part of Jouleon; draw and mesh the model in Gmsh and export
it as ASCII.

The same calculations are available to the assistant and through MCP as the tools
`field2d_thermal` and `field2d_transient` (and `template: "custom"` with a JSON model for
`field2d_extract_rl` and `field2d_capacitance`), and on the command line as
`jouleon field2d thermal <file.json>` and `jouleon field2d transient <file.json>`.

**Axisymmetric electrostatics** (tool `field2d_capacitance`, template `custom`, model kind
axisymmetric): the capacitance matrix of bodies of revolution, e.g. a ball in a spherical
shell, a disc over a plate with a guard ring or a band around a round conductor. The model is
the r–z half plane (x = r ≥ 0, y = z); draw a sphere as a half disc (a polygon whose first and
last vertices lie on the axis). The axis needs no boundary condition, and outer faces without
an electrode are insulating (no field line leaves them). The result is for the whole body:
`c_matrix_f` in F and `energy_j` in J per V² instead of the per-metre keys. `points`
[[r, z], …] gives φ and E = (E_r, E_z) at points (`r_m`, `z_m`, `e_r_v_per_m`,
`e_z_v_per_m`); E_r is 0 on the axis. Near the axis the error of φ and E is larger than
elsewhere (the volume weight 2π·r is small there; it still falls with h²), so a point value on
the axis needs a finer mesh than one at the same distance off the axis.

**Field at a point.** Through the assistant and MCP, `field2d_extract_rl`, `field2d_capacitance`
and `field2d_field_map` take `points` ([[x, y], …] in m, planar models) and return the field
there: B in T for a loop current of 1 A (so the value is the coupling in T/A at a sensor
position; `field2d_field_map` scales it with `current_peak`), or the potential in V and E in
V/m for the conductor voltages in `voltages`. Phasors are peak values with the phase relative
to the current (a negative imaginary part lags). The values come from a smoothed gradient of
the same solution, typically within 0.2 to 2 % at the default mesh (up to 5 % of the surface
field inside a conductor with strong skin effect); refine once where a point value matters,
and keep a few elements away from sharp conductor edges, where the field is singular.

---

## 9. Reports

"Export report as PDF…" (above the loss balance) saves a PDF with:

- project name, date and Jouleon version,
- all inputs (operating point, cooling, inductor),
- "Source",
- the simulation mode and the loss balance calculated in it: total losses, T_sink, efficiency, the table per part and the bar chart,
- the validity notes,
- the sweep plots, if a sweep was calculated (the sweep itself is always analytic).

The report contains only results that Jouleon calculated; it is meant to be attached to a design
review as it is. The tab "Report" shows its tables before you export. Own-circuit projects have a report
of their own (section 15).

---

## 10. Datasheet import and your own part library

"Settings" → "User part library" → "Import datasheet …" reads a
MOSFET, IGBT or diode datasheet (PDF) on your computer and proposes values, each with the unit as
printed, the page and a quote. **Nothing is stored without your confirmation:** confirm, edit or
enter every value ("Confirm", "Edit", "Enter"); "required" must be
confirmed. With the assistant on, "Complete with assistant" adds values the model finds, also
unconfirmed. "Save to library" stores the part with the datasheet name, revision and
page as the source of every value. IDs `example-*` are reserved for the generic example parts.

Step-by-step description: [docs/assistant/README.md, "Datasheet import"](https://github.com/jouleon/jouleon/blob/main/docs/assistant/README.md#datasheet-import).

**Freewheeling diode (since 3.17.2).** A datasheet measures the turn-on energy E_on of a MOSFET with a
freewheeling diode, usually the body diode of the same part. E_on then contains the loss that the
reverse recovery of this diode causes in the switch. With a SiC Schottky diode or a GaN HEMT it is much
smaller. "Freewheeling diode of the E_on measurement" stores which one it was; the test circuit or the
conditions in the datasheet name it. Some datasheets give both values: enter the second one in "E_on
with the other diode". The calculation then takes the value that fits the converter. If it is
missing, the calculation uses the only value and the "Validity notes" say whether the turn-on loss is too high or
too low. Nothing is estimated from Q_rr, because that is too inaccurate. A part in the library cannot be
changed: to add a second energy, import it again under a new ID. Tick "GaN HEMT: conducts in reverse
without recovery" for such a part. For an IGBT there is only "Antiparallel diode without recovery (SiC
Schottky)". The PLECS import asks for the kind of diode, but not for a second energy.

### Importing a PLECS model

"Import PLECS model …" on the same card reads the thermal description of a MOSFET in the PLECS
XML format, which many manufacturers offer next to the datasheet. Enter the operating point of
your circuit (current, voltage, junction temperature and the variables of the file, such as the
gate resistance). Jouleon shows E_on, E_off, R_DS(on), the body diode and R_th,jc there. Compare
them with the datasheet, enter your name and save.

- Outside the data of the file there is no value; Jouleon does not extrapolate.
- The saved part is exact at the chosen operating point. For other currents and voltages Jouleon
  scales E_on and E_off linearly, and only R_DS(on) follows the temperature. The complete tables
  of the file are not used in a simulation yet.
- Some files count the energy of the output capacitance in E_off. With soft switching this energy
  is not lost, so the losses come out too high.

### Using your own parts in a project

The part pickers under "Parts" list three kinds of components:

- the built-in library parts (`example-*` are the generic example parts, G3R40MT12K and G3F25MT06K
  are real MOSFETs),
- parts of your own library, marked **"user library"**,
- parts stored in the open project, marked **"own part"**.

When you choose a part of your own library, Jouleon **copies it into the project file**
(project format 7, section `components`). Below the picker the line "Custom part (stored in
the project) · Source: …" shows the datasheet the values come from (manufacturer, title,
revision, page). Because the copy travels with the project, a colleague who opens the file gets
the same part and the same results, even without your library. The example "Buck with a
custom part in the project" on the start page shows such a project.

- The project keeps its copy: if you later change the part in your library, the project still
  uses the values it was saved with. To take the new values, choose another part and save, then
  choose your part again.
- A copy that no placement uses any more stays selectable while the project is open; **saving
  drops unused copies**, so the file holds only the parts it uses.
- A new part in your library cannot have the id of a built-in part. If you saved your own
  G3R40MT12K or G3F25MT06K with an older version, your part counts and the built-in one is not
  listed; a project that already uses the built-in part keeps it.

---

## 11. Assistant and models

The built-in assistant answers questions such as "What are the losses of this buck at 30 A?" by
calling Jouleon's own calculation tools. **The model never calculates:** it chooses the tools
and their inputs; every number comes from Jouleon. Numbers in an answer that Jouleon cannot trace
to a tool result are highlighted. Answers show headings, lists and tables; "Copy answer" copies them as
Markdown. The assistant is **off by default**, and Jouleon works fully
without it.

Until an AI is set up, the input line of the conversation takes commands only. Turn the assistant
on under "Settings" → "Assistant":

- **"Local model":** a GGUF model runs on your CPU through llama.cpp; no data
  leaves the computer. "Recommended models" downloads one of three openly licensed models with a
  checksum check: Qwen2.5 1.5B Instruct (1.1 GB, 4 GiB RAM, start here), Phi-3 mini (2.4 GB,
  6 GiB) or Qwen2.5 7B Instruct (4.7 GB, 10 GiB, follows the tools more reliably but answers take
  minutes on a CPU). "Choose file …" uses any other GGUF file.
- **"Cloud":** Claude from Anthropic, only after you confirm the opt-in dialog that lists what
  is sent (the conversation, a summary of the open project and the tool results). "How to reach Claude"
  (desktop only) chooses **"API key"** (default: the Anthropic API with your own key) or
  **"Claude subscription"**: Jouleon runs your own installed and signed-in Claude Code
  (`claude`), and usage counts against your Claude plan. Jouleon never sees your sign-in.
  "Test connection" shows whether Claude Code is found and signed in; "Path to claude" is only
  needed if it is not found automatically. Details:
  [Claude subscription](https://github.com/jouleon/jouleon/blob/main/docs/assistant/README.md#claude-subscription-instead-of-an-api-key-desktop).

Type a question into the input line of the conversation (**Ctrl+Shift+A** goes there). The start
page offers example questions, the stop button ends an answer, and "Tool calls" shows arguments
and results so you can check the inputs the model chose. Answers can be selected
(drag with the mouse, long press on a phone), and "Copy answer" under a finished answer copies it
whole.

The assistant can also size passives: "Which inductance does a buck from 48 V to 12 V at 20 A
and 200 kHz need for 30 % ripple?" or "L of 20 turns on a core with A_L = 250 nH?" go to the
tools `converter_filter_design` and `lc_from_parameters`, also with Gemini Nano on Android.

Small local models still make mistakes (wrong tool, missing arguments); check the tool calls.
Details, the model comparison and the privacy notes: [docs/assistant/README.md](https://github.com/jouleon/jouleon/blob/main/docs/assistant/README.md)
and [docs/assistant/model-eval.md](https://github.com/jouleon/jouleon/blob/main/docs/assistant/model-eval.md).

**The assistant knows the open project.** Every question is sent together with the project that
is open in the "Project" page, as it is at that moment (including unsaved changes and the parts
stored in it). Ask "What are the losses of this project?" or "How hot does the high-side
switch get at 30 A?" without typing the values; the assistant evaluates the project with
Jouleon's tools. With the cloud backend, the project is part of what is sent.

**The assistant can operate the app** ([section 20](#what-the-assistant-may-do)): open pages,
start a project, change its values, calculate and show waveforms. Before every change you see what
will change and decide.

---

## 12. MCP server for AI agents

"Settings" → "Enable MCP server" starts a local Model Context Protocol server. AI agents
such as Claude Code can then call the same Jouleon tools and read the open project (resource
`jouleon://project/current`). The server listens only on this computer (127.0.0.1) and agents
cannot change the project. Since 2.7 every request needs the access token shown on the page
(`Authorization: Bearer <token>`); "New token" replaces it, and agents with the old token are
refused (HTTP 401). Port 0 picks a free port; the page shows the address and a command to copy
("Copy command") that already contains the token, for example:

```bash
claude mcp add --transport http jouleon http://127.0.0.1:<port>/mcp \
  --header "Authorization: Bearer <token>"
```

`jouleon mcp --http --port <port>` prints a new token at start. The environment variable
`JOULEON_MCP_TOKEN` sets one; `--token <token>` does too, but other users of the computer can see it in the
list of processes. `--no-token` turns the check off (loopback addresses only). The server accepts at most
128 connections and 100 sessions at the same time.

Without the app, Claude Desktop uses the MCP package and Claude Code the command-line program `jouleon`
(`jouleon mcp`); both offer the same tools and are part of every release from 3.11.1 on. The guide
[Jouleon in Claude](https://github.com/jouleon/jouleon/wiki/MCP-Server) shows each way step by step.

**New circuits (since 3.11.1).** Agents can also create a circuit of their own: `schematic_create` turns a
netlist into a schematic with probes. The agent saves it as `*.jsch.json`, and you open it in the schematic
editor ("File" › "Open …").

**Converter tools (since 2.3).** Besides `buck_losses`, `half_bridge_losses` and `b6_losses` the
assistant, the MCP server, the Python package and the command line have mode-1 tools for the
new templates: `boost_losses`, `dab_losses`, `full_bridge_losses`, `flyback_losses`,
`push_pull_losses`, `cllc_losses` and `bidirectional_cll_losses` (command line: `jouleon boost`,
`dab`, `full-bridge`, `flyback`, `push-pull`, `cllc`, `bidirectional-cll`, with inline example
devices; `--json` prints the tool result). The two resonant tools take `direction`
(`forward`, default, or `reverse`; command line `--direction`) and calculate the
exact steady state; `method: "fha"` (command line `--method fha`) selects the first-harmonic approximation, see "Limits of the resonant templates" above. `periodic_steady_state` also takes
the templates `boost`, `dab`, `full_bridge`, `flyback`, `push_pull`, `cllc` and
`bidirectional_cll` (modes 2 and 3); for the two resonant templates the optional input
`k_snubber` (capacitance of the numerical snubber as a fraction of the primary resonant
capacitance, default 1e-4) and, for `bidirectional_cll`, `secondary_leakage_rel` (default 1e-4)
set how close the circuit gets to the ideal one; smaller values are more accurate and stiffer
(`k_snubber` 1e-8 is the practical limit). `evaluate_project` works for every template. The
turns ratio in all tools is n = N_p/N_s.

**Amplifiers and controlled sources in netlists.** `transient_simulate` (assistant, MCP, Python,
`jouleon transient`) also takes the element kinds `vcvs` (voltage-controlled voltage source:
`control: [c+, c−]`, `gain`), `vccs` (voltage-controlled current source: `control`, `gm` in S)
and `op_amp` (`nodes: [output, reference]`, `inputs: [non-inverting, inverting]`). An `op_amp`
without further values is ideal: it holds both inputs at the same voltage through its feedback
network and takes no input current; without feedback there is no solution and the run stops
with "singular matrix". With `a_ol` (open-loop gain), `gbw` (gain-bandwidth product in Hz) and
optionally `r_out` (output resistance in Ω) it has one pole, so a closed loop shows its real
gain error and bandwidth; its internal nodes `<name>.x` and `<name>.o` can be probed. Since
2.14.1 the schematic editor has them as symbols too (see "Schematic editor"); the SPICE import
and export do not know them yet.

Limits of the amplifier models:

- **No supply rails.** The output neither clips nor slews. The ideal `op_amp` therefore cannot
  tell negative from positive feedback: swapped inputs give the same result, and a Schmitt
  trigger or an oscillator comes out at its unstable equilibrium (a comparator without
  feedback has no solution). A rectifier with a
  single diode in the feedback loop does not rectify (the amplifier pushes the output through
  the diode's off resistance); the form with two diodes, whose loop stays closed, works. With
  `a_ol` and `gbw`, positive feedback makes the output grow without bound: the run returns
  the exponentially growing values and stops with an error only when they overflow.
- **Capacitor loops.** A loop that holds only capacitors, or capacitors and voltage sources,
  is solved (a capacitive divider on a source, the partial capacitances of a capacitance
  matrix, a capacitor across a source). The two inputs of an ideal `op_amp` count as a short
  and a `vcvs` as a voltage source, so the differentiator and the charge amplifier work with
  an ideal `op_amp` too. The capacitor voltages of such a loop are tied to each other:
  - Start values (`v0`) that do not add up are replaced at the start by the values after the
    charges have shifted through the loop; the result starts with those values and carries a
    warning.
  - A step or pulse edge of a source in the loop shifts the charges at the edge. The
    waveforms hold two points at that time, before and after; a sample at that time is the
    value after it. The current pulse itself is not in the waveforms, so charge and energy
    sums over such an edge miss it.
  - Not solved ("singular matrix"): a load capacitor directly at an ideal `op_amp` or `vcvs`
    whose output voltage is set by resistors, such as an inverting or non-inverting
    amplifier. Use `a_ol` and `gbw` (also with `r_out` = 0), or a resistor in series with the
    capacitor. A loop that closes through an ideal switch or diode (`r_on` = 0) is not solved
    either; give the switch an `r_on` or the capacitor a series resistance. An inductor as
    the only feedback element of an ideal `op_amp` is not solved.
- An `r_out` above 0 is only accepted together with `a_ol` and `gbw`.

---

## 13. Files and folders

| What | Windows | Linux | Android |
|------|---------|-------|---------|
| Program (MSI) | `%LOCALAPPDATA%\Programs\Jouleon` or the folder you chose | where you put the AppImage or tarball | installed app |
| Settings, recent files, assistant settings (`assistant.json`), MCP server settings with its token (`mcp_server.json`) | `%APPDATA%\jouleon` | `~/.config/jouleon` (or `$XDG_CONFIG_HOME/jouleon`) | app-private storage, `config/` |
| Downloaded models (`models/`), own part library (`user_library.json`), MOSFETs for real switching edges (`detailed_mosfets.json`) | `%LOCALAPPDATA%\jouleon` | `~/.local/share/jouleon` (or `$XDG_DATA_HOME/jouleon`) | app-private storage |
| Error log (`logs/jouleon.log`, older entries in `jouleon.log.1` … `.3`) | `%LOCALAPPDATA%\jouleon\logs` | `~/.local/share/jouleon/logs` (or `$XDG_DATA_HOME/jouleon/logs`) | app-private storage, `logs/` |
| Projects | where you save them (`.jouleon`) | where you save them (`.jouleon`) | where you save them with the file dialog |
| Git workspace (section 19; default folder, or the folder you chose) | `%LOCALAPPDATA%\jouleon\workspaces\<name>` | `~/.local/share/jouleon/workspaces/<name>` | app-private storage, `workspaces/<name>` |
| Open side tabs (`side_tabs.json`) | `%APPDATA%\jouleon` | `~/.config/jouleon` | app-private storage, `config/` |
| Saved conversations (`conversations/`) | `%LOCALAPPDATA%\jouleon` | `~/.local/share/jouleon` (or `$XDG_DATA_HOME/jouleon`) | app-private storage |
| Active workspace and sync settings (`workspace.json`) | `%APPDATA%\jouleon` | `~/.config/jouleon` | app-private storage, `config/` |
| Git sign-in (tokens), cloud API key | Windows Credential Manager | Secret Service (GNOME Keyring, KWallet) | Android Keystore |

Uninstalling keeps these folders on Windows and Linux; on Android uninstalling deletes the
app-private storage (settings, models, own library, log), but not your saved projects. To reset Jouleon, close it and delete the settings folder; to
free disk space, delete `models/`.

The cloud API key is kept in the key store of the operating system. On a Linux system without a
Secret Service there is none: the key is then stored **unencrypted** in `assistant.json`. That file
and `mcp_server.json` are readable only by your user account on Linux (file mode 600). "Withdraw
consent" (Settings → Assistant) switches the cloud assistant off and deletes the key. If the text
of the consent changes with a new version, Jouleon asks for it again.

---

## 14. Troubleshooting

**Windows shows "Windows protected your PC" (SmartScreen).** Expected for Jouleon, which is
not code-signed. Check the download against `SHA256SUMS` (section 1), then click "More info" →
"Run anyway". The publisher shows as "Unknown publisher".

**The antivirus program quarantines Jouleon.** Unsigned new programs are sometimes flagged by
heuristics. Check the checksum; if it matches, restore the file and report a false positive to
the antivirus vendor. Please also open an issue so we know.

**The MSI fails with "insufficient privileges" or error 1925/1303.** The chosen folder needs
administrator rights. Install into a folder in your user profile (the default) instead.

**"A newer version of Jouleon is already installed."** The installer does not downgrade.
Uninstall the newer version first.

**The AppImage does not start: "dlopen(): error loading libfuse.so.2".** Install `libfuse2`
(Ubuntu 24.04 and newer: `libfuse2t64`) or start it with `--appimage-extract-and-run`.

**Linux: nothing happens, or "error while loading shared libraries: libgtk-3.so.0".** Install GTK 3
(`libgtk-3-0`, on Ubuntu 24.04 and newer `libgtk-3-0t64`). Start Jouleon from a terminal to see
the message.

**The task bar shows a generic icon on Linux.** Integrate the AppImage with an AppImage
integration tool (section 1). The tarball has no desktop entry.

**"Calculate" is greyed out.** A field is invalid; the red box at the top of the form lists which
one. Values must be numbers with an optional SI prefix (`4.7µ`, not `4.7 µH`; in the German interface a decimal comma is also accepted).

**"Calculation failed".** The message says what the calculation
engine rejected, for example a buck operating point without ΔI_L or L. "Singular system matrix"
in a circuit mode points to an open node; check the circuit
values such as C_out.

**A circuit mode takes long.** Use "Cancel", then reduce t_stop or the maximum number of
periods, or use the analytical mode for sweeps and first estimates.

**"… was created with a newer Jouleon version and cannot be opened here."**
The project was saved by a newer Jouleon (a higher project format version). Update Jouleon; the
file is not changed and stays in "Recently opened".

**The local model does not load, or the app closes when it starts.** Check that the CPU supports
AVX2 and that enough free memory is available for the model (section 11); try the smaller
Qwen2.5 1.5B model. A model download that fails its checksum is deleted and must be downloaded
again.

**Answers of the assistant contain highlighted numbers.** Jouleon could not trace these numbers to
a tool result. Treat them as unverified and check the tool calls of the answer.

**Reporting a problem.** Open an issue on
[GitHub](https://github.com/jouleon/jouleon/issues) with the Jouleon version (shown in the PDF
report), the operating system, what you did and the full error message. Attach the `.jouleon`
project file if you can share it.

**"Unexpected error".** Jouleon met an error it did not expect (a
programming error, not a wrong input). "Details" opens the full text; "Copy details" copies
it for an issue. "Report on GitHub" shows the text, copies it to the clipboard and opens the form for a new
issue in the browser; paste the text there if the field "Error details" is empty. Every such error, and every failed calculation or file operation, is also
written to the error log `jouleon.log` in the `logs` folder (section 13). The file is limited to
about 0.5 MB; older entries move to `jouleon.log.1` to `jouleon.log.3`. Attach the log to an
issue; it contains error messages and file paths, but no project contents.

**Version and licences.** "Settings" → "About Jouleon" (also in every help page) shows the
version and, under "View licenses", the licences of all bundled libraries (Flutter packages,
llama.cpp, the report fonts).

---

## 15. Schematic editor

The page "Schematic" draws a circuit and simulates it with the transient solver (the same
solver as simulation modes 2 and 3). Wide windows show toolbar, palette, canvas, properties and
simulation side by side. Narrow windows and phones (Android, since 2.2) get a touch layout: a
scrolling tool row, a strip of symbols, the canvas, and the buttons "Plan", "Properties" and
"Simulation" at the bottom.

- **Drawing.** Choose a symbol in the palette or by key (1 R, 2 C, 3 L, 4 voltage source,
  5 current source, 6 MOSFET, 7 diode, G ground, L net label, P probe) and click into the
  canvas. The palette shows the symbol and its key next to each entry. The drawing shows the
  main value of every part below its name (for example `1 kΩ`, `10 µH`, `48 V`). R rotates by 90°, M mirrors. Wires (W) run horizontally and vertically on the grid and
  end on a pin or on another wire. Wires that only cross are not connected; a junction (J)
  connects them, a wire end on another wire (T-joint) always connects. Net labels with the same
  name are one net; "0" or "gnd" is ground. A probe shows the voltage of its net in the result.
- **Controlled sources and amplifiers (since 2.14.1).** "Voltage-controlled voltage source"
  (VCVS, gain in V/V), "Voltage-controlled current source" (VCCS, g_m in S)
  and op-amp have four pins: the output pair and the control pair (op-amp: `out`, `ref`,
  `in_plus`, `in_minus`; the control pins are marked + and −). No current flows into the
  control pins, so their nets need a path to ground through other parts. The op-amp is ideal
  unless "Finite gain (one pole)" is switched on (A_OL, GBW, R_out; marked "(A_OL)"). The
  limits of the amplifier models are described under "Amplifiers and controlled sources in
  netlists".
- **Editing.** Click selects, Shift+click adds, a drag from empty space selects by rectangle.
  The selection is drawn in the accent colour. A right click (long press on touch) opens a
  menu with rotate, mirror, delete, cut, copy, paste and select all; "Paste" is only enabled
  after something was copied.
  Delete, Ctrl+C/X/V, Ctrl+Z/Ctrl+Y (undo/redo), arrow keys move by one grid step. Right or middle
  mouse button pans, the wheel zooms, F fits the plan. Values in the property panel accept SI
  prefixes (1k, 4.7µ, 10m); the file stores SI units.
- **Touch.** A tap acts like a click, a double tap ends a wire. One finger on a part drags it,
  one finger elsewhere pans; two fingers pinch to zoom. The tool row has buttons for what the
  keyboard does on the desktop: ✓ ends a wire, ✕ cancels (Esc), "Select all", rotate,
  mirror, delete, copy/paste and undo/redo.
- **Transformer (since 2.3).** The palette has "Transformer" symbols with 2, 3 or 4 windings
  (three windings: centre-tapped secondary, four: centre-tapped primary and secondary; a centre
  tap is two windings that share the tap node). Per winding you enter the turns N_k, the
  resistance R_k and the leakage inductance L_σ,k (> 0 on every winding), and for the
  transformer the magnetizing inductance L_m referred to winding 1; optional core data
  (Steinmetz parameters, A_e, V_e) add the core loss. The dotted pin of each winding is the
  start of its current and voltage reference. The turns ratio of a two-winding transformer is
  n = N_1/N_2 (primary over secondary). An isolated secondary needs no ground of its own. In a
  SPICE export a winding becomes R, leakage L and magnetizing L, coupled by `K` cards; the
  import reads these cards back into one transformer (core data is not written to SPICE).
- **"Checks".** Floating pins, a missing ground, shorted voltage sources, duplicate
  names and invalid values are listed and marked red at the symbol. While you draw, pins that
  are not connected yet are only marked with a small ring and counted neutrally in the status
  line ("open connections"); the full list appears when you press "Simulate", and a run with
  errors is still refused.
- **"Simulate".** "Transient" runs from 0 to the end time, optionally from the DC
  operating point; "Steady state" finds the periodic steady state. F5 starts a run, which can
  be cancelled. The probe waveforms appear in the plot, below it the average power of every
  element.
- **Plot.** The wheel or a two-finger trackpad swipe zooms the time axis, dragging or a
  horizontal swipe pans; the buttons +, − and the frame icon at the top left of the plot zoom
  and show everything (also keys +, −, 0, double click). The toolbar button with the arrows makes
  the results area large. After a run the results area grows by itself; once you change the
  size yourself, it stays as you set it.
- **Files.** The "File" menu of the toolbar has New, Open, Save, Save as, SPICE import and
  export and "Use as project". Schematics are saved as `*.jsch.json`. SPICE netlists can be
  imported (the symbols are placed automatically) and exported.
- **PWL sources.** The points of a piecewise-linear source are entered as `t, value` pairs
  separated by `;` or new lines (SI prefixes allowed, e.g. `0, 0; 1µ, 5`). Invalid text turns
  the field red with a message and is not applied.

### Schematic from a photo of a drawing

Since 3.11.0: "File" › "Import hand-drawn circuit…" in the editor, or "Schematic from a photo" on
the start page, turns the photo of a circuit on paper or a whiteboard into a schematic.

1. **Photo.** Take one (phone, tablet) or choose a picture. A dark pen on white paper, taken
   straight from above and without shadows, works best. Turn the photo or cut it to the circuit
   before you place parts. Draw a dot where crossing wires are connected.
2. **Parts.** Choose "Part" and tap each symbol, or drag a frame around it. "Cover writing" hides text
   that would be taken for a wire. With the cloud assistant set up, "Read with Claude" finds the parts and
   their values; Jouleon asks each time before it sends the photo.
3. **Wires.** Jouleon follows the wires in the photo on your device, without AI, and draws each
   net in its own colour over the photo. "Connect pins" adds a wire by hand.
4. **Questions.** What is not clear is listed as a question: gaps, crossings without a dot,
   the direction of a diode, values that are missing or not readable, a missing ground. Nothing
   is corrected silently, and a value that is not in the drawing is marked as a starting value.
   Compare the result with the photo.
5. **Take over.** "To the schematic" opens the circuit in the editor. If it matches a converter
   template, a project of this template is offered instead, with its loss and temperature
   calculation.

Read in this way are sources, resistors, capacitors, inductors, transformers, diodes, MOSFETs,
IGBTs and switches; a part of another kind is shown as a question. The photo is not saved in the
project. A gate wire is left out: you set the control of a switch in its properties.

"File" › "Recognise converter…" (since 3.11.0) makes the same comparison with the ten templates for any
schematic, also an imported SPICE netlist. It names near misses too, for example a buck with
switch and diode swapped.

### Own circuit as a project (since 2.1)

A project can hold your own schematic instead of a converter template (project type
"Custom circuit", project format 9):

- **Create.** File › New offers, below the templates, an empty schematic, "Use the circuit from the
  schematic editor" (the drawing and the run settings of the editor), and a
  schematic file (`*.jsch.json`) or a SPICE netlist. In the editor, "File" › "Use as
  project" does the same as the second option.
- **Edit.** "Edit in the schematic editor" on the project page opens the project's schematic
  in the editor. A bar at the top shows that the editor is linked to the project: every change
  and every simulation setting goes straight into the project, and Ctrl+S / "Save" saves
  the project file ("Save as" still writes a separate `*.jsch.json` copy). "Go to
  project" goes back. Opening or creating another project or schematic ends the link.
- **Calculate.** "Calculate" simulates the circuit as drawn with the analysis settings of the
  project (transient or periodic steady state, end time, step, averaging period) and shows the
  waveforms and the average power of every element.
- **Parts from the library (since 2.2, project format 10).** Under "Parts" every MOSFET,
  IGBT and diode symbol can take a part from the built-in or your own library instead of its
  ideal values ("Ideal (values from the schematic)"). The part's on-state model then replaces the
  symbol's on-state values (they are not used and cannot be swept), and its losses are split into conduction,
  switching (E_on + E_off, scaled with the simulated current and voltage of every switching
  event) and reverse recovery. An IGBT part also gives the antiparallel diode its library model
  (shown as "<name>.diode"); a MOSFET's body diode keeps the symbol values (independent of
  temperature; its loss heats the MOSFET junction). Its reverse recovery is part of the turn-on energy of the
  switch that takes the current over.
- **Thermal model.** "Thermal" offers a fixed junction temperature for all parts ("Fixed T_j"), or the
  electro-thermal coupling ("Coupled") with the project's thermal setup (per device or shared heat sink,
  R_th per part, ambient temperature, as for the templates). With coupling the circuit is
  simulated again at the new junction temperatures until they settle (fixed point, 1 mK); the
  results show losses and T_j per part, the heat-sink temperature and the number of iterations.
- **Parameter sweep.** "Parameter sweep" varies one value: any numeric value of a symbol (for
  example `RL.r` or `V1.value`), the ambient temperature or the fixed junction temperature, from
  start to stop in up to 200 points. "Calculate sweep" shows losses and T_j per part over the
  value and a table; a point that fails is listed with its error, the others still run.
- **Report.** "Export report as PDF…" below the results writes the circuit summary,
  analysis settings, the parts with their source (example marker or datasheet citation), the
  thermal setup, losses and T_j per part, the average power of every element and the last
  sweep.
- **Limits.** The optimizer is available for the templates only so far.

### Junction temperature over time (since 3.16, project format 20)

An own circuit with parts from the library can calculate its junction temperatures over time. The example "Inverter
leg: junction temperature over time" on the start page shows it.

1. Choose the analysis "Transient" and the thermal model "Coupled".
2. Switch on **"Temperatures over time"** and choose the start: ambient temperature, the steady state of the mean
   losses, or a temperature of your own.
3. Press "Calculate". The page "Plot" has a temperature and a loss for every semiconductor, for example `T(S1)` and `P(S1)`;
   the table shows the mean and the highest junction temperature. Warnings use the highest one.

- The on-state values follow the temperature once per switching period; "Update the parts every" changes this.
- `P(S1)` is the mean power of conduction and switching in every update interval. In `T(S1)` the energy of a switching
  edge is a small step.
- **Which time is enough?** A heat sink needs minutes, a chip milliseconds. For the ripple in one output period start
  in the steady state and calculate a few periods. For the warm-up over seconds to hours use a load profile (section 17),
  which also works for own circuits since 3.16.

### Heat sink in the schematic (since 3.16)

The palette has parts for a thermal network: thermal resistance, heat capacity, heat source, fixed temperature, ambient
and **"Losses of a semiconductor"**. The last one is the place of a MOSFET, IGBT or diode of the circuit: choose the part on the right.
Connect it through thermal resistances to the ambient. The connection is the case of the part, and its R_th,jc comes from the library; with
"Directly at the junction" you draw the whole path yourself.

- A semiconductor with a part of the library and without such a symbol stays on the thermal inputs of the project page. The
  antiparallel diode of an IGBT needs a symbol of its own if the IGBT is connected directly at the junction.
- Losses heat the network, probes show its temperatures, for
  example `T(sink)`.
- Wires of the circuit and of the thermal network cannot be connected; "Checks" reports it.
- **Ambient is the ground of the thermal network.** A fixed temperature is like a voltage source against ground: it holds a point at its
  own value, for example a water-cooled plate at 60 °C.
- Heat capacity and heat source have two pins (since 3.17.4). Connect the second one to the ambient to close the circuit. Left
  open, it counts as connected to the ambient. A heat source can also take its heat from another net of the network.

### Thermal network without a circuit (since 3.17.4)

A network that only heat sources heat needs no semiconductor and no circuit. The example "Heat sink warming up" on the start page shows it.

1. Draw heat source, heat capacities, thermal resistances and ambient, and give the nets names with net labels.
2. Press "Simulate" in the schematic editor, or "Calculate" on the project page, with the analysis "Transient". The plot shows all
   temperatures, for example `T(sink)`.
3. If the end time is too short, the app proposes one that reaches the steady state. The maximum step does not matter here.

- The ambient temperature is that of the project. Without a project it is a field next to the end time.
- On the project page, "Thermal" holds the start of the temperatures: ambient, steady state or a temperature of your own.
- The power of a heat source is constant.

### Saturating inductors and voltage-dependent capacitors (since 3.16)

"Enter characteristic" in the properties of an inductor or a capacitor replaces the constant value:

- **Inductor.** Data sheet values (saturation current, the drop there, the inductance that is left), a table over the
  current, or a core of the library with turns and air gap.
- **Capacitor.** The remaining capacitance over the voltage, as data sheets of ceramic capacitors (X7R, X5R) show it, a table of the
  capacitance dq/dv, or of the charge.

The dialog shows the curve. Both work in "Transient" and in "Steady state". The view "EMC" calculates with the value at the
mean current or voltage and says so.

### Thyristors and firing angle

Since 3.17.0 the palette has a thyristor for line-commutated rectifiers. It starts to conduct when it gets a gate pulse at forward
voltage, and stops when its current ends. Start with the examples "Single-phase thyristor bridge" and "Three-phase thyristor bridge".

- **Firing angle α.** It counts from the natural firing instant, at which a diode in the same place would start to conduct. Enter this
  instant per thyristor as an angle after the zero crossing of the line voltage; a three-phase bridge has six of them, 60° apart.
- **"Firing angle from".** In a bridge let all thyristors take the line frequency, the angle and the pulse width of one of them. Then one
  value sets the whole bridge, also for a sweep.
- **Turn-off time t_q.** After its current ends, a real thyristor needs this time before it blocks forward voltage again. The results of a
  run list the shortest time that each one got. If it is too short, Jouleon warns; it does not simulate the failure. A lightly damped
  snubber can ring back through zero: then the time counts to the first forward voltage and comes out short.
- **Losses.** With a part of the library the project calculates the conduction losses from V_T0 and r_T. The library has
  generic example thyristors only.
- **Controller.** An output of the kind "Phase shift, firing angle" is added to the α of the drawing, in periods: 0.25 fires 90° later. Draw
  α = 0 if the script gives the whole angle.
- **Limits.** No reverse recovery, no gate current and no snubber behaviour of its own. SPICE has no common form for a thyristor, so the
  SPICE export of such a circuit is refused.

### Digital controller as a script (since 3.6, project format 14)

The gates of a circuit normally follow a fixed duty cycle. A controller closes the loop: once per
sampling period it reads voltages and currents of the running simulation and sets the duty cycles,
like the interrupt routine of a microcontroller. It works on the desktop, on Android and in the
web demo. Start with the example "Controlled buck 48 V → 12 V with a load step".

- **Add.** "Add a controller" below the simulation settings (schematic editor and project page)
  offers a PI and a PID controller of the output voltage. They are connected to the net `out`,
  the first inductor and the switches of the first PWM. The gains are start values: tune them for
  your converter, or let the assistant design them.
- **Let the assistant design it (since 3.8).** Ask, for example: "Design a PID controller for this
  circuit, 12 V at 10 to 20 A." The assistant reads L, C, the resistances and the switching
  frequency from the circuit. The kernel computes the gains for a buck or boost converter from input
  and output voltage, load, L, C, resistances, switching frequency, sampling period and delay, with a
  phase margin of 60° and a gain margin of 2 (6 dB) unless you ask for others. The assistant
  puts them into the circuit with the usual change card (a controller that is already there keeps
  its script, connections, sampling period and own parameters). The simulation then gives it
  overshoot, undershoot and settling time (into ±1 % of the set point) for every load step; ask for
  them if the answer leaves them out, as the local Qwen2.5 7B did in our trial. Compare the values
  that it passed to the tool with your circuit. The
  design assumes continuous conduction or a synchronous rectifier and small changes: a large load
  step that drives the duty cycle to its limit behaves differently, so look at the simulation. For
  other converters write the gains yourself.
- **Edit script.** The dialog has the script, the measured values (`v(net)`, `v(net, net)`,
  `i(element)`), the duty cycles with the switches they set, the parameters, the sampling period
  and the computation delay. Below it a line says whether the script and the connections are
  right; a mistake is named with its line.
- **The script** is written in [Rhai](https://rhai.rs/book/). `init(p)` returns the start
  state, `control(m, p)` is called at every sample. `m` has the measured values and the time
  `m.t`, `p` the parameters and the sampling period `p.t_s`, `this` keeps the state from sample to
  sample. The result has the duty cycles from 0 to 1; every other number in it is plotted.

  ```rust
  fn init(p) { #{ integral: 0.25 } }

  fn control(m, p) {
      let e = p.v_ref - m.v_out;
      this.integral = clamp(this.integral + p.ki * p.t_s * e, 0.0, 0.9);
      #{ duty: clamp(this.integral + p.kp * e, 0.0, 0.9), error: e }
  }
  ```

- **More than duty cycles (since 3.17, project format 21).** Each output has a kind: duty cycle, switching frequency (Hz), phase shift or firing
  angle (periods, added to the drawn phase), "Switch on or off" (1 or 0, acts at once) or the threshold of a comparator. Templates:
  "Hysteresis controller of the output voltage", "Frequency controller (LLC, CLLC)" and "Phase shift controller (DAB)".
- **Comparators (since 3.17).** A comparator calls the script between the samples, at the instant at which a signal crosses its threshold.
  `m.event` has its name then, and is empty at a sample. The threshold is a fixed value or an output of the script, with a slope if
  you need one (slope compensation of a peak current control). "Delay of comparator and driver" is the time until the
  switches follow. The example "Buck with hysteresis control" shows it: the switching frequency follows from the current band.
- **Junction temperature as a measured value (since 3.17).** The signal `t(S1)` gives the junction temperature of a semiconductor with a
  library part, when the project calculates temperatures over time. Use it, for example, to reduce the current when a part gets hot.
- **Timing.** Without your own values the controller samples once per PWM period, and the new
  duty cycle acts one sampling period later, from the start of a PWM period on. For a half bridge
  choose both switches; the complementary one is on for the rest of the period, less the
  dead time.
- **Results.** The signals `ctrl(…)` in the plot are the samples, the duty cycles and the extra
  numbers of the script. The parameters are fields next to the simulation settings, so the gains
  can be changed without opening the script. Without the tick at "Controller" the circuit runs open loop.
- **Limits.** The controller works in the transient analysis only, and it does not simulate the
  resolution of an ADC or of the PWM (round in the script if you need it). A script has no access
  to files or the network, and it stops with an error if it takes too many steps or keeps too
  much data. In the schematic editor a controller is saved only when the drawing belongs to a
  project.
- **C code.** On the desktop the start page has the card "Controller in C over Python". It saves an
  example to a folder: a C controller, compiled by you, that runs in closed loop with the Python
  package of Jouleon. The app itself does not run C code.

## 16. Magnetics designer

The page "Magnetics" designs the filter inductor of a buck, half bridge, boost, full bridge or
push-pull project. The target inductance of a proposal is preset to the one that gives the project's
ripple ΔI_L.

- **Inputs.** Core from the library ("Core (library)"), material (library or your own Steinmetz
  parameters with μ_r and B_sat(T)), air gap l_g with optional fringing factor ("Fringing
  field (McLyman)"), conductor (round wire, foil or litz), layers and porosity.
- **Real cores and materials.** `example-*` entries have invented values. `magnetics-*` entries come
  from the catalogues of Magnetics: powder toroids of 27 to 165 mm, powder and ferrite E cores, PQ
  cores, the powders Kool Mµ, Kool Mµ MAX, High Flux and XFlux with 26µ and 60µ, and the ferrite R.
  Take a powder material with `-e-` for a powder E core, without it for a toroid, and the ferrite for
  a ferrite core; Jouleon does not check this. The lines below the choice name the limits of the
  data. For powder E cores the calculated inductance is too low, at 26µ by 20 to 33 %.
  The losses are typical values, not the maximum of a datasheet.
- **"Evaluate"** shows L (reluctance model), B̂ and B_dc, the saturation margin at the peak
  current, core loss (iGSE), winding loss (Dowell, or an F_R table from the field page), fill
  factor, current density and the temperature rise ΔT (natural-convection surface model after
  McLyman). Validity notes warn about operating points outside the models' range.
- **"Use in loss balance …"** below the results copies the design to the project's inductor
  (section 7): core volume and cross-section, L, R_dc, the Dowell winding model and the thermal
  resistance ΔT/P of the design point. It shows the changes first and applies them only after you
  confirm. An F_R table or field-solver factor stays, and so does the thermal resistance of an
  inductor on the heat sink. Repeat it after you change the design.
  Two differences can remain. The loss balance keeps the ripple current of the project, L is only
  shown there; when the design has another inductance, a note says so and the core losses differ.
  For litz the loss balance rounds the Dowell layer count (layers · √strands) to an integer, which
  matters only for very few layers and strands.
- **"Calculate proposal"** searches turns and air gap for a target inductance and lists the
  candidates by total loss; "Apply …" shows the changes to the project and applies them only
  after you confirm.
- **"R_ac from 2D field …"** opens the field page; there compute F_R(f) and use "Apply to
  project".

## 17. Load profiles (mode 4)

The page "Load profile" simulates the junction temperatures over a load profile of seconds to
hours (simulation mode 4, thermal long-term simulation). The losses are calculated at every time
step with the current junction temperature.

- **Profile.** A table of time (s) and project parameters (load current, ambient temperature,
  switching frequency, …), step or linear interpolation and a repeat count. CSV import and export
  use `;` as separator and the header `time [s];load_current [A];…` (SI unit in brackets).
  The plot below the table has one pane with its own axis per unit (load current in A,
  ambient temperature in °C, …); zoom and pan move all panes together.
- **"Calculate profile"** shows T_j(t) and P(t) of every semiconductor, T_j,max/T_j,min, the energy
  and a rainflow table of the temperature cycles ΔT_j (ASTM E1049-85), the input for lifetime
  estimates. The run is cancellable; when it finishes, the page scrolls to the results.
- **Own circuits (since 3.16).** The columns are values of the schematic, for example the current of a source, and the ambient
  temperature. Jouleon calculates the circuit at every operating point with the analysis of the project: choose the
  steady state, or a transient that is long enough to settle and has an averaging period. Between the points the
  temperatures follow the heat capacities. A drawn heat sink acts here too.
- The thermal model is the project's thermal setup; a shared heat sink can be given a heat
  capacity. The inductor (section 7) is one more heat source of the profile.

## 18. Optimizer

The page "Optimizer" varies 1 to 4 project parameters within bounds (up to 6 with the surrogate, see
below).

- **"Objective"**: total losses, efficiency or maximum junction temperature; optional
  limits T_j,max and B̂_max (the latter needs a magnetics design, section 16).
- **"Grid evaluation"**: "Add sweep" (or "Axes from the optimizer parameters") and
  **"Calculate sweep"** evaluate a grid (linear or logarithmic) with up to 3 axes, from two axes
  also as a heat map. **"Optimize"** searches the best point (Brent or golden section for one parameter,
  Nelder–Mead with bounds for more; integer parameters such as turns are enumerated).
- **"Apply best point …"** shows every change to the project and applies it only after you
  confirm. The assistant can propose parameter changes with the same dialog
  ("Review proposal …"); it never changes the project by itself.

**Surrogate-assisted optimisation (v2.13.0).** For 1 to 6 parameters (it pays off from 2 on)
a surrogate model can choose where the project is evaluated: a radial-basis-function model
(default) or an ensemble of small neural networks learns the losses from a start sample of
project runs and proposes the next points. The result is always the best point the project
run itself has evaluated, and the model's predictions are shown next to the computed values
as estimates. Available on the optimizer page (below), on the command line (`jouleon optimize
--surrogate [--surrogate-model rbf|mlp] [--max-rounds N] project.jouleon`), for the assistant
with the full tool set and over MCP (`optimize_design` with `surrogate: true`). Method and
limits: [surrogate.md](https://github.com/jouleon/jouleon/blob/main/docs/surrogate.md).

On the optimizer page (desktop and Android):

- Switch on **"Surrogate-assisted (fast)"** above "Optimize". Choose the model ("RBF
  (default)", or "MLP (Burn, slower)") and "Max. rounds" (1 to 20, default 5). With the
  switch on you can add up to 6 parameters; without it the optimizer takes at most 4. The
  1D method and "Max. evaluations" do not apply to the surrogate.
- **"Optimize"** runs it. The progress line shows the phase, the round and the kernel runs
  (one project calculation each) against their upper bound; "Cancel" stops it.
- The result shows the **best kernel point** (its parameters and its computed objective), a
  table of the **kernel-checked points** (round, why the point was chosen, parameters,
  kernel value and the estimate ± σ in italics; the best point has a star; "Show start
  sample" adds the start sample) and a plot of the **estimate with its band ± 2σ** next to
  the kernel value of each checked point. The band ranks candidates; it is not a calibrated
  error bar.
- **"Apply best point …"** applies the best kernel point after you confirm the
  changes. An estimate is never applied.

---

## 19. Sync and versions with Git

Since 3.0 your projects and your own part library can live in a **workspace**: an ordinary Git
repository on your device. Jouleon commits when you save, syncs with a Git host (GitHub, GitLab,
Gitea, your own server) or with a folder on a network drive, and merges changes from other
devices **by meaning**: different parts, studies or parameters merge without asking; only a
value changed differently on both sides is a conflict. There is no Jouleon server, and the app
works offline: commits wait and go out later. The workspace is optional; without one Jouleon
works as before. Desktop (Windows, Linux) and Android; the web demo has no Git.

What is in a workspace: `projects/<name>.jouleon` (one file per project), `library/parts/`
(one file per part of your own library) and `jouleon-workspace.json`. Results are never
committed; they are recalculated after a sync. One file may have at most 100 MB. File layout:
[project-format.md, "Git workspaces"](https://github.com/jouleon/jouleon/blob/main/docs/project-format.md#git-workspaces).

### Create, clone or connect a workspace

"Settings" → **"Workspace (Git)"**:

1. Enter **"Name (author)"** and **"E-mail (author)"**; they go into every commit.
2. Choose the sync mode, **"Automatic"** or **"Manual"** (below).
3. Then one of:
   - **"Create workspace"**: a new, empty workspace with the name you enter. Your current own
     part library is copied into it (one file per part) as the second commit.
   - **"Clone"**: an existing workspace from its "Remote URL (https or folder)", e.g. the one
     you created on your other device.
   - **"Open existing folder"** (desktop): a workspace that is already on this computer.

   On the desktop "Choose the folder" asks where the workspace goes; otherwise it goes to
   `workspaces/<name>` in Jouleon's data folder (on Android always there, section 13).
4. A new workspace has no remote yet. Create an **empty** repository on your Git host (or an
   empty folder on a network drive), paste its address into "Remote URL (https or folder)" and
   press **"Connect"**. Jouleon pushes the workspace there.

While a workspace is active, **File › Save** of a new project writes it to
`projects/<name>.jouleon` in the workspace, and **File › "Workspace projects…"** lists the
workspace's projects (also on Android, where the file dialog cannot reach the app's folder).
Parts you save with the datasheet import go to the workspace's library. **"Disconnect"** makes
Jouleon forget the workspace; its folder stays on the disk.

### Sign-in

A remote on a Git host needs a sign-in to push (and to clone a private repository); a remote in
a folder needs none ("Local remote: no sign-in needed."). The card shows "Signed in at
github.com." or "Not signed in at …". A server of your own needs an `https://` address for the
sign-in; over plain `http://` Jouleon sends no credentials, except to this computer.

- **"Sign in with a token"**: for any host. Enter the host (e.g. `gitlab.com`), optionally your
  user name, and a **personal access token** with read and write access to the repository
  (GitHub: fine-grained token with "Contents: read and write", plus "Pull requests: read and
  write" to create pull requests from Jouleon, or a classic token with the `repo` scope).
- **"Sign in with GitHub"** (remotes on github.com): Jouleon shows a code; press "Open page",
  enter the code on github.com and allow access. You never type your password into Jouleon.
- **"Sign out"** removes the sign-in of that host.

The token is kept only in the operating system's key store (table in section 13), never in the
workspace or in Jouleon's settings files.

To **clone a private repository on a device that has no sign-in yet**, just press "Clone":
when the host asks for a sign-in, Jouleon opens "Sign in with GitHub" (github.com) or the token
dialog (other hosts) and then clones.

### Automatic and manual sync

- **"Automatic"** (default): every save is a commit with a generated message (for example
  "Buck 48→12 V: f_sw 200 kHz → 250 kHz"); Jouleon syncs when it starts, before a workspace
  project opens and a few seconds after the last save. "Sync now" syncs at once.
- **"Manual"**: nothing is committed by itself. The workspace screen lists your local changes;
  write a "Commit message" and press **"Commit and sync"**.

A sync commits open changes, fetches, merges by meaning and pushes. If a project that is open
changes through a sync, Jouleon shows its new state.

### Status in the sidebar

With an active workspace the sidebar shows, at the bottom, the sync status and the branch, e.g. "Synced · main":

| Status | Meaning |
|--------|---------|
| "Syncing" | a sync is running |
| "Synced" | everything is committed and on the remote |
| "Changes pending" | uncommitted changes or commits not pushed yet |
| "Offline" | the remote cannot be reached; commits stay local and go out later |
| "Sign-in needed" | the remote asks for a sign-in ("Settings" → "Workspace (Git)") |
| "Conflict" | a merge waits for your choices |
| "Sync failed" | another error; the workspace screen shows it |

Tap the status to open the **workspace screen** (also "Open workspace" on the settings card); with
a conflict it opens the conflict dialog. The screen has the tabs "Changes", "Branches",
"History", "Versions" and "Team library". "Changes" shows the branch, the remote, how many
commits wait to be pushed and pulled, and the local changes; **"Discard changes"** throws away
all uncommitted changes after a question.

### Conflicts

When the same value was changed differently on two devices (or two branches), **"Resolve
conflicts"** lists each such value with "Common state", "Mine" and "Theirs" (with units). Choose
per value, or for all values with **"All mine"** / **"All theirs"**, or per file:

- **"My file"** / **"Their file"**: keep one version of the whole file;
- **"Both as copies"**: keep yours and add theirs next to it (a project as
  `<name>-theirs.jouleon` named "… (theirs)", a part with the id `<id>-theirs`).

"Apply" merges with your choices. Some files can only be chosen as a whole (the dialog says
why). Cancelling changes nothing on disk; the conflict waits until you resolve it.

If a sync changes the file of the open project while you have unsaved edits, **"Save"** merges both.
Only when the same value was changed on both sides, Jouleon asks whether to **"Keep mine"** or
**"Take theirs"**; "Cancel" writes nothing.

### Release a version

Tab **"Versions"**, choose "Project" (the open project) or "Library", then **"Release
version"**: the dialog suggests the next version numbers after "Last version: …", takes a
"Version number (X.Y.Z)" and "Release notes", and shows the tag it creates:
`project/<name>/vX.Y.Z` for a project, `library/vX.Y.Z` for the library. The tag is pushed to
the remote; offline it stays local ("… created locally but not pushed") and goes out with a later
sync. A version is never changed afterwards; release a new one instead.

With a remote on github.com and a stored sign-in the dialog also offers **"Create a release on
GitHub"** (off by default): Jouleon creates the GitHub
release for the pushed tag with your notes, attaches the project file and, except for own
circuits, the PDF report of that version, and opens its page. Everyone who can see the
repository can see the release. If the tag could not be pushed, no GitHub release is made.

### Versions list and compare

The "Versions" tab lists the released versions of the project or the library with their date
and release notes.

- **"Open read-only in the editor"** (projects, the eye symbol) opens the version in the project
  editor as "Version X.Y.Z (read-only)": the input is locked, "Calculate" works.
  **"Edit as copy"** makes it an unsaved project that you can change and save under a new name;
  **"Back to current state"** opens the project's own file again.
- **"Compare"** chooses "From" and "To" (a version or "Current state") and shows every changed
  value with "Before" and "After" (files added or removed are marked). For a project
  **"Calculate both versions"** then shows the results side by side: total losses, efficiency,
  heat-sink and inductor values, and the losses and T_j of every device; differing results are
  highlighted. Own circuits are not compared there: open each version and calculate it.

### Team library

A team library is a workspace of its own whose library your team releases with tags
(`library/vX.Y.Z`). Tab **"Team library"** → **"Pin library"**: a "Short name", its "Remote URL"
and the "Tag (e.g. library/v1.0.0)". Its parts then appear in the part pickers next to your own
(read-only; your own part wins if the ids are equal), and every device that syncs the workspace
uses the same pinned version. When the team releases a newer tag, the entry shows "Newer version
available: …" and **"Update"** moves the pin; "Edit" and "Remove" change or drop it. Offline the
cached copy is used.

The pins are part of the workspace, so a sync can bring a library that somebody else pinned. If it
is on another server than the workspace, or in a folder, Jouleon contacts it only after you chose
**"Load library"** in this tab; until then its parts are missing and the status shows "Team
library not loaded". The choice counts for this
device. A library on another server has its own sign-in ("Sign in to …" on its card); the sign-in
of the workspace is used only for libraries on the same server. Enter addresses without a user
name or password.

### Branches

Tab **"Branches"**: **"New branch"** creates a branch from the current state; each branch is
marked "Local only", "Also on the remote" or "Only on the remote".

- **"Switch"** changes to another branch. With uncommitted changes Jouleon first asks to commit
  or discard them.
- **"Merge into …"** merges another branch into the current one, by meaning, with the same
  conflict dialog as a sync.
- **"Delete"** deletes the local branch only; merged or pushed commits stay.
- **"Open pull request"**: with a remote on github.com and a stored sign-in Jouleon asks for a
  title and a description and creates the pull request ("Create"), then opens its page; the
  branch must be on the remote already. "Open in browser", and every other host (GitLab, Gitea,
  or GitHub without a sign-in), opens the compare page instead. Other remotes have no such page.

Rebase, cherry-pick and force-push are not in the app on purpose; the workspace is a normal Git
repository, so you can use any Git tool on it.

### History and restore

Tab **"History"**: the commits of the "Whole workspace", of the "Open project" or of one part,
each with author, time and the readable changes ("study.operating_point.f_sw: 200 kHz →
250 kHz"). **"Restore this state"** sets a file back to its state at that commit as a **new**
commit; the history stays.

### Command-line Git

The workspace's `.gitattributes` names Jouleon's merge for project, library and manifest files.
If you also merge with the `git` command line, register it once per clone, with the command-line
program `jouleon` on the `PATH` (built from the
[umbrella repository](https://github.com/jouleon/jouleon) with
`cargo build --release -p jouleon-cli`):

```bash
git config merge.jouleon.name "Jouleon merge by meaning"
git config merge.jouleon.driver "jouleon merge %O %A %B --path %P"
```

A true conflict leaves your file unchanged and Git marks it as conflicted. `jouleon diff
old.jouleon new.jouleon` prints the readable changes between two files.

### Android and the web demo

- **Android:** besides the syncs while Jouleon is open, **"Sync in the background"** (automatic
  mode, off by default) fetches and pushes about every hour while the app is not on the screen, if
  there is a network and the battery is not low. Android decides the exact time and may delay it.
  It never commits open changes and never decides a conflict; both wait until you open the app,
  and with unsaved edits in the editor it does not run. The workspace lives in the app's own
  storage; open its projects with File › "Workspace projects…". Uninstalling the app deletes
  this folder, so sync before you uninstall.
- **Web demo:** no Git and no workspace (the browser has no file system); use download and
  upload of `.jouleon` files.

---

<a id="20-assistant-layout-with-side-tabs"></a>

## 20. Conversation, side tabs and commands

The window has three parts (option in 3.3.0, default in 3.4.0, the only layout since 3.5.0; the
classic navigation rail is gone, and so is the choice of pages under "Settings").

**Sidebar (left).** New project, open, the recently opened projects, the saved conversations, and
at the bottom the sync state, help and settings. The button at the top reduces it to its icons;
below 1200 px window width it is always reduced.

**Conversation (middle).** At first the start page with the examples. After that it lists what
happened: opened projects, commands, changes, a card with the main numbers of every calculation
(total losses, the highest junction temperature, efficiency) and, with the assistant switched on,
your questions and its answers. Older cards keep their numbers, so two variants can be compared
at a glance; "Show results" on the last card leads to the full results. File, undo and redo are in
the menu button at the top.

The assistant is **not needed**: without it everything works in the tabs and with commands.

**Tabs (right).** Every page is a tab, one tab per page. "+" (Ctrl+T) lists all of them.

- A new or opened project shows its inputs, an own circuit its schematic, and "Calculate" shows
  the results. While you are typing in a tab, the new one stays in the background and gets a dot.
- "Schematic" and "Plot" open as tabs with every project, behind the shown one (since 3.7.0). To
  have them only when you ask for them, switch off "Settings" → "Open schematic and plot with every
  project" (not in the web demo, which has no settings). The analytic mode has no curves; the plot
  says so.
- A tab you closed does not open by itself again, until you open it with "+" or with the card in
  the conversation. Closing a tab loses nothing, not even a half-checked datasheet.
- Drag a tab to move it. The right mouse button (or a long press) offers "Close", "Close others"
  and "Close to the right"; the middle mouse button closes.
- The arrows at the right end give the tabs the whole window and take it back. Drag the divider to
  change the width, double-click it for the automatic width.
- The open tabs are remembered for each saved project on this device.
- A page with several sections has an outline at its right edge (since 3.10.1): one short mark per
  heading. Point at the marks to see the titles and click one to jump there; Tab reaches the outline
  after the page, Enter opens it, Esc closes it. On a phone or tablet the marks show while you
  scroll; tap them to open the titles. The 2D field and the measurement chain have the outline only
  when the page is narrow and shows one column. Schematic, plot, switching edges and versions have
  none.

| Key | Action |
|-----|--------|
| Ctrl+T | menu with all pages |
| Ctrl+W | close the shown tab |
| Ctrl+Tab, Ctrl+Shift+Tab | next, previous tab |
| Ctrl+Shift+A | to the input line of the conversation |
| F1 | help for the shown page, as a tab |
| Ctrl+N, O, S, Shift+S | project: new, open, save, save as |
| Ctrl+Z, Ctrl+Y, Ctrl+Enter | undo, redo, calculate, while "Project" or "Results" is shown; in the input line, undo and redo are for its text |

A window narrower than 840 px shows one column at a time: the button with the number of open tabs
leads to the tabs, the speech bubble back to the conversation. In the Android app the conversation
opens from the floating button instead, see [section 1](#1-install). On a phone the
sidebar is behind the menu button at the top left. In the web demo the browser keeps Ctrl+T, Ctrl+W,
Ctrl+Tab and Ctrl+N for itself.

### Commands

The input line understands commands in English and German, also while the assistant is off. While
you type, a list shows how the line can go on: arrow keys and Enter, Tab or a click take an entry.

| Command | What it does |
|---------|--------------|
| `f_sw 400k`, `i_out = 30`, `Switching frequency 400 kHz` | changes one value of the open project and calculates |
| `/new buck v_in=48 v_out=12` (`/neu`) | new project from a template, with values if you like |
| `/open buck-inductor`, `/open 1` (`/öffnen`) | opens an example, or a project of the recent list by its number |
| `/calc` (`/rechnen`) | calculates |
| `/show plot` (`/zeige`) | opens a page as a tab |
| `/plot v(out), i(L1)` | shows waveforms of the last run (not in the analytic mode, which has none) |
| `/undo` (`/zurück`) | takes back the last change made by a command or the assistant and calculates again |
| `/report` (`/bericht`), `/help` (`/hilfe`) | opens the report or the help |

Values take the usual prefixes (`400k`, `10u`, `1.5m`) and units (`400 kHz`). If a command cannot
be carried out, the reason stands under it and nothing has changed. If only the calculation after a
change fails, the new value stays; `/undo` takes it back.

### What the assistant may do

The assistant uses the same actions as the commands. They all show in the conversation, written by
the app from what it did and not by the model:

- **It asks before it changes the project.** A card lists every value, old and new; "Apply and
  calculate" or "Discard" decides. Under the input line you can switch this to "Changes: apply
  directly"; the card then is a receipt.
- **"Take back"** on the last card restores the values from before, as long as you have not edited
  the project yourself since then.
- A project with unsaved changes is never replaced without the usual question. A released version
  from Git stays read-only.
- It has no action to save or delete files, to publish versions, to sync or to change settings,
  consent or keys.

### Saved conversations

Each project has its own conversation; opening the project brings it back. "New conversation" at
the top starts an empty one, the old one stays in the sidebar. Click one there to continue it with
its project. The bin deletes a conversation, and "Settings" → "Conversations" lists all of them
with "Delete all". The last 100 are kept.

Conversations are stored on this device only (section 13), not in the project file and not in the
Git workspace. If you continue one with the cloud backend, its text is sent again; answers that
a local model gave are left out.
