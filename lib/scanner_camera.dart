import 'dart:async';

import 'package:camera/camera.dart';

/// Looking up the rear lens does not open a camera or request access. Reuse
/// the same lookup if Open camera is tapped while discovery is still running.
class ScannerStartup {
  ScannerStartup({Future<List<CameraDescription>> Function()? discover})
    : _discover = discover ?? availableCameras;

  final Future<List<CameraDescription>> Function() _discover;
  Future<CameraDescription?>? _lookup;
  Completer<void>? _permissionReturn;

  Future<void>? get foreground => _permissionReturn?.future;

  void onInactive() {
    _permissionReturn ??= Completer<void>();
  }

  void resumeOrCancel() {
    _permissionReturn?.complete();
    _permissionReturn = null;
  }

  Future<void> initialize(Future<void> Function() open) async {
    try {
      await open();
    } catch (_) {
      // A lens can disappear or permissions can change between attempts.
      _lookup = null;
      rethrow;
    } finally {
      // Android can report either decision while the permission dialog
      // still owns focus. Deliver errors as well as success after resume.
      await foreground;
    }
  }

  Future<CameraDescription?> find() => _lookup ??= _find();

  Future<CameraDescription?> _find() async {
    try {
      final lenses = await Future.sync(_discover);
      if (lenses.isNotEmpty) {
        return lenses.firstWhere(
          (lens) => lens.lensDirection == CameraLensDirection.back,
          orElse: () => lenses.first,
        );
      }
    } on Exception {
      // Some devices only expose the camera after permission or a retry.
    }
    _lookup = null;
    return null;
  }
}

/// One background shot at a time. A shutter tap during exposure takes
/// ownership of that file, so the scanner must neither analyze nor delete it.
class ScannerFrames<T extends Object> {
  ScannerFrames(this.takePicture);

  final Future<T> Function() takePicture;
  Future<T>? _pending;
  Completer<void>? _analysis;

  bool get busy => _analysis != null;
  Future<void>? get idle => _analysis?.future;

  Future<void> scan(Future<void> Function(T photo) analyze) async {
    if (busy) return;
    final done = _analysis = Completer<void>();
    try {
      final pending = _pending = takePicture();
      final photo = await pending;
      if (!identical(_pending, pending)) return;
      _pending = null;
      await analyze(photo);
    } finally {
      _pending = null;
      _analysis = null;
      done.complete();
    }
  }

  Future<T> capture() {
    final pending = _pending;
    _pending = null;
    return pending ?? takePicture();
  }
}
