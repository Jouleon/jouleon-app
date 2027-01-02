// The colours of the app: light and dark from the seed colour, and "Future", the palette of the
// Android app Jouleon Simple Schematic (jouleon-android, `ui/theme/Theme.kt`).
import 'package:material_ui/material_ui.dart';

import 'widgets/line_plot.dart' show PlotColors;

/// The one input field style of the app: the underlined field of the project page, for text
/// fields and for the menus with a text field ([DropdownMenu], which is outlined by default).
/// Widgets do not set their own border.
const InputDecorationTheme jouleonInputDecoration = InputDecorationTheme(
  border: UnderlineInputBorder(),
);

/// Light or dark theme of the app. [fontFamilyFallback]: font families tried for glyphs that the
/// default font lacks.
ThemeData jouleonTheme(
  Brightness brightness,
  List<String>? fontFamilyFallback,
) => _theme(
  ColorScheme.fromSeed(seedColor: Colors.deepOrange, brightness: brightness),
  fontFamilyFallback,
);

/// The theme "Future": slate navy, amber gold and ivory, always dark.
ThemeData futureTheme(
  List<String>? fontFamilyFallback,
) => _theme(futureColorScheme, fontFamilyFallback).copyWith(
  extensions: const [
    // TextPrimary: no curve has this colour.
    PlotColors(futurePlotPalette, cursorB: Color(0xFFF5F1E6)),
  ],
  // The chosen segment is filled with gold, as the tabs of jouleon-android are.
  segmentedButtonTheme: SegmentedButtonThemeData(
    style: SegmentedButton.styleFrom(
      selectedBackgroundColor: futureColorScheme.primary,
      selectedForegroundColor: futureColorScheme.onPrimary,
    ),
  ),
);

ThemeData _theme(ColorScheme scheme, List<String>? fontFamilyFallback) =>
    ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      fontFamilyFallback: fontFamilyFallback,
      inputDecorationTheme: jouleonInputDecoration,
      dropdownMenuTheme: const DropdownMenuThemeData(
        inputDecorationTheme: jouleonInputDecoration,
      ),
    );

/// Colours of "Future". The names in the comments are those of `CyberPalette` in jouleon-android;
/// a colour without a name fills a role that jouleon-android does not use.
const ColorScheme futureColorScheme = ColorScheme(
  brightness: Brightness.dark,
  primary: Color(0xFFD0A14D), // NeonCyan (amber gold of the logo)
  onPrimary: Color(0xFF141926), // VoidBg
  primaryContainer: Color(0xFF4A3D22),
  onPrimaryContainer: Color(0xFFF3DDB0),
  secondary: Color(0xFF56B4E9), // WireBlue
  onSecondary: Color(0xFF141926), // VoidBg
  secondaryContainer: Color(0xFF394664), // GridMajor
  onSecondaryContainer: Color(0xFFF5F1E6), // TextPrimary
  // jouleon-android has MatrixEmerald here. This app shows notices and warnings in this role, which
  // must not be green.
  tertiary: Color(0xFFE86A33), // NeonMagenta (deep orange)
  onTertiary: Color(0xFF141926), // VoidBg
  tertiaryContainer: Color(0xFF5A331F),
  onTertiaryContainer: Color(0xFFFFDCCB),
  // Lighter and pinker than ErrorRed (#E5534B), which is too dark for the error texts on cards and
  // dialogs and too close to the orange of the notices.
  error: Color(0xFFFF7A85),
  onError: Color(0xFF141926), // VoidBg
  errorContainer: Color(0xFF5A2322),
  onErrorContainer: Color(0xFFFFD9D5),
  surface: Color(0xFF141926), // VoidBg
  onSurface: Color(0xFFF5F1E6), // TextPrimary
  onSurfaceVariant: Color(0xFFA6B1C9), // TextSecondary
  surfaceDim: Color(0xFF141926), // VoidBg
  surfaceBright: Color(0xFF394664), // GridMajor
  surfaceContainerLowest: Color(0xFF0F131D),
  surfaceContainerLow: Color(0xFF1C2233), // PanelSurface
  surfaceContainer: Color(0xFF1C2233), // PanelSurface
  surfaceContainerHigh: Color(0xFF242B3E),
  surfaceContainerHighest: Color(0xFF2C3449), // PanelElevated
  // Lighter than BorderGlow (#425172): switches, line numbers and points of charts are drawn in it.
  outline: Color(0xFF7885A1),
  outlineVariant: Color(0xFF394664), // GridMajor
  inverseSurface: Color(0xFFF5F1E6), // TextPrimary
  onInverseSurface: Color(0xFF141926), // VoidBg
  inversePrimary: Color(0xFF7A5A1E),
  surfaceTint: Color(0xFFD0A14D), // NeonCyan
);

/// Series colours of the plots in "Future": `TraceColors` of jouleon-android, then more light
/// colours, because jouleon-android has only five and some plots here have up to twelve curves.
/// The positions have the meaning of those in `plotPalette` (position 10 is the grey of reference
/// lines).
const List<Color> futurePlotPalette = [
  Color(0xFF56B4E9),
  Color(0xFFD0A14D),
  Color(0xFF009E73),
  Color(0xFFCC79A7),
  Color(0xFFE86A33),
  Color(0xFFF0E442),
  Color(0xFFB39DDB),
  Color(0xFFA5D66F),
  Color(0xFF8CE0D6),
  Color(0xFFFF9E8A),
  Color(0xFFA6B1C9),
  Color(0xFFFF79B0),
];
