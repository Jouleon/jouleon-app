// Window-size classes for responsive layout (Material 3 breakpoints), in one place.
//
// Layout follows the available width only; feature availability (MCP server, model files)
// follows the platform (`platform.dart`).
import 'package:material_ui/material_ui.dart';

/// Below this window width (logical pixels) the app uses the phone layout: bottom navigation
/// bar, full-screen assistant, input and results of the project in tabs.
const compactWidth = 600.0;

/// From this window width (logical pixels) on the app uses the full desktop layout: side by
/// side panes and the assistant as a side panel. Between [compactWidth] and this width the
/// navigation rail stays, but panes are stacked or tabbed.
const expandedWidth = 840.0;

/// Material window-size class of a width.
enum WindowSize { compact, medium, expanded }

/// Window-size class of a width in logical pixels.
WindowSize windowSizeFor(double width) => width < compactWidth
    ? WindowSize.compact
    : width < expandedWidth
    ? WindowSize.medium
    : WindowSize.expanded;

/// Window-size class of the window that [context] is shown in.
WindowSize windowSizeOf(BuildContext context) =>
    windowSizeFor(MediaQuery.sizeOf(context).width);

/// `true` if [context] is shown in a phone-sized window (narrower than [compactWidth]).
bool isCompact(BuildContext context) =>
    windowSizeOf(context) == WindowSize.compact;

/// `true` if [context] has room for the desktop layout (at least [expandedWidth] wide).
bool isExpanded(BuildContext context) =>
    windowSizeOf(context) == WindowSize.expanded;
