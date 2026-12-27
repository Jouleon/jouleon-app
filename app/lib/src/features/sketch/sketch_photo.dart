// The photo of the sketch import: where it comes from (file dialog, gallery, camera) and how it
// is prepared. The photo stays in memory: it is not saved in the project, not cached, and what
// the camera stored beside the pixels (place, time, device) is dropped by decoding it.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart' show ImagePicker, ImageSource;

import '../../../l10n/l10n.dart';
import '../../file_limits.dart';

/// Longest side in px that a photo is kept with; the wires are followed at 1600 px at most.
const maxPhotoSide = 2400;

/// Largest photo in px that is decoded.
const _maxPhotoPixels = 200 * 1000 * 1000;

/// An error whose [text] is meant for the user, in the language of the app.
class SketchMessage implements Exception {
  const SketchMessage(this.text);

  final String text;

  @override
  String toString() => text;
}

/// Asks the user for a photo; `null` if they cancel. Tests inject a fake.
abstract class SketchPhotoSource {
  /// Whether [takePhoto] exists on this device.
  bool get hasCamera;

  /// A picture file (desktop, web) or a picture of the gallery (Android), as stored.
  Future<Uint8List?> pick();

  /// A new photo from the camera app.
  Future<Uint8List?> takePhoto();

  /// The photo of a [takePhoto] or [pick] whose answer was lost, because Android had ended the
  /// app in the meantime.
  Future<Uint8List?> lostPhoto();
}

/// The dialogs and the camera app of the system.
class SystemPhotoSource implements SketchPhotoSource {
  const SystemPhotoSource();

  static bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  bool get hasCamera => _android;

  @override
  Future<Uint8List?> pick() async {
    if (_android) return _fromPicker(ImageSource.gallery);
    final file = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(
          label: currentL10n.sketchPhotoFileType,
          extensions: const ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'gif'],
          mimeTypes: const ['image/*'],
          webWildCards: const ['image/*'],
        ),
      ],
    );
    if (file == null) return null;
    checkFileSize(await file.length());
    return file.readAsBytes();
  }

  @override
  Future<Uint8List?> takePhoto() => _fromPicker(ImageSource.camera);

  Future<Uint8List?> _fromPicker(ImageSource source) async {
    final file = await ImagePicker().pickImage(
      source: source,
      requestFullMetadata: false,
    );
    return file == null ? null : _take(file);
  }

  @override
  Future<Uint8List?> lostPhoto() async {
    if (!_android) return null;
    final file = (await ImagePicker().retrieveLostData()).file;
    return file == null ? null : _take(file);
  }

  Future<Uint8List> _take(XFile file) async {
    try {
      checkFileSize(await file.length());
      return await file.readAsBytes();
    } finally {
      // The picker leaves its copy in the cache folder of the app.
      File(file.path).delete().ignore();
    }
  }
}

final sketchPhotoSourceProvider = Provider<SketchPhotoSource>(
  (ref) => const SystemPhotoSource(),
);

/// Decodes [bytes] (JPEG, PNG, WebP, BMP, GIF), upright and at most [maxPhotoSide] px long.
/// Throws if it is no picture that this system can read.
Future<ui.Image> decodePhoto(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (w, h) {
      if (w * h > _maxPhotoPixels) {
        throw SketchMessage(currentL10n.sketchPhotoTooLargeError);
      }
      final k = maxPhotoSide / math.max(w, h);
      return k >= 1
          ? ui.TargetImageSize(width: w, height: h)
          : ui.TargetImageSize(
              width: math.max(1, (w * k).round()),
              height: math.max(1, (h * k).round()),
            );
    },
  );
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      // Transparent places become paper.
      return await redrawPhoto(image);
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

/// The part [crop] of [image] (default: all of it), turned by [quarterTurns] × 90° clockwise, on
/// white.
Future<ui.Image> redrawPhoto(
  ui.Image image, {
  ui.Rect? crop,
  int quarterTurns = 0,
}) async {
  final full = ui.Rect.fromLTWH(
    0,
    0,
    image.width.toDouble(),
    image.height.toDouble(),
  );
  final part = crop?.intersect(full) ?? full;
  final src = ui.Rect.fromLTRB(
    part.left.floorToDouble(),
    part.top.floorToDouble(),
    math.max(part.left.floorToDouble() + 1, part.right.floorToDouble()),
    math.max(part.top.floorToDouble() + 1, part.bottom.floorToDouble()),
  );
  final turns = quarterTurns % 4;
  final (w, h) = turns.isOdd
      ? (src.height, src.width)
      : (src.width, src.height);
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder)
    ..drawColor(const ui.Color(0xffffffff), ui.BlendMode.src)
    ..translate(w / 2, h / 2)
    ..rotate(turns * math.pi / 2)
    ..drawImageRect(
      image,
      src,
      ui.Rect.fromCenter(
        center: ui.Offset.zero,
        width: src.width,
        height: src.height,
      ),
      ui.Paint(),
    );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(w.toInt(), h.toInt());
  } finally {
    picture.dispose();
  }
}

/// The pixels of [image], RGBA with 8 bits each, row by row.
Future<Uint8List> photoPixels(ui.Image image) async =>
    (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer
        .asUint8List();
