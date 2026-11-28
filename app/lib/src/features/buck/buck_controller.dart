import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../rust/api.dart';

/// MOSFETs of the built-in library (from Rust): the parts a buck switch can use.
final componentsProvider = Provider<List<ComponentInfo>>(
  (ref) => listComponents().where((c) => c.kind == DeviceKind.mosfet).toList(),
);

/// Version string of the Rust core.
final coreVersionProvider = Provider<String>((ref) => coreVersion());

/// Result of the last buck calculation: `AsyncData(null)` before the first run.
final buckResultProvider =
    NotifierProvider<BuckController, AsyncValue<BuckResult?>>(
      BuckController.new,
    );

/// Runs the buck loss calculation in the Rust core and holds its result.
///
/// No physics here: [calculate] forwards the input to `jouleon-ffi` unchanged.
class BuckController extends Notifier<AsyncValue<BuckResult?>> {
  @override
  AsyncValue<BuckResult?> build() => const AsyncData(null);

  /// Calculates losses for [input] (SI units, see [BuckInput]).
  Future<void> calculate(BuckInput input) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() => buckLosses(input: input));
  }
}
