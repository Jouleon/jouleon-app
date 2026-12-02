// Helpers for widget tests that check whole screens at a given window size.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Sets the test window to [size] logical pixels at 1x and resets it after the test.
void setWindowSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Fails if a framework error (a RenderFlex overflow, a build or layout exception) was raised
/// since the last call. Use it after each `pump` of a screen: a `takeException` clears it.
void expectNoFrameworkError(WidgetTester tester, {String reason = ''}) {
  expect(tester.takeException(), isNull, reason: reason);
}

/// `true` if the centre of [finder] lies inside the test window (logical pixels). A widget
/// clipped by the window cannot be tapped; `tap` only warns about it.
bool isOnScreen(WidgetTester tester, Finder finder) {
  final centre = tester.getCenter(finder);
  final view = tester.view.physicalSize / tester.view.devicePixelRatio;
  return centre.dx >= 0 &&
      centre.dy >= 0 &&
      centre.dx <= view.width &&
      centre.dy <= view.height;
}
