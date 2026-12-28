# Glossary German ↔ English

Use these translations in the ARB files, the help texts and the report. One term, one
translation: if a text needs a term that is not here, add it (alphabetical within a group).
Quantity symbols (`T_j`, `R_th`, `V_DS`, `f_sw`, …) are not translated.

## Losses and thermal

| Deutsch | English | Note |
|---|---|---|
| Verlustleistung | power loss | the power, in W; "Verlust" alone: loss |
| Verlustbilanz | loss balance | table of all loss contributions |
| Leitverluste | conduction losses | |
| Schaltverluste | switching losses | |
| Einschaltverlust(energie) | turn-on loss (energy) | `E_on` |
| Ausschaltverlust(energie) | turn-off loss (energy) | `E_off` |
| Sperrverzögerungsverluste | reverse-recovery losses | `E_rr`, `Q_rr` |
| Totzeitverluste | dead-time losses | |
| Treiberverluste / Gate-Treiberverluste | gate-drive losses | |
| Kernverluste | core losses | magnetics |
| Wicklungsverluste | winding losses | |
| Kupferverluste | copper losses | |
| Wirkungsgrad | efficiency | |
| Sperrschicht(temperatur) | junction (temperature) | `T_j` |
| Gehäusetemperatur | case temperature | `T_c` |
| Kühlkörper | heat sink | |
| Umgebungstemperatur | ambient temperature | `T_amb` |
| Wärmewiderstand | thermal resistance | `R_th`, K/W |
| Wärmeimpedanz | thermal impedance | `Z_th` |
| Wärmekapazität | thermal capacitance | `C_th`, J/K; "heat capacity" for a material |
| Wärmeleitpaste / Wärmeleitmaterial | thermal interface material (TIM) | |
| Foster-/Cauer-Netzwerk | Foster / Cauer network | thermal RC model |
| thermisches Ersatzschaltbild | thermal equivalent circuit | |
| Eigenerwärmung | self-heating | |
| eingeschwungen | steady state | |

## Circuit and simulation

| Deutsch | English | Note |
|---|---|---|
| Arbeitspunkt | operating point | |
| Schaltplan | schematic | the editor; not "circuit diagram" |
| Schaltung | circuit | |
| Bauteil | part | "component" only for library entries of a type (see below) |
| Bauteilbibliothek | part library | |
| Vorlage | template | e.g. a circuit template |
| Beispiel | example | |
| Netz / Netzname | net / net name | |
| Masse | ground | |
| Leitung | wire | in the schematic |
| Messpunkt | probe | |
| Feldsonde | field probe | point read-out of a 2D field result (potential, field vector) |
| OPV (Operationsverstärker) | op-amp (operational amplifier) | |
| spannungsgesteuerte Spannungsquelle (VCVS) | voltage-controlled voltage source (VCVS) | |
| spannungsgesteuerte Stromquelle (VCCS) | voltage-controlled current source (VCCS) | |
| Steilheit | transconductance | g_m |
| Spannungsquelle / Stromquelle | voltage source / current source | |
| Last / Lastprofil | load / load profile (mission profile) | |
| Tiefsetzsteller (Buck) | buck converter | the German name is "Tiefsetzsteller"; the app shows "Buck" |
| Halbbrücke | half bridge | |
| Vollbrücke | full bridge | |
| Gleichrichter | rectifier | |
| Wechselrichter | inverter | |
| Schaltfrequenz | switching frequency | `f_sw` |
| Tastverhältnis | duty cycle | `D` |
| Welligkeit / Stromwelligkeit | ripple / current ripple | |
| Ausgangswelligkeit | output ripple | voltage, peak to peak |
| Ersatzserienwiderstand (ESR) | equivalent series resistance (ESR) | |
| Randfeld (am Luftspalt) | fringing (field) | "Streufluss" is leakage flux |
| Lückbetrieb (DCM) / kontinuierlicher Betrieb (CCM) | discontinuous / continuous conduction mode | |
| Totzeit | dead time | |
| Schaltzyklus | switching cycle | simulation mode |
| Zeitverlauf / Kurvenform | waveform | |
| Parameter-Sweep | parameter sweep | |
| Rechenzeit | computation time | wall-clock time of a run; "simulierte Zeit" (simulated time) is the model time |
| Optimierer | optimizer | |

## Semiconductors and parts

| Deutsch | English | Note |
|---|---|---|
| Leistungshalbleiter | power semiconductor | |
| Schalter | switch | |
| Diode | diode | |
| Freilaufdiode | freewheeling diode | |
| Durchlasswiderstand | on-resistance | `R_DS(on)` |
| Durchlassspannung | forward voltage | `V_F` |
| Sperrspannung | blocking voltage / reverse voltage | pick by context |
| Gate / Drain / Source | gate / drain / source | not translated |
| Datenblatt | datasheet | |
| Datenblatt-Import | datasheet import | |
| Eigene Bibliothek | user library | |

## Magnetics and fields

| Deutsch | English | Note |
|---|---|---|
| Magnetik | magnetics | the designer |
| Induktivität / Drossel | inductance / inductor (choke) | "Spule" is a coil in a field model |
| Transformator / Übertrager | transformer | |
| Kern | core | |
| Wicklung / Windung | winding / turn | |
| Windungszahl | number of turns | `N` |
| Luftspalt | air gap | |
| Sättigung | saturation | |
| Flussdichte | flux density | `B` |
| Streuinduktivität | leakage inductance | |
| Skin-Effekt / Proximity-Effekt | skin effect / proximity effect | |
| Feld 2D | Field 2D | 2D field solver |
| Geometrie / Netz (FEM) | geometry / mesh | "Netz" in a schematic is "net" |
| Randbedingung | boundary condition | |
| Feldstärke | field strength | |

