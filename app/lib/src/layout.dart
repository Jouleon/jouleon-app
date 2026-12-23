// Window-size classes for responsive layout (Material 3 breakpoints), in one place.
//
// Layout follows the available width only: the width of the surrounding [Pane] (a side tab), or of the window for a page that fills it; feature availability (MCP server, model files)
// follows the platform (`platform.dart`).
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Below this width (logical pixels) pages use their phone layout, and the app shell shows the
/// conversation or one tab at a time, with the sidebar as a drawer.
const compactWidth = 600.0;

/// From this width (logical pixels) on there is room for panes side by side, and in the app
/// shell for the conversation next to the tabs. Between [compactWidth] and this width panes are
/// stacked or tabbed.
const expandedWidth = 840.0;

/// Material window-size class of a width.
enum WindowSize { compact, medium, expanded }

/// Window-size class of a width in logical pixels.
WindowSize windowSizeFor(double width) => width < compactWidth
    ? WindowSize.compact
    : width < expandedWidth
    ? WindowSize.medium
    : WindowSize.expanded;

/// A part of the window that shows a page, e.g. a side tab: pages
/// inside lay themselves out by the width of the pane, not of the window. Dialogs and pushed
/// pages are outside of it and follow the window.
class Pane extends StatelessWidget {
  const Pane({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) => _PaneWidth(width: c.maxWidth, child: child),
  );
}

class _PaneWidth extends InheritedWidget {
  const _PaneWidth({required this.width, required super.child});

  /// Width of the pane in logical pixels.
  final double width;

  @override
  bool updateShouldNotify(_PaneWidth old) => old.width != width;
}

/// `true` if [context] is inside a [Pane]: the pane's tab names the page, so the page shows no
/// title of its own.
bool isInPane(BuildContext context) =>
    context.dependOnInheritedWidgetOfExactType<_PaneWidth>() != null;

/// Width in logical pixels that the page of [context] has: its [Pane], or the window.
double layoutWidthOf(BuildContext context) =>
    context.dependOnInheritedWidgetOfExactType<_PaneWidth>()?.width ??
    MediaQuery.sizeOf(context).width;

/// `true` on a phone: a mobile system with a window whose shorter side is below
/// [compactWidth], also in landscape.
bool isPhone(BuildContext context) => switch (defaultTargetPlatform) {
  TargetPlatform.android ||
  TargetPlatform.iOS => MediaQuery.sizeOf(context).shortestSide < compactWidth,
  _ => false,
};

/// Window-size class of the [Pane] (or, outside of one, the window) that [context] is shown in.
WindowSize windowSizeOf(BuildContext context) =>
    windowSizeFor(layoutWidthOf(context));

/// `true` if [context] is shown phone-sized (narrower than [compactWidth]).
bool isCompact(BuildContext context) =>
    windowSizeOf(context) == WindowSize.compact;

/// `true` if [context] has room for the desktop layout (at least [expandedWidth] wide).
bool isExpanded(BuildContext context) =>
    windowSizeOf(context) == WindowSize.expanded;
