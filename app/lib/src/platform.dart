// Platform checks for features that exist on desktop only (e.g. the hosted MCP server).
import 'package:flutter/foundation.dart';

/// `true` on Linux, macOS and Windows. Uses [defaultTargetPlatform], so widget tests can
/// switch it with `debugDefaultTargetPlatformOverride`.
bool get isDesktopPlatform => switch (defaultTargetPlatform) {
  TargetPlatform.linux ||
  TargetPlatform.macOS ||
  TargetPlatform.windows => true,
  _ => false,
};