## Application

| Deutsch | English | Note |
|---|---|---|
| Projekt | project | |
| Einstellungen | settings | |
| Assistent | assistant | the AI assistant |
| Werkzeug (des Assistenten) | tool | |
| Bericht / Bericht exportieren | report / export report | |
| Hilfe | help | |
| Berechnen | calculate | the button; "simulate" only for the time-domain run |
| Abbrechen | cancel | |
| Speichern / Speichern unter | save / save as | |
| Öffnen | open | |
| Neu | new | |
| Warnung / Hinweis / Fehler | warning / note / error | |
| Eingabe / Ergebnis | input / result | |

## Field 2D, magnetics, optimizer, load profile

| Deutsch | English | Note |
|---|---|---|
| Vorlage (Feld 2D) | template | e.g. round wire, busbar, microstrip |
| Runddraht / Rohrleiter / Doppelleitung | round wire / tubular conductor / two-wire line | |
| Folienwicklung | foil winding | |
| Stromschiene | busbar | |
| Koaxialleitung / Mikrostreifen | coaxial line / microstrip | |
| Rückleiter | return conductor | `r_R` (transient: `r_o1`, `r_o2` inside, outside) |
| Netzfeinheit / Verfeinerung | mesh fineness / refinement | |
| Feldbild | field map | the coloured triangle image |
| Feldlinien / Äquipotentiallinien / Isothermen | field lines / equipotential lines / isotherms | contour lines |
| Stromverdrängung | current displacement | skin and proximity effect together |
| Eindringtiefe | skin depth | |
| Wärmeleitung (F6) | heat conduction | |
| Wärmequelle | heat source | |
| Wärmeübergangskoeffizient | heat transfer coefficient | `h` |
| Kapazitätsbelag / Induktivitätsbelag | capacitance / inductance per length | `C'`, `L'` |
| Luftbox | air box | |
| Hohlraum | void | shape without material |
| Randfeld | fringing field | air gap, McLyman |
| Randbedingung | boundary condition | |
| Sättigungsreserve | saturation margin | |
| Lagen (Wicklung) | layers | |
| Litze | litz wire | |
| Auslegung / Entwurf (Drossel) | design | |
| Rasterauswertung | grid evaluation | optimizer |
| Strafgewicht | penalty weight | |
| Surrogat-gestützt / Surrogatmodell | surrogate-assisted / surrogate model | optimizer (v2.13.0) |
| Kernel-Lauf / Kernel-Wert | kernel run / kernel value | one project calculation and its result; the only numbers that count |
| Schätzung | estimate | the surrogate's prediction, never a result |
| Startstichprobe | start sample | Latin hypercube of the surrogate run |
| Runde | round | fit, search and kernel check of the surrogate run |
| Unsicherheit | uncertainty | σ of an estimate |
| Zeitreihe / Lastprofil | time series / load profile | |
| Rainflow-Zyklen | rainflow cycles | |
| Messkette | measurement chain | sensor plus converter (v2.14.0) |
| Sensor / Empfindlichkeit | sensor / sensitivity | S in V per input unit |
| Wandler (ADC) | converter (ADC) | analogue-to-digital converter |
| Sinc-Filter | sinc filter | sinc^N decimation filter of a delta-sigma converter |
| Dezimation / Datenrate | decimation / data rate | f_data, output samples per second |
| Abtast-Halte-Glied | sample and hold | sinc order 0 |
| Quantisierungsrauschen | quantisation noise | LSB/√12 |
| Gruppenlaufzeit | group delay | |
| Rauschbandbreite / Rauschdichte | noise bandwidth / noise density | |
| Faltung (Aliasing) / erscheint bei | aliasing / appears at | frequency of a tone after decimation |
| Ausgangsschiene | output rail | |
| Startwert (Rauschen) | seed | of the noise generator |
| Schaltflanke | switching edge | one turn-on or turn-off of a switch |
| Doppelpuls-Test | double-pulse test | |
| Streuinduktivität / Kommutierungsschleife | stray inductance / commutation loop | |
| Nachschwingen | ringing | after the edge |
| Sperrverzögerung / Erholungsenergie | reverse recovery / recovery energy | E_rec |
| Übertragungskennlinie | transfer characteristic | I_D over V_GS |
| Netznachbildung | artificial network (LISN) | CISPR term; not "Netzwerk" |
| Störspannung | conducted disturbance voltage | in dBµV (RMS) |
| Störspannungsspektrum / Spektrallinie | spectrum / spectral line | |
| Gleichtakt / Gegentakt | common mode / differential mode | (V1 + V2)/2 and (V1 − V2)/2 |
| Quasi-Spitze / Mittelwert | quasi-peak / average | detectors of the receiver |
| Grenzwert / Abstand | limit / margin | a negative margin is above the limit |
| Gleichtaktdrossel | common-mode choke | |
| Einfügungsdämpfung | insertion loss | in dB |
| Ausgangsimpedanz | output impedance | of the filter, seen by the converter |
| Dämpfungszweig | damping branch | resistor and capacitor in series |
| Ableitstrom | leakage current | through the Y capacitors to earth |
| Stufe (Filter) | stage | one LC section |
| Permeabilität | permeability | µ′ and µ″ over the frequency |
