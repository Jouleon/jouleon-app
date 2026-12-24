// Datasheet values of the MOSFETs for real switching edges: the built-in example and the devices
// the user typed in, which are kept in `detailed_mosfets.json` next to the user library. File
// format and checks are Rust's (jouleon-ffi `detail`).
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../rust/detail.dart';
import '../assistant/assistant_settings.dart' show jouleonDataDir;

/// Where the devices of the user are kept; replaced in widget tests and in the web demo.
abstract interface class DetailedDeviceStore {
  /// The file text, `null` if there is none yet.
  Future<String?> load();
  Future<void> save(String json);
}

/// `detailed_mosfets.json` in [jouleonDataDir]. Does nothing under `flutter test`.
class FileDetailedDeviceStore implements DetailedDeviceStore {
  const FileDetailedDeviceStore();

  File? _file() {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return null;
    final d = jouleonDataDir();
    return d == null
        ? null
        : File('${d.path}${Platform.pathSeparator}detailed_mosfets.json');
  }

  @override
  Future<String?> load() async {
    final f = _file();
    if (f == null || !await f.exists()) return null;
    return f.readAsString();
  }

  @override
  Future<void> save(String json) async {
    final f = _file();
    if (f == null) return;
    await f.parent.create(recursive: true);
    // Write next to it first, so a crash never leaves half a file.
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(json, flush: true);
    await tmp.rename(f.path);
  }
}

final detailedDeviceStoreProvider = Provider<DetailedDeviceStore>(
  (ref) => const FileDetailedDeviceStore(),
);

/// The devices of the user.
final detailedDevicesProvider =
    AsyncNotifierProvider<DetailedDevices, List<DetailedDeviceDto>>(
      DetailedDevices.new,
      // A file that cannot be read stays unreadable.
      retry: (_, _) => null,
    );

class DetailedDevices extends AsyncNotifier<List<DetailedDeviceDto>> {
  @override
  Future<List<DetailedDeviceDto>> build() async {
    final json = await ref.watch(detailedDeviceStoreProvider).load();
    return json == null ? const [] : detailedDevicesFromJson(json: json);
  }

  Future<void> _write(List<DetailedDeviceDto> devices) async {
    // Throws for invalid values and for an id that is used twice, before anything is written.
    final json = detailedDevicesToJson(devices: devices);
    await ref.read(detailedDeviceStoreProvider).save(json);
    state = AsyncData(devices);
  }

  /// Adds [device], or puts it in the place of the one called [replaces]. Throws Rust's error for
  /// invalid values; nothing changes then. Also throws if the file could not be read: saving
  /// would overwrite it.
  Future<void> put(DetailedDeviceDto device, {String? replaces}) async {
    final all = await future;
    // An own device may be older than the built-in one of the same name; it can still be changed.
    if (device.id != replaces &&
        ref.read(_builtinDevicesProvider).any((d) => d.id == device.id)) {
      throw 'duplicate part id: ${device.id}';
    }
    await _write([
      for (final d in all)
        if (d.id == replaces) device else d,
      if (!all.any((d) => d.id == replaces)) device,
    ]);
  }

  Future<void> remove(String id) async {
    final all = await future;
    await _write([
      for (final d in all)
        if (d.id != id) d,
    ]);
  }
}

final _builtinDevicesProvider = Provider<List<DetailedDeviceDto>>(
  (ref) => detailedDevicesBuiltin(),
);

/// Every device to choose from, the built-in ones first. A device of the user takes the place of
/// the built-in one with the same name.
final detailedDeviceChoicesProvider = Provider<List<DetailedDeviceDto>>((ref) {
  final own = ref.watch(detailedDevicesProvider).value ?? const [];
  return [
    for (final d in ref.watch(_builtinDevicesProvider))
      if (!own.any((o) => o.id == d.id)) d,
    ...own,
  ];
});

/// Name of [d] in lists.
String detailedDeviceLabel(AppLocalizations l, DetailedDeviceDto d) =>
    d.source == null ? l.switchingDeviceExample(d.id) : d.id;
